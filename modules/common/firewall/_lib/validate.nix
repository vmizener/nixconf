# Pure network address, port option, and identifier validation helpers for `common/firewall`.
{lib}: let
  isLoopback = s: builtins.elem s ["localhost" "127.0.0.1" "::1"];
  isIpv4 = s:
    builtins.match "^[0-9]{1,3}(\\.[0-9]{1,3}){3}(/([0-9]|[12][0-9]|3[0-2]))?$" s != null;
  isIpv6 = s:
    lib.hasInfix ":" s
    && builtins.match "^[0-9a-fA-F:]+(/([0-9]|[1-9][0-9]|1[01][0-9]|12[0-8]))?$" s != null;
  isValidCidrOrIp = s: isIpv4 s || isIpv6 s;
in {
  inherit isIpv4 isIpv6 isLoopback isValidCidrOrIp;

  isValidTargetAddress = s: isLoopback s || isValidCidrOrIp s;

  sanitizeId = builtins.replaceStrings ["-" "."] ["_" "_"];

  duplicatesBy = keyFn: items:
    builtins.groupBy keyFn items
    |> lib.filterAttrs (_: group: builtins.length group > 1);

  activeProviders = providers:
    providers
    |> builtins.attrValues
    |> builtins.filter (p: p.enable);

  portRangeSubmodule = lib.types.submodule {
    options = {
      from = lib.mkOption {
        type = lib.types.port;
        description = "Inclusive start port of the range.";
      };
      to = lib.mkOption {
        type = lib.types.port;
        description = "Inclusive end port of the range.";
      };
    };
  };

  portListOption = description:
    lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [];
      apply = lib.unique;
      inherit description;
    };
}
