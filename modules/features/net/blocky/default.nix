/*
  feat/net/blocky

Enables Blocky, a fast and lightweight DNS proxy and ad-blocker for the local network.

Exposes:

- flake.nixosModules."feat/net/blocky":
*/
{...} @ flake: let
  moduleName = "feat/net/blocky";
in {
  flake.nixosModules."common/options" = {lib, ...}: {
    options.mod.${moduleName} = {
      dnsPort = lib.mkOption {
        type = lib.types.either lib.types.port lib.types.str;
        default = 53;
        description = "DNS listen port or address:port";
      };
      httpPort = lib.mkOption {
        type = lib.types.either lib.types.port lib.types.str;
        default = "127.0.0.1:4000";
        description = "HTTP listen port or address:port for API/DoH/metrics";
      };
      customDNS = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
        description = "Additional custom DNS hostname-to-IP mappings";
      };
      conditional = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
        description = "Additional conditional DNS domain-to-upstream IP mappings (auto-populated for Tailscale MagicDNS when VPN is active)";
      };
      openDnsFirewall = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to open an integer `dnsPort` (TCP/UDP) in the firewall";
      };
      openHttpFirewall = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to open an integer `httpPort` (TCP) in the firewall";
      };
      metrics = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Whether to expose Blocky's Prometheus metrics endpoint and publish its scrape target and Grafana dashboard";
        };
        path = lib.mkOption {
          type = lib.types.str;
          default = "/metrics";
          description = "HTTP path serving Blocky Prometheus exposition metrics";
        };
        apiUrl = lib.mkOption {
          type = lib.types.str;
          default = "";
          description = "Optional browser-reachable Blocky HTTP API base URL wired into the provisioned Grafana dashboard's blocking-control buttons";
        };
      };
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    netCfg = config.mod."common/site/net";
    flakeNet = flake.config.site.net;
    package = pkgs.blocky;
    allCustomDNS = flakeNet.allDnsRecords // netCfg.dnsRecords // cfg.customDNS;
    vpnDomain = flakeNet.lib.resolveTag "vpn";
    allConditional =
      lib.optionalAttrs (netCfg.vpn.available && vpnDomain != null) {
        "tail.${vpnDomain}" = "100.100.100.100";
      }
      // cfg.conditional;

    extractPort = v:
      if builtins.isInt v
      then v
      else let
        m = builtins.match "^(.*:)?([0-9]+)$" v;
      in
        if m != null
        then lib.toInt (builtins.elemAt m 1)
        else null;

    dnsPortNum = extractPort cfg.dnsPort;
    httpPortNum = extractPort cfg.httpPort;
    httpAddress =
      if builtins.isInt cfg.httpPort
      then "127.0.0.1"
      else let
        m = builtins.match "^(.*):([0-9]+)$" cfg.httpPort;
        rawHost =
          if m == null
          then ""
          else builtins.elemAt m 0;
      in
        if builtins.elem rawHost ["" "0.0.0.0" "*"]
        then "127.0.0.1"
        else if builtins.elem rawHost ["::" "[::]"]
        then "::1"
        else lib.removePrefix "[" (lib.removeSuffix "]" rawHost);

    customDnsBlock =
      if allCustomDNS == {}
      then "# No customDNS mappings configured"
      else
        "customDNS:\n  mapping:\n"
        + lib.concatStringsSep "\n" (
          lib.mapAttrsToList (name: ip: "    ${name}: ${ip}") allCustomDNS
        );

    conditionalDnsBlock =
      if allConditional == {}
      then "# No conditional DNS mappings configured"
      else
        "conditional:\n  fallbackUpstream: false\n  mapping:\n"
        + lib.concatStringsSep "\n" (
          lib.mapAttrsToList (domain: ip: "    ${domain}: ${ip}") allConditional
        );

    templateFile = pkgs.replaceVars ./config.yaml {
      DNS_PORT = toString cfg.dnsPort;
      HTTP_PORT = toString cfg.httpPort;
      CUSTOM_DNS_BLOCK = customDnsBlock;
      CONDITIONAL_DNS_BLOCK = conditionalDnsBlock;
      PROMETHEUS_BLOCK =
        if cfg.metrics.enable
        then ''
          prometheus:
            enable: true
            path: ${cfg.metrics.path}''
        else "# Prometheus metrics disabled";
    };

    checkScript = pkgs.replaceVars ./check-config.sh {
      BLOCKY_BIN = lib.getExe package;
      CONFIG_FILE = templateFile;
    };
  in {
    assertions = [
      {
        assertion = !cfg.metrics.enable || httpPortNum != null;
        message = "mod.\"${moduleName}\".metrics.enable requires `httpPort` to specify a valid TCP port.";
      }
    ];

    mod = {
      meta.imported = [moduleName];
      "common/o11y" = {
        dnsBlocker = lib.mkIf (httpPortNum != null) {
          available = true;
          kind = "blocky";
          address = httpAddress;
          port = httpPortNum;
        };
        scrapeTargets = lib.mkIf (cfg.metrics.enable && httpPortNum != null) {
          blocky = {
            address = httpAddress;
            port = httpPortNum;
            metricsPath = cfg.metrics.path;
          };
        };
        grafanaDashboards = lib.mkIf (cfg.metrics.enable && httpPortNum != null) {
          blocky =
            pkgs.runCommand "blocky-grafana.json" {
              nativeBuildInputs = [pkgs.python3];
              API_URL = cfg.metrics.apiUrl;
              SRC = "${package.src}/docs/blocky-grafana.json";
            } ''
              python3 - <<'PY'
              import json, os

              with open(os.environ["SRC"], "r", encoding="utf-8") as f:
                raw = f.read()

              raw = raw.replace("\x24{DS_PROMETHEUS}", "prometheus")
              raw = raw.replace("\x24{VAR_BLOCKY_URL}", os.environ["API_URL"])
              data = json.loads(raw)
              data.pop("__inputs", None)
              data.pop("__requires", None)
              for item in data.get("templating", {}).get("list", []):
                if item.get("name") == "DS_PROMETHEUS":
                  item["current"] = {"selected": False, "text": "Prometheus", "value": "prometheus"}

              with open(os.environ["out"], "w", encoding="utf-8") as f:
                json.dump(data, f, indent=2)
              PY
            '';
        };
      };
      "common/site/net".ports.blocky = {
        tcp =
          lib.optional (dnsPortNum != null) dnsPortNum
          ++ lib.optional (httpPortNum != null) httpPortNum;
        udp = lib.optional (dnsPortNum != null) dnsPortNum;
      };
      "common/firewall".ingress = {
        blocky-dns = {
          enable = cfg.openDnsFirewall && builtins.isInt cfg.dnsPort;
          zones = ["lan" "vpn"];
          tcp = lib.optional (builtins.isInt cfg.dnsPort) cfg.dnsPort;
          udp = lib.optional (builtins.isInt cfg.dnsPort) cfg.dnsPort;
        };
        blocky-http = {
          enable = cfg.openHttpFirewall && builtins.isInt cfg.httpPort;
          zones = ["lan" "vpn"];
          tcp = lib.optional (builtins.isInt cfg.httpPort) cfg.httpPort;
        };
      };
    };

    environment.systemPackages = [package];
    services.blocky = {
      enable = true;
      inherit package;
      # Replaced below to validate templateFile instead of services.blocky.settings
      enableConfigCheck = false;
    };

    # Overwrite default ExecStart from services.blocky to use templateFile
    systemd.services.blocky.serviceConfig.ExecStart =
      lib.mkForce "${lib.getExe package} --config ${templateFile}";

    system.checks = [
      (pkgs.runCommand "check-blocky-config" {} ''
        ${pkgs.runtimeShell} ${checkScript} "$out"
      '')
    ];
  };
}
