# Glance daemon configuration, service discovery, egress sandboxing, and config validation for `feat/net/portal/glance`.
{lib, ...} @ flake: let
  moduleName = "feat/net/portal/glance";
  discoveryLib = import ../_lib/discovery.nix {inherit lib;};
  settingsLib = import ../_lib/settings.nix {inherit lib;};

  extraServiceSubmodule = lib.types.submodule {
    options = {
      title = lib.mkOption {
        type = lib.types.str;
        description = "Display title shown in the Glance monitor widget.";
      };
      url = lib.mkOption {
        type = lib.types.str;
        description = "Link destination opened when clicking this entry.";
      };
      checkUrl = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional direct URL probed by Glance for service health checks.";
      };
      icon = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional icon identifier (e.g. `sh:jellyfin`, `si:github`, or `/assets/...`).";
      };
      category = lib.mkOption {
        type = lib.types.str;
        default = "Services";
        description = "Category group used when `groupByCategory = true`.";
      };
      allowInsecure = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Allow self-signed TLS certificates when checking `checkUrl` / `url`.";
      };
      sameTab = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Open this link in the current browser tab instead of a new tab.";
      };
      targetAddress = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional literal IP/CIDR/localhost added to `egressSandbox` allowed targets for health checks.";
      };
      targetPort = lib.mkOption {
        type = lib.types.nullOr lib.types.port;
        default = null;
        description = "Optional TCP port paired with `targetAddress` in `egressSandbox`.";
      };
    };
  };
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName} = {
      listenAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Local address Glance binds its HTTP server to.";
      };
      title = lib.mkOption {
        type = lib.types.str;
        default = "Home";
        description = "Page name shown in Glance's navigation bar.";
      };
      includeDomains = lib.mkOption {
        type = lib.types.nullOr (lib.types.listOf lib.types.str);
        default = null;
        description = "Optional list of `site.net.domains` keys whose services are advertised (`null` includes all declared domains).";
      };
      discoverRemoteProxies = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to also discover published services from other NixOS hosts in the flake that run a local reverse proxy.";
      };
      discoverRemoteHosts = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to automatically add remote NixOS hosts running a matching `common/site/portal` agent to the `server-stats` widget.";
      };
      remoteServerTimeout = lib.mkOption {
        type = lib.types.str;
        default = "3s";
        description = "Timeout passed to remote `server-stats` entries.";
      };
      remoteServerTokens = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = {};
        description = "Optional per-hostname secret file paths injected as `token` on discovered remote `server-stats` entries.";
      };
      extraServers = lib.mkOption {
        type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
        default = [];
        description = "Additional raw `server-stats` server entries appended after discovered local and remote hosts.";
      };
      includeDnsStats = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to render a DNS blocking status widget when `common/o11y.dnsBlocker` is enabled.";
      };
      includeSearch = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to include a search widget at the top of the Home page.";
      };
      searchEngine = lib.mkOption {
        type = lib.types.str;
        default = "duckduckgo";
        description = "Search engine identifier passed to Glance's `search` widget.";
      };
      includeClock = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to include a clock widget in the sidebar column.";
      };
      includeServerStats = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to include local host CPU/memory/disk metrics in the sidebar column.";
      };
      groupByCategory = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to split discovered services into separate `monitor` widgets per `portal.category`.";
      };
      assetsDir = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional static assets directory served by Glance at `/assets/`.";
      };
      extraServices = lib.mkOption {
        type = lib.types.listOf extraServiceSubmodule;
        default = [];
        description = "Additional manual monitor entries merged alongside services discovered from `common/site/net`.";
      };
      extraWidgets = lib.mkOption {
        type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
        default = [];
        description = "Additional Glance widgets appended to the main Home column.";
      };
      extraPages = lib.mkOption {
        type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
        default = [];
        description = "Additional Glance pages appended after the Home page.";
      };
      extraSettings = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = {};
        description = "Additional raw `services.glance.settings` merged via `lib.recursiveUpdate`.";
      };
      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional runtime environment file passed to `glance.service` for `\${ENV_VAR}` interpolation.";
      };
      egressSandbox = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Restrict outbound connections from `glance.service` via kernel `nftables` UID filtering.";
        };
        allowDns = lib.mkOption {
          type = lib.types.nullOr lib.types.bool;
          default = null;
          description = "Whether to allow outbound loopback DNS (`:53`) for external widgets or DNS-named health checks (`null` auto-enables when DNS-named checks or remote hosts exist).";
        };
        allowPrivate = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether to allow outbound connections to private/LAN ranges beyond discovered service targets.";
        };
        internet = lib.mkOption {
          type = lib.types.enum ["auto" "none" "restricted" "full"];
          default = "auto";
          description = "Outbound public internet access policy for `glance.service` (`\"auto\"` grants `:443` TCP when remote HTTPS probes target public DNS names).";
        };
        publicPorts = {
          tcp = lib.mkOption {
            type = lib.types.listOf lib.types.port;
            default = [];
            description = "Outbound public TCP ports allowed when `internet = \"restricted\"`.";
          };
          udp = lib.mkOption {
            type = lib.types.listOf lib.types.port;
            default = [];
            description = "Outbound public UDP ports allowed when `internet = \"restricted\"`.";
          };
        };
        extraAllowedTargets = lib.mkOption {
          default = [];
          description = "Additional outbound IP/localhost endpoints `glance.service` may connect to.";
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                address = lib.mkOption {
                  type = lib.types.str;
                  example = "127.0.0.1";
                  description = "Destination IPv4/IPv6 literal, CIDR, or `localhost`.";
                };
                port = lib.mkOption {
                  type = lib.types.nullOr lib.types.port;
                  default = null;
                  description = "Optional destination port.";
                };
                proto = lib.mkOption {
                  type = lib.types.enum ["tcp" "udp"];
                  default = "tcp";
                  description = "Transport protocol.";
                };
              };
            }
          );
        };
      };
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    netCfg = config.mod."common/site/net";
    o11Cfg = config.mod."common/o11y";
    flakeNet = flake.config.site.net;
    nixosConfigs = flake.config.flake.nixosConfigurations or {};
    currentHost = config.networking.hostName;
    package = pkgs.glance;
    entries = discoveryLib.collectDiscoveredEntries {
      allowedDomains =
        if cfg.includeDomains != null
        then cfg.includeDomains
        else [];
      inherit currentHost flakeNet netCfg nixosConfigs;
      inherit (cfg) discoverRemoteProxies;
    };
    remoteStats = lib.optionals (cfg.includeServerStats && cfg.discoverRemoteHosts) (
      discoveryLib.collectRemoteServerStats {
        inherit currentHost flakeNet nixosConfigs;
        remoteTokens = cfg.remoteServerTokens;
        timeout = cfg.remoteServerTimeout;
      }
    );
    hasDnsStats = cfg.includeDnsStats && o11Cfg.dnsBlocker.available && o11Cfg.dnsBlocker.kind == "blocky";
    needsPublicHttps = builtins.any (e: e.needsPublicHttps or false) entries;
    resolvedAllowDns =
      if cfg.egressSandbox.allowDns != null
      then cfg.egressSandbox.allowDns
      else
        builtins.any (e: e.needsDns or false) entries
        || builtins.any (r: r.needsDns or false) remoteStats;
    resolvedInternet =
      if cfg.egressSandbox.internet != "auto"
      then cfg.egressSandbox.internet
      else if needsPublicHttps
      then "restricted"
      else "none";
    resolvedPublicPorts =
      cfg.egressSandbox.publicPorts
      // lib.optionalAttrs (cfg.egressSandbox.internet == "auto" && needsPublicHttps) {
        tcp = lib.unique (cfg.egressSandbox.publicPorts.tcp ++ [443]);
      };
  in {
    mod = {
      "common/site/portal".providers.glance = {};
      "common/firewall".egress.glance = {
        enable = cfg.egressSandbox.enable;
        required = true;
        inherit (cfg.egressSandbox) allowPrivate;
        allowDns = resolvedAllowDns;
        internet = resolvedInternet;
        publicPorts = resolvedPublicPorts;
        allowedTargets = lib.unique (
          (
            (map (e: e.target) entries ++ map (r: r.target) remoteStats)
            |> builtins.filter (t: t != null)
          )
          ++ lib.optional hasDnsStats {
            inherit (o11Cfg.dnsBlocker) address port;
            proto = "tcp";
          }
          ++ lib.optional (hasDnsStats && o11Cfg.prometheus.available && o11Cfg.prometheus.address != null && o11Cfg.prometheus.port != null) {
            inherit (o11Cfg.prometheus) address port;
            proto = "tcp";
          }
          ++ (
            cfg.extraServices
            |> builtins.filter (s: s.targetAddress != null)
            |> map (s: {
              address = s.targetAddress;
              port = s.targetPort;
              proto = "tcp";
            })
          )
          ++ cfg.egressSandbox.extraAllowedTargets
        );
      };
    };

    services.glance = {
      enable = true;
      inherit package;
      openFirewall = false;
      environmentFile = lib.mkIf (cfg.environmentFile != null) cfg.environmentFile;
      settings = settingsLib.buildSettings {
        inherit
          (cfg)
          assetsDir
          extraPages
          extraServers
          extraServices
          extraSettings
          extraWidgets
          groupByCategory
          includeClock
          includeDnsStats
          includeSearch
          includeServerStats
          listenAddress
          port
          searchEngine
          tailnetWidget
          title
          ;
        inherit entries;
        hostName = currentHost;
        inherit (o11Cfg) dnsBlocker prometheus;
        remoteServers = map (r: r.server) remoteStats;
      };
    };

    system.checks = let
      checkConfig = (pkgs.formats.yaml {}).generate "glance-check-config.yaml" (
        settingsLib.sanitizeForCheck config.services.glance.settings
      );
      checkScript = pkgs.replaceVars ../check-config.sh {
        GLANCE_BIN = lib.getExe package;
        CONFIG_FILE = checkConfig;
      };
    in [
      (pkgs.runCommand "check-glance-config" {} ''
        ${pkgs.runtimeShell} ${checkScript} "$out"
      '')
    ];
  };
}
