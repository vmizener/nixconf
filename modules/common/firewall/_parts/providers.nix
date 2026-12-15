# Firewall provider registration options and single-provider assertions for `common/firewall`.
{lib, ...}: let
  moduleName = "common/firewall";
  validate = import ../_lib/validate.nix {inherit lib;};

  providerSubmodule = lib.types.submodule ({name, ...}: {
    options = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether this firewall provider is active.";
      };
      id = lib.mkOption {
        type = lib.types.str;
        default = name;
        readOnly = true;
        description = "Identifier key of this firewall provider.";
      };
    };
  });
in {
  flake.nixosModules."common/options" = {config, ...}: let
    cfg = config.mod.${moduleName};
  in {
    options.mod.${moduleName} = {
      providers = lib.mkOption {
        type = lib.types.attrsOf providerSubmodule;
        default = {};
        description = "Registered host firewall providers (at most one may be enabled per host).";
      };
      available = lib.mkOption {
        type = lib.types.bool;
        default = validate.activeProviders cfg.providers != [];
        defaultText = lib.literalExpression "activeProviders != []";
        readOnly = true;
        description = "Whether a host firewall provider is active.";
      };
      provider = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = let
          active = validate.activeProviders cfg.providers;
        in
          if active == []
          then null
          else (builtins.head active).id;
        defaultText = lib.literalExpression "activeProvider.id or null";
        readOnly = true;
        description = "Identifier of the active host firewall provider (or `null` if none is enabled).";
      };
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    enabledIds = map (p: p.id) (validate.activeProviders config.mod.${moduleName}.providers);
  in {
    assertions = [
      {
        assertion = builtins.length enabledIds <= 1;
        message = ''mod."${moduleName}".providers: multiple firewall providers enabled (${lib.concatStringsSep ", " enabledIds}); at most one provider may be active.'';
      }
    ];
  };
}
