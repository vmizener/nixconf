/*
  feat/o11y/grafana

Enables Grafana behind the local Caddy reverse proxy (`common/site/net`) with
Authelia `forward_auth` SSO (`[auth.proxy]`), declarative Prometheus datasource
and `common/o11y` dashboard provisioning, and `common/firewall` egress
sandboxing.

Exposes:

- flake.nixosModules."common/options" (options.mod."feat/o11y/grafana")
- flake.nixosModules."feat/o11y/grafana"
*/
{lib, ...} @ flake: let
  moduleName = "feat/o11y/grafana";
  flakeNet = flake.config.site.net;
in {
  flake.nixosModules."common/options" = {config, ...}: let
    selfCfg = config.mod.${moduleName};
  in {
    options.mod.${moduleName} = {
      domainTag = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "dev";
        description = "Select the unique domain in `site.net.domains` carrying this tag.";
      };
      domain = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default =
          if selfCfg.domainTag != null
          then flakeNet.lib.resolveTag selfCfg.domainTag
          else null;
        defaultText = lib.literalExpression ''
          if config.mod."${moduleName}".domainTag != null
          then site.net.lib.resolveTag config.mod."${moduleName}".domainTag
          else null
        '';
        description = "Target domain key in `site.net.domains` hosting Grafana (`<subdomain>.<domain>`).";
      };
      subdomain = lib.mkOption {
        type = lib.types.str;
        default = "grafana";
        description = "Subdomain label under `domain` where Grafana is served.";
      };
      access = lib.mkOption {
        type = lib.types.enum ["lan" "public"];
        default = "lan";
        description = "Client reachability policy when auto-registering Grafana on `site.net.proxyHost`.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 3001;
        description = "Local loopback TCP port Grafana listens on.";
      };
      auth = lib.mkOption {
        type = lib.types.enum ["auto" "sso" "none"];
        default = "auto";
        description = ''
          Authentication policy for Grafana behind the reverse proxy:
          - `"auto"`: Use Authelia `forward_auth` + Grafana `[auth.proxy]` whenever `mod."common/site/net".forwardAuth.enable` is true.
          - `"sso"`: Require `forward_auth` + `[auth.proxy]`.
          - `"none"`: Use Grafana's built-in login without `forward_auth`.
        '';
      };
      orgRole = lib.mkOption {
        type = lib.types.enum ["Viewer" "Editor" "Admin"];
        default = "Admin";
        description = "Organization role automatically assigned to newly provisioned users.";
      };
      secretKeyFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional runtime file providing Grafana's `security.secret_key` (defaults to an auto-generated file in `services.grafana.dataDir`).";
      };
      extraDashboards = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = {};
        description = "Additional dashboard JSON files provisioned alongside `common/o11y.grafanaDashboards`, keyed by filename stem.";
      };
      egressSandbox = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Restrict outbound connections from `grafana.service` via kernel `nftables` UID filtering.";
        };
        internet = lib.mkOption {
          type = lib.types.enum ["none" "restricted" "full"];
          default = "none";
          description = "Outbound public internet policy for `grafana.service`.";
        };
        extraAllowedTargets = lib.mkOption {
          default = [];
          description = "Additional outbound IP/localhost endpoints `grafana.service` may connect to.";
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                address = lib.mkOption {
                  type = lib.types.str;
                  example = "127.0.0.1";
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

  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    netCfg = config.mod."common/site/net";
    o11Cfg = config.mod."common/o11y";
    serverFqdn =
      if cfg.domain != null
      then flakeNet.lib.qualifyKeyFor cfg.domain cfg.subdomain
      else null;
    useSso =
      if cfg.auth == "auto"
      then netCfg.forwardAuth.enable
      else cfg.auth == "sso";
    secretKeyPath =
      if cfg.secretKeyFile != null
      then toString cfg.secretKeyFile
      else "${config.services.grafana.dataDir}/secret_key";
    allDashboards = o11Cfg.grafanaDashboards // cfg.extraDashboards;
    hasPrometheus = o11Cfg.prometheus.available && o11Cfg.prometheus.url != null;
  in {
    assertions = flakeNet.lib.domainAssertions {
      inherit (cfg) domain domainTag;
      optionPrefix = "mod.\"${moduleName}\"";
    };

    mod = {
      meta.imported = [moduleName];
      "common/site/net" = {
        ports.grafana.tcp = [cfg.port];
        services =
          lib.optionalAttrs (flakeNet.lib.canAutoRegisterService {
            currentHost = config.networking.hostName;
            inherit (cfg) domain;
            fqdn = serverFqdn;
            hasLocalProxy = netCfg.proxy.available;
          }) {
            grafana = {
              inherit (cfg) access domain port subdomain;
              auth =
                if useSso
                then "sso"
                else "none";
              portal = {
                title = "Grafana";
                description = "Metrics & dashboards";
                category = "Observability";
                icon = "sh:grafana";
                healthPath = "/api/health";
              };
            };
          };
      };
      "common/firewall".egress.grafana = {
        enable = cfg.egressSandbox.enable;
        required = true;
        allowDns = false;
        inherit (cfg.egressSandbox) internet;
        allowedTargets =
          lib.optional (o11Cfg.prometheus.available && o11Cfg.prometheus.address != null && o11Cfg.prometheus.port != null) {
            inherit (o11Cfg.prometheus) address port;
            proto = "tcp";
          }
          ++ cfg.egressSandbox.extraAllowedTargets;
      };
    };

    services.grafana = {
      enable = true;
      openFirewall = false;
      settings =
        {
          server =
            {
              http_addr = "127.0.0.1";
              http_port = cfg.port;
            }
            // lib.optionalAttrs (serverFqdn != null) {
              domain = serverFqdn;
              root_url = "https://${serverFqdn}/";
            };
          security = {
            secret_key = "$__file{${secretKeyPath}}";
            cookie_secure = true;
            disable_initial_admin_creation = useSso;
            disable_gravatar = true;
          };
          analytics = {
            reporting_enabled = false;
            check_for_updates = false;
            check_for_plugin_updates = false;
            feedback_links_enabled = false;
          };
          users = {
            allow_sign_up = false;
            auto_assign_org = true;
            auto_assign_org_role = cfg.orgRole;
            default_theme = "system";
          };
        }
        // lib.optionalAttrs useSso {
          auth = {
            disable_login_form = true;
            disable_signout_menu = true;
          };
          "auth.basic".enabled = false;
          "auth.proxy" = {
            enabled = true;
            header_name = "Remote-User";
            header_property = "username";
            auto_sign_up = true;
            sync_ttl = 15;
            whitelist = "127.0.0.1";
            headers = "Name:Remote-Name Email:Remote-Email";
            enable_login_token = false;
          };
        };
      provision = {
        enable = hasPrometheus || allDashboards != {};
        datasources.settings = lib.mkIf hasPrometheus {
          apiVersion = 1;
          prune = true;
          datasources = [
            {
              name = "Prometheus";
              uid = "prometheus";
              type = "prometheus";
              access = "proxy";
              inherit (o11Cfg.prometheus) url;
              isDefault = true;
              editable = false;
            }
          ];
        };
        dashboards.settings = lib.mkIf (allDashboards != {}) {
          apiVersion = 1;
          providers = [
            {
              name = "nixconf";
              type = "file";
              disableDeletion = true;
              editable = false;
              options = {
                path = pkgs.linkFarm "grafana-dashboards" (
                  lib.mapAttrsToList (name: path: {
                    name = "${name}.json";
                    inherit path;
                  })
                  allDashboards
                );
                foldersFromFilesStructure = false;
              };
            }
          ];
        };
      };
    };

    systemd.services.grafana = {
      after = lib.optional o11Cfg.prometheus.available "prometheus.service";
      wants = lib.optional o11Cfg.prometheus.available "prometheus.service";
      serviceConfig.ExecStartPre = lib.mkIf (cfg.secretKeyFile == null) [
        "${pkgs.runtimeShell} ${pkgs.replaceVars ./ensure-secret-key.sh {
          SECRET_KEY_PATH = secretKeyPath;
          OPENSSL_BIN = lib.getExe pkgs.openssl;
        }}"
      ];
    };
  };
}
