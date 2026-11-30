# Network trust zone options, defaults, and CIDR assertions for `common/firewall`.
{lib, ...}: let
  moduleName = "common/firewall";
  validate = import ../_lib/validate.nix {inherit lib;};

  zoneSubmodule = lib.types.submodule {
    options = {
      interfaces = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        apply = lib.unique;
        example = ["tailscale0"];
        description = "Network interfaces whose inbound traffic belongs to this zone (`iifname`).";
      };
      cidrs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        apply = lib.unique;
        example = ["192.168.86.0/24" "fd00::/8"];
        description = "IPv4 and IPv6 source addresses or CIDRs belonging to this zone (`ip/ip6 saddr`).";
      };
      any = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether this zone matches unrestricted traffic from any source (`0.0.0.0/0` and `::/0`).";
      };
    };
  };
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName}.zones = lib.mkOption {
      type = lib.types.attrsOf zoneSubmodule;
      default = {};
      description = "Named network trust zones mapping interfaces and source CIDRs for `ingress` and `forward` rules.";
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: {
    mod.${moduleName}.zones = {
      public.any = lib.mkDefault true;
      lan = {};
      vpn = {};
      proxy = {};
    };

    assertions =
      config.mod.${moduleName}.zones
      |> lib.mapAttrsToList (zName: zCfg: let
        invalidCidrs = builtins.filter (c: !(validate.isValidCidrOrIp c)) zCfg.cidrs;
      in {
        assertion = invalidCidrs == [];
        message = ''mod."${moduleName}".zones.${zName}.cidrs: invalid IPv4/IPv6 CIDR(s): ${lib.concatStringsSep ", " invalidCidrs}.'';
      });
  };
}
