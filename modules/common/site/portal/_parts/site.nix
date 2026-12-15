# Site-wide `options.site.portal` provider registry and active handler resolution for `common/site/portal`.
{lib, ...} @ flake: let
  sitePortal = flake.config.site.portal;
  nixosConfigs = flake.config.flake.nixosConfigurations or {};

  activeIds = providers:
    providers
    |> builtins.attrValues
    |> builtins.filter (p: p.enable)
    |> map (p: p.id);

  hostEnabledProviders =
    builtins.attrValues nixosConfigs
    |> lib.concatMap (
      hostSys: let
        meta = hostSys.config.mod.meta or {};
        hasPortal = (meta ? has) && (meta.has "common/site/portal");
      in
        lib.optionals hasPortal (activeIds hostSys.config.mod."common/site/portal".providers)
    )
    |> lib.unique;

  providerSubmodule = lib.types.submodule ({name, ...}: {
    options = {
      id = lib.mkOption {
        type = lib.types.str;
        default = name;
        readOnly = true;
        description = "Identifier key of this web portal provider.";
      };
      defaultAgentPort = lib.mkOption {
        type = lib.types.nullOr lib.types.port;
        default = null;
        description = "Default TCP port used by this provider's host telemetry agent (`null` if unsupported).";
      };
      agentModule = lib.mkOption {
        type = lib.types.nullOr lib.types.deferredModule;
        default = null;
        description = "Optional NixOS module enabling this provider's host telemetry agent when `mod.\"common/site/portal\".agent.enable` is true.";
      };
    };
  });
in {
  options.site.portal = {
    provider = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "glance";
      description = "Optional site-wide web portal provider key overriding auto-detection (`[portal].provider` in `site.meta.configFiles`).";
    };
    providers = lib.mkOption {
      type = lib.types.attrsOf providerSubmodule;
      default = {};
      internal = true;
      description = "Registered web portal handler implementations provided by feature modules.";
    };
    activeProvider = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default =
        if sitePortal.provider != null
        then sitePortal.provider
        else if builtins.length hostEnabledProviders == 1
        then builtins.head hostEnabledProviders
        else null;
      defaultText = lib.literalExpression "site.portal.provider or uniqueHostPortalProvider";
      readOnly = true;
      description = "Resolved active web portal handler key across the site (or `null` when none or ambiguous).";
    };
    hostEnabledProviders = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = hostEnabledProviders;
      readOnly = true;
      internal = true;
      description = "Unique portal provider keys enabled across `flake.nixosConfigurations`.";
    };
  };
}
