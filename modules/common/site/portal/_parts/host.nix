# Host-local portal provider registration and provider-agnostic telemetry agent options for `common/site/portal`.
{lib, ...} @ flake: let
  moduleName = "common/site/portal";
  sitePortal = flake.config.site.portal;
  siteNet = flake.config.site.net;

  activeProviders = providers:
    providers
    |> builtins.attrValues
    |> builtins.filter (p: p.enable);

  providerSubmodule = lib.types.submodule ({name, ...}: {
    options = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether this web portal provider is active on the current host.";
      };
      id = lib.mkOption {
        type = lib.types.str;
        default = name;
        readOnly = true;
        description = "Identifier key of this web portal provider.";
      };
    };
  });

  mountpointSubmodule = lib.types.submodule {
    options = {
      name = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional display label shown for this mountpoint in portal host stats.";
      };
      hide = lib.mkOption {
        type = lib.types.nullOr lib.types.bool;
        default = null;
        description = "Explicitly show (`false`) or hide (`true`) this mountpoint.";
      };
    };
  };
in {
  flake.nixosModules."common/options" = {config, ...}: let
    cfg = config.mod.${moduleName};
    hostCfg = siteNet.hosts.${config.networking.hostName} or null;
    activeSiteProvider = sitePortal.activeProvider;
    activeSiteSpec =
      if activeSiteProvider != null
      then sitePortal.providers.${activeSiteProvider} or null
      else null;
    agentProviderSpec =
      if cfg.agent.provider != null
      then sitePortal.providers.${cfg.agent.provider} or null
      else null;
  in {
    options.mod.${moduleName} = {
      providers = lib.mkOption {
        type = lib.types.attrsOf providerSubmodule;
        default = {};
        description = "Registered web portal providers running on this host (at most one may be enabled per host).";
      };
      available = lib.mkOption {
        type = lib.types.bool;
        default = activeProviders cfg.providers != [];
        defaultText = lib.literalExpression "activeProviders != []";
        readOnly = true;
        description = "Whether a web portal dashboard provider is active on this host.";
      };
      provider = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = let
          active = activeProviders cfg.providers;
        in
          if active == []
          then null
          else (builtins.head active).id;
        defaultText = lib.literalExpression "activeProvider.id or null";
        readOnly = true;
        description = "Identifier of the active web portal provider on this host (or `null` if none is enabled).";
      };
      agent = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default =
            activeSiteSpec
            != null
            && activeSiteSpec.agentModule != null
            && !cfg.available
            && !config.mod.meta.isVm
            && config.mod."common/firewall".available
            && config.mod."common/site/net".vpn.available;
          defaultText = lib.literalExpression ''
            site.portal.activeProvider != null
            && !config.mod."common/site/portal".available
            && !config.mod.meta.isVm
            && config.mod."common/firewall".available
            && config.mod."common/site/net".vpn.available
          '';
          description = "Whether to run the active site portal's host telemetry agent on this host (defaults to true on firewalled tailnet hosts not already running a portal UI or VM).";
        };
        provider = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = activeSiteProvider;
          defaultText = lib.literalExpression "site.portal.activeProvider";
          description = "Site portal handler key providing the host telemetry agent implementation.";
        };
        listenAddress = lib.mkOption {
          type = lib.types.str;
          default = "";
          description = "IP address the portal host agent binds to (empty binds all interfaces, guarded by `allowedZones`).";
        };
        port = lib.mkOption {
          type = lib.types.port;
          default =
            if agentProviderSpec != null && agentProviderSpec.defaultAgentPort != null
            then agentProviderSpec.defaultAgentPort
            else 27973;
          defaultText = lib.literalExpression "activeSiteSpec.defaultAgentPort or 27973";
          description = "TCP port the portal host agent listens on.";
        };
        allowedZones = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default =
            if hostCfg != null && hostCfg.ipv4 != null
            then [
              "lan"
              "vpn"
            ]
            else ["vpn"];
          defaultText = lib.literalExpression ''if hostHasLanIpv4 then ["lan" "vpn"] else ["vpn"]'';
          apply = lib.unique;
          description = "`common/firewall` zones permitted to reach the portal host agent on `port`.";
        };
        tokenFile = lib.mkOption {
          type = lib.types.nullOr lib.types.path;
          default = null;
          description = "Optional runtime secret file containing the bearer token required by the portal host agent.";
        };
        cpuTempSensor = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Optional hardware sensor key used for CPU temperature (`null` auto-detects).";
        };
        hideMountpointsByDefault = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether to hide mounted filesystems unless explicitly enabled under `mountpoints`.";
        };
        mountpoints = lib.mkOption {
          type = lib.types.attrsOf mountpointSubmodule;
          default = {};
          description = "Per-mountpoint visibility and display label overrides keyed by mount path.";
        };
      };
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    enabledIds = map (p: p.id) (activeProviders cfg.providers);
    agentProviderSpec =
      if cfg.agent.provider != null
      then sitePortal.providers.${cfg.agent.provider} or null
      else null;
  in {
    imports =
      builtins.attrValues sitePortal.providers
      |> builtins.filter (p: p.agentModule != null)
      |> map (p: p.agentModule);

    assertions =
      [
        {
          assertion = sitePortal.provider == null || sitePortal.providers ? ${sitePortal.provider};
          message = "site.portal.provider ('${toString sitePortal.provider}') does not match any registered portal provider (${lib.concatStringsSep ", " (builtins.attrNames sitePortal.providers)}).";
        }
        {
          assertion = sitePortal.provider != null || builtins.length sitePortal.hostEnabledProviders <= 1;
          message = "Multiple portal providers are active across hosts (${lib.concatStringsSep ", " sitePortal.hostEnabledProviders}); set `site.portal.provider` explicitly.";
        }
        {
          assertion = builtins.length enabledIds <= 1;
          message = ''mod."${moduleName}".providers: multiple portal providers enabled (${lib.concatStringsSep ", " enabledIds}); at most one provider may be active per host.'';
        }
      ]
      ++ lib.optionals cfg.agent.enable [
        {
          assertion = cfg.agent.provider != null && sitePortal.providers ? ${cfg.agent.provider};
          message = ''mod."${moduleName}".agent.enable = true requires an active site portal provider (got '${toString cfg.agent.provider}').'';
        }
        {
          assertion = agentProviderSpec == null || agentProviderSpec.agentModule != null;
          message = ''mod."${moduleName}".agent.enable = true: portal provider '${toString cfg.agent.provider}' does not define a host telemetry agent.'';
        }
      ];
  };
}
