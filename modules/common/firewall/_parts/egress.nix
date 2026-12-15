# Per-service outbound `NFTSet` egress sandbox options and assertions for `common/firewall`.
{lib, ...}: let
  moduleName = "common/firewall";
  validate = import ../_lib/validate.nix {inherit lib;};

  egressTargetSubmodule = lib.types.submodule {
    options = {
      address = lib.mkOption {
        type = lib.types.str;
        example = "192.168.86.138";
        description = "Destination IPv4/IPv6 literal, CIDR, or `127.0.0.1`/`::1`/`localhost`.";
      };
      port = lib.mkOption {
        type = lib.types.nullOr lib.types.port;
        default = null;
        description = "Optional destination port (`null` allows any port on `address` for `proto`).";
      };
      proto = lib.mkOption {
        type = lib.types.enum ["tcp" "udp"];
        default = "tcp";
        description = "Transport protocol allowed to `address`.";
      };
    };
  };

  egressSubmodule = lib.types.submodule ({name, ...}: {
    options = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether this outbound service egress sandbox is active.";
      };
      required = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to fail evaluation if enabled without an active `common/firewall` provider.";
      };
      systemdUnits = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = ["${name}.service"];
        defaultText = lib.literalExpression ''["''${name}.service"]'';
        apply = lib.unique;
        description = "Systemd `.service` units confined to this egress policy via `NFTSet=`.";
      };
      allowDns = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to allow outbound DNS (`:53` TCP/UDP) over loopback.";
      };
      loopbackPorts = {
        tcp = validate.portListOption "Additional loopback destination TCP ports allowed.";
        udp = validate.portListOption "Additional loopback destination UDP ports allowed.";
      };
      allowPrivate = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to allow outbound connections to RFC1918, CGNAT (`100.64.0.0/10`), link-local, and ULA private ranges beyond `allowedTargets`.";
      };
      allowedTargets = lib.mkOption {
        type = lib.types.listOf egressTargetSubmodule;
        default = [];
        description = "Explicit loopback or private/LAN endpoints this service may connect to.";
      };
      internet = lib.mkOption {
        type = lib.types.enum ["none" "restricted" "full"];
        default = "none";
        description = ''
          Outbound public internet access policy (evaluated after loopback and private-network filters):
          - `"none"`: Reject all public internet egress.
          - `"restricted"`: Allow only `publicPorts.{tcp,udp}` to public destinations.
          - `"full"`: Allow outbound connections to any public internet port.
        '';
      };
      publicPorts = {
        tcp = validate.portListOption "Outbound TCP ports allowed to public internet addresses when `internet = \"restricted\"`.";
        udp = validate.portListOption "Outbound UDP ports allowed to public internet addresses when `internet = \"restricted\"`.";
      };
    };
  });
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName}.egress = lib.mkOption {
      type = lib.types.attrsOf egressSubmodule;
      default = {};
      description = "Per-service outbound `NFTSet` egress sandboxes keyed by logical policy name.";
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    enabledEgress = lib.filterAttrs (_: e: e.enable) cfg.egress;

    egressIdCollisions =
      builtins.attrNames enabledEgress
      |> validate.duplicatesBy validate.sanitizeId;

    egressUnitCollisions =
      lib.mapAttrsToList (
        policy: e:
          map (unit: {inherit policy unit;}) e.systemdUnits
      )
      enabledEgress
      |> lib.concatLists
      |> validate.duplicatesBy (x: x.unit);
  in {
    assertions =
      (
        enabledEgress
        |> lib.mapAttrsToList (eName: eCfg: let
          safeId = validate.sanitizeId eName;
          invalidUnits = builtins.filter (u: builtins.match "^.+\\.service$" u == null) eCfg.systemdUnits;
          validUnits = builtins.filter (u: builtins.match "^.+\\.service$" u != null) eCfg.systemdUnits;
          missingUnits =
            if cfg.available && !config.boot.isContainer
            then
              builtins.filter (u: let
                svc = config.systemd.services.${lib.removeSuffix ".service" u} or {};
                svcCfg = svc.serviceConfig or {};
              in
                !((svcCfg ? ExecStart) || (svcCfg ? ExecStartPre) || (svc.script or "") != ""))
              validUnits
            else [];
          invalidTargets =
            builtins.filter (t: !(validate.isValidTargetAddress t.address)) eCfg.allowedTargets;
        in [
          {
            assertion = !eCfg.required || cfg.available;
            message = ''mod."${moduleName}".egress.${eName}: egress sandbox requires an active firewall provider (e.g. flake.nixosModules."feat/system/firewall").'';
          }
          {
            assertion = builtins.match "^[A-Za-z_][A-Za-z0-9_]*$" safeId != null;
            message = ''mod."${moduleName}".egress.${eName}: key '${eName}' cannot be sanitized to a valid nftables identifier.'';
          }
          {
            assertion = eCfg.systemdUnits != [] && invalidUnits == [];
            message = ''mod."${moduleName}".egress.${eName}.systemdUnits: expected non-empty list of `<name>.service` unit names${lib.optionalString (invalidUnits != []) " (invalid: ${lib.concatStringsSep ", " invalidUnits})"}.'';
          }
          {
            assertion = missingUnits == [];
            message = ''mod."${moduleName}".egress.${eName}.systemdUnits: references undefined systemd service(s): ${lib.concatStringsSep ", " missingUnits}.'';
          }
          {
            assertion = invalidTargets == [];
            message = ''mod."${moduleName}".egress.${eName}.allowedTargets: invalid address(es) (expected IPv4/IPv6 literal, CIDR, or localhost): ${lib.concatMapStringsSep ", " (t: t.address) invalidTargets}.'';
          }
        ])
        |> lib.concatLists
      )
      ++ lib.mapAttrsToList (id: names: {
        assertion = false;
        message = ''mod."${moduleName}".egress: multiple policies map to nftables identifier '${id}': ${lib.concatStringsSep ", " names}.'';
      })
      egressIdCollisions
      ++ lib.mapAttrsToList (unit: entries: {
        assertion = false;
        message = ''mod."${moduleName}".egress: systemd unit '${unit}' is claimed by multiple egress policies: ${lib.concatMapStringsSep ", " (x: x.policy) entries}.'';
      })
      egressUnitCollisions;
  };
}
