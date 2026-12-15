/*
  common/o11y

Shared NixOS observability broker (`common/o11y`), decoupling Prometheus
scrape target publishing, local Prometheus server discovery, and Grafana
dashboard provisioning across feature modules.

Exposes:

- flake.nixosModules."common/options" (options.mod."common/o11y")
- flake.nixosModules."common/o11y"
*/
{lib, ...}: let
  moduleName = "common/o11y";

  scrapeTargetSubmodule = lib.types.submodule {
    options = {
      address = lib.mkOption {
        type = lib.types.str;
        example = "127.0.0.1";
        description = "Target IP literal or `localhost` scraped by Prometheus.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        description = "Target TCP port exposing metrics.";
      };
      metricsPath = lib.mkOption {
        type = lib.types.str;
        default = "/metrics";
        description = "HTTP path serving Prometheus exposition metrics.";
      };
      scheme = lib.mkOption {
        type = lib.types.enum ["http" "https"];
        default = "http";
        description = "HTTP scheme used to scrape this target.";
      };
      scrapeInterval = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "15s";
        description = "Optional per-job scrape interval overriding Prometheus's global default.";
      };
    };
  };
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName} = {
      scrapeTargets = lib.mkOption {
        type = lib.types.attrsOf scrapeTargetSubmodule;
        default = {};
        description = "Prometheus scrape targets published by host features, keyed by job name.";
      };
      prometheus = {
        available = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether a local Prometheus instance is enabled on this host.";
        };
        address = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Loopback or LAN IP address where the local Prometheus server is reachable.";
        };
        port = lib.mkOption {
          type = lib.types.nullOr lib.types.port;
          default = null;
          description = "TCP port where the local Prometheus server listens.";
        };
        url = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "HTTP base URL of the local Prometheus server for datasource provisioning.";
        };
      };
      grafanaDashboards = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = {};
        description = "Grafana dashboard JSON files published by feature modules, keyed by dashboard filename stem.";
      };
      dnsBlocker = {
        available = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether a local DNS blocker HTTP status API (e.g. Blocky) is active on this host.";
        };
        kind = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "blocky";
          description = "DNS blocker implementation identifier (e.g. `\"blocky\"`).";
        };
        address = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "127.0.0.1";
          description = "Loopback or host address serving the DNS blocker HTTP API.";
        };
        port = lib.mkOption {
          type = lib.types.nullOr lib.types.port;
          default = null;
          description = "TCP port serving the DNS blocker HTTP API.";
        };
      };
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
  in {
    mod.meta.imported = [moduleName];

    assertions =
      lib.optional cfg.prometheus.available {
        assertion = cfg.prometheus.address != null && cfg.prometheus.port != null && cfg.prometheus.url != null;
        message = "mod.\"${moduleName}\".prometheus.available requires `address`, `port`, and `url` to be set.";
      }
      ++ lib.optional cfg.dnsBlocker.available {
        assertion = cfg.dnsBlocker.address != null && cfg.dnsBlocker.port != null;
        message = "mod.\"${moduleName}\".dnsBlocker.available requires `address` and `port` to be set.";
      };
  };
}
