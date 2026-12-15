# Packet-forwarding options and assertions for `common/firewall`.
{lib, ...}: let
  moduleName = "common/firewall";
  validate = import ../_lib/validate.nix {inherit lib;};

  forwardRuleSubmodule = lib.types.submodule {
    options = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether this forwarding rule is active.";
      };
      fromZones = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        apply = lib.unique;
        example = ["vpn"];
        description = "Source zone names in `mod.\"common/firewall\".zones` permitted to forward packets.";
      };
      toCidrs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        apply = lib.unique;
        example = ["192.168.86.0/24"];
        description = "Optional destination IPv4/IPv6 CIDRs permitted (empty allows any destination).";
      };
      proto = lib.mkOption {
        type = lib.types.enum ["any" "tcp" "udp"];
        default = "any";
        description = "Transport protocol filter when `tcp` and `udp` port lists are empty.";
      };
      tcp = validate.portListOption "Forwarded destination TCP ports allowed.";
      udp = validate.portListOption "Forwarded destination UDP ports allowed.";
    };
  };
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName}.forward = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to enable default-drop packet forwarding (`filterForward`) and evaluate `forward.rules`.";
      };
      rules = lib.mkOption {
        type = lib.types.attrsOf forwardRuleSubmodule;
        default = {};
        description = "Declarative packet-forwarding allow rules between zones and destination CIDRs.";
      };
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    declaredZoneNames = builtins.attrNames cfg.zones;
  in {
    assertions =
      [
        {
          assertion = !cfg.forward.enable || cfg.available;
          message = ''mod."${moduleName}".forward.enable = true requires an active firewall provider (e.g. flake.nixosModules."feat/system/firewall").'';
        }
      ]
      ++ (
        cfg.forward.rules
        |> lib.filterAttrs (_: r: r.enable)
        |> lib.mapAttrsToList (rName: rCfg: let
          unknownZones = builtins.filter (z: !(cfg.zones ? ${z})) rCfg.fromZones;
          invalidCidrs = builtins.filter (c: !(validate.isValidCidrOrIp c)) rCfg.toCidrs;
        in [
          {
            assertion = cfg.forward.enable;
            message = ''mod."${moduleName}".forward.rules.${rName} is enabled, so mod."${moduleName}".forward.enable must also be true.'';
          }
          {
            assertion = rCfg.fromZones != [];
            message = ''mod."${moduleName}".forward.rules.${rName}.fromZones must not be empty.'';
          }
          {
            assertion = unknownZones == [];
            message = ''mod."${moduleName}".forward.rules.${rName}.fromZones: references undeclared zone(s): ${lib.concatStringsSep ", " unknownZones} (declared: ${lib.concatStringsSep ", " declaredZoneNames}).'';
          }
          {
            assertion = invalidCidrs == [];
            message = ''mod."${moduleName}".forward.rules.${rName}.toCidrs: invalid IPv4/IPv6 CIDR(s): ${lib.concatStringsSep ", " invalidCidrs}.'';
          }
        ])
        |> lib.concatLists
      );
  };
}
