# Zone-scoped inbound firewall rule options, fallback wiring, and assertions for `common/firewall`.
{lib, ...}: let
  moduleName = "common/firewall";
  validate = import ../_lib/validate.nix {inherit lib;};

  ingressSubmodule = lib.types.submodule {
    options = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether this inbound firewall rule is active.";
      };
      zones = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = ["lan" "vpn"];
        apply = lib.unique;
        description = "Trust zone names in `mod.\"common/firewall\".zones` allowed to reach these ports.";
      };
      tcp = validate.portListOption "Inbound TCP ports allowed from `zones`.";
      udp = validate.portListOption "Inbound UDP ports allowed from `zones`.";
      tcpRanges = lib.mkOption {
        type = lib.types.listOf validate.portRangeSubmodule;
        default = [];
        description = "Inbound TCP port ranges allowed from `zones`.";
      };
      udpRanges = lib.mkOption {
        type = lib.types.listOf validate.portRangeSubmodule;
        default = [];
        description = "Inbound UDP port ranges allowed from `zones`.";
      };
      withoutProvider = lib.mkOption {
        type = lib.types.enum ["open" "closed" "assert"];
        default = "open";
        description = ''
          Fallback behavior when no `common/firewall` provider is active (`available == false`):
          - `"open"`: Fall back to global `networking.firewall.allowed*Ports`.
          - `"closed"`: Leave ports closed in `networking.firewall`.
          - `"assert"`: Fail NixOS evaluation unless a firewall provider is imported.
        '';
      };
    };
  };
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName}.ingress = lib.mkOption {
      type = lib.types.attrsOf ingressSubmodule;
      default = {};
      description = "Declarative inbound firewall port rules scoped to `zones`.";
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    declaredZoneNames = builtins.attrNames cfg.zones;
    enabledIngress = lib.filterAttrs (_: r: r.enable) cfg.ingress;
    fallbackIngress =
      enabledIngress
      |> builtins.attrValues
      |> builtins.filter (
        r:
          builtins.any (z: (cfg.zones.${z} or {}).any or false) r.zones || r.withoutProvider == "open"
      );
  in {
    # Graceful fallback when no provider (e.g. `feat/system/firewall`) is imported:
    # map `"public"` and `withoutProvider = "open"` rules onto upstream `networking.firewall`.
    networking.firewall = lib.mkIf (!cfg.available) {
      allowedTCPPorts = lib.unique (lib.concatMap (r: r.tcp) fallbackIngress);
      allowedUDPPorts = lib.unique (lib.concatMap (r: r.udp) fallbackIngress);
      allowedTCPPortRanges = lib.concatMap (r: r.tcpRanges) fallbackIngress;
      allowedUDPPortRanges = lib.concatMap (r: r.udpRanges) fallbackIngress;
    };

    assertions =
      enabledIngress
      |> lib.mapAttrsToList (rName: rCfg: let
        unknownZones = builtins.filter (z: !(cfg.zones ? ${z})) rCfg.zones;
        badRanges =
          (rCfg.tcpRanges ++ rCfg.udpRanges)
          |> builtins.filter (rng: rng.from > rng.to);
      in [
        {
          assertion = unknownZones == [];
          message = ''mod."${moduleName}".ingress.${rName}.zones: references undeclared zone(s): ${lib.concatStringsSep ", " unknownZones} (declared: ${lib.concatStringsSep ", " declaredZoneNames}).'';
        }
        {
          assertion = badRanges == [];
          message = ''mod."${moduleName}".ingress.${rName}: port range `from` must be <= `to`.'';
        }
        {
          assertion = cfg.available || rCfg.withoutProvider != "assert";
          message = ''mod."${moduleName}".ingress.${rName}: requires an active firewall provider (e.g. flake.nixosModules."feat/system/firewall") to enforce zone-restricted access (${lib.concatStringsSep ", " rCfg.zones}).'';
        }
      ])
      |> lib.concatLists;
  };
}
