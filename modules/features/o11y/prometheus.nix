/*
  feat/o11y/prometheus

Enables Prometheus time-series metrics collection, scraping targets published
on `common/o11y` (plus itself and optional extra jobs) with `common/firewall`
`NFTSet` egress sandboxing.

Exposes:

- flake.nixosModules."common/options" (options.mod."feat/o11y/prometheus")
- flake.nixosModules."feat/o11y/prometheus"
*/
{lib, ...}: let
  moduleName = "feat/o11y/prometheus";
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName} = {
      listenAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Address Prometheus binds its HTTP interface and API to.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 9090;
        description = "TCP port Prometheus listens on.";
      };
      retentionTime = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "15d";
        example = "30d";
        description = "Duration to retain scraped time-series samples (`null` uses Prometheus's built-in default).";
      };
      scrapeInterval = lib.mkOption {
        type = lib.types.str;
        default = "15s";
        description = "Global default interval between target scrapes.";
      };
      extraScrapeConfigs = lib.mkOption {
        type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
        default = [];
        description = "Additional raw `services.prometheus.scrapeConfigs` entries.";
      };
      egressSandbox = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Restrict outbound connections from `prometheus.service` via kernel `nftables` UID filtering.";
        };
        allowDns = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether to allow outbound loopback DNS (`:53`) for hostname-based `extraScrapeConfigs` targets.";
        };
        internet = lib.mkOption {
          type = lib.types.enum ["none" "restricted" "full"];
          default = "none";
          description = "Outbound public internet policy for `prometheus.service`.";
        };
        extraAllowedTargets = lib.mkOption {
          default = [];
          description = "Additional outbound IP/localhost endpoints `prometheus.service` may scrape.";
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                address = lib.mkOption {
                  type = lib.types.str;
                  example = "192.168.86.138";
                  description = "Destination IPv4/IPv6 literal, CIDR, or `localhost`.";
                };
                port = lib.mkOption {
                  type = lib.types.port;
                  description = "Destination port.";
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

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    o11Cfg = config.mod."common/o11y";
    scrapeAddress =
      if builtins.elem cfg.listenAddress ["0.0.0.0" "*"]
      then "127.0.0.1"
      else if builtins.elem cfg.listenAddress ["::" "[::]"]
      then "::1"
      else lib.removePrefix "[" (lib.removeSuffix "]" cfg.listenAddress);
    formatTargetHost = addr:
      if lib.hasInfix ":" addr && !(lib.hasPrefix "[" addr)
      then "[${addr}]"
      else addr;
  in {
    mod = {
      meta.imported = [moduleName];
      "common/site/net".ports.prometheus.tcp = [cfg.port];
      "common/o11y".prometheus = {
        enable = true;
        address = scrapeAddress;
        inherit (cfg) port;
        url = "http://${formatTargetHost scrapeAddress}:${toString cfg.port}";
      };
      "common/firewall".egress.prometheus = {
        enable = cfg.egressSandbox.enable;
        required = true;
        inherit (cfg.egressSandbox) allowDns internet;
        allowedTargets =
          [
            {
              address = scrapeAddress;
              inherit (cfg) port;
              proto = "tcp";
            }
          ]
          ++ lib.mapAttrsToList (_: t: {
            inherit (t) address port;
            proto = "tcp";
          })
          o11Cfg.scrapeTargets
          ++ cfg.egressSandbox.extraAllowedTargets;
      };
    };

    services.prometheus = {
      enable = true;
      inherit (cfg) listenAddress port retentionTime;
      globalConfig.scrape_interval = cfg.scrapeInterval;
      scrapeConfigs =
        [
          {
            job_name = "prometheus";
            static_configs = [
              {
                targets = ["${formatTargetHost scrapeAddress}:${toString cfg.port}"];
              }
            ];
          }
        ]
        ++ lib.mapAttrsToList (
          name: t:
            {
              job_name = name;
              metrics_path = t.metricsPath;
              inherit (t) scheme;
              static_configs = [
                {
                  targets = ["${formatTargetHost t.address}:${toString t.port}"];
                }
              ];
            }
            // lib.optionalAttrs (t.scrapeInterval != null) {
              scrape_interval = t.scrapeInterval;
            }
        )
        o11Cfg.scrapeTargets
        ++ cfg.extraScrapeConfigs;
    };
  };
}
