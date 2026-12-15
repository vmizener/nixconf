# Reverse-proxied service submodule schema shared by `site.net.hosts.*.services`
# and `mod."common/site/net".services`.
{lib}: let
  mkPortalOptions = {
    defaultShow,
    defaultShowText ? null,
  }: {
    show = lib.mkOption (
      {
        type = lib.types.bool;
        default = defaultShow;
        description = "Whether portal/dashboard features (e.g. `feat/net/portal/glance`) advertise this service";
      }
      // lib.optionalAttrs (defaultShowText != null) {
        defaultText = defaultShowText;
      }
    );
    title = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Display title shown on portal dashboards (defaults to the service key)";
    };
    description = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Short description shown on portal dashboards";
    };
    category = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "Networking";
      description = "Optional grouping label for portal dashboards";
    };
    icon = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "sh:grafana";
      description = "Optional dashboard icon identifier (e.g. `sh:<slug>`, `si:<slug>`, or asset path/URL)";
    };
    healthPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/api/health";
      description = "Optional HTTP path appended to the direct upstream URL when a dashboard probes service health";
    };
  };
in {
  mkServiceSubmodule = siteNet:
    lib.types.submodule ({
      config,
      name,
      ...
    }: let
      parentCfg = config;
      serviceName = name;
      domainCfg =
        if config.domain != null
        then siteNet.domains.${config.domain} or null
        else null;
    in {
      options = {
        port = lib.mkOption {
          type = lib.types.nullOr lib.types.port;
          default = null;
          description = "Port the service listens on (required unless `redirectTo` is set)";
        };
        backend = lib.mkOption {
          type = lib.types.str;
          default = name;
          description = "Logical backend daemon identifier owning `port` (shared across multiple virtual hosts served by the same process, e.g. `\"authelia\"`)";
        };
        domainTag = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "dev";
          description = "Select the unique domain in `site.net.domains` carrying this tag";
        };
        domain = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default =
            if config.domainTag != null
            then siteNet.lib.resolveTag config.domainTag
            else siteNet.defaultDomain;
          defaultText = lib.literalExpression ''
            if config.domainTag != null
            then config.site.net.lib.resolveTag config.domainTag
            else config.site.net.defaultDomain
          '';
          description = "Target domain key in `site.net.domains` (resolved from `domainTag` or `defaultDomain` unless set explicitly)";
        };
        subdomain = lib.mkOption {
          type = lib.types.str;
          default = name;
          description = "Subdomain label under `domain` (e.g. `\"vpn\"` -> `\"vpn.<domain>\"`, or `\"@\"` for the zone apex)";
        };
        protocol = lib.mkOption {
          type = lib.types.enum ["http" "https"];
          default = "http";
          description = "Upstream protocol used by the service";
        };
        rootRedirect = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "/admin";
          description = "Optional path target for HTTP 302 redirects from `/` before `reverse_proxy`";
        };
        redirectTo = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "https://home.example.dev";
          description = "Optional target URL for a redirect-only virtual host (`redir <target>{uri} <code>`); skips `reverse_proxy` and `ports` tracking";
        };
        redirectCode = lib.mkOption {
          type = lib.types.enum [301 302 307 308];
          default = 302;
          description = "HTTP status code emitted when `redirectTo` is set";
        };
        access = lib.mkOption {
          type = lib.types.enum ["lan" "public"];
          default =
            if domainCfg != null
            then domainCfg.access
            else "lan";
          defaultText = lib.literalExpression "config.site.net.domains.<domain>.access";
          description = "Client reachability policy for this service (inherits from `domain` by default)";
        };
        auth = lib.mkOption {
          type = lib.types.enum ["sso" "none"];
          default =
            if config.access == "public" && (domainCfg == null || domainCfg.access != "public")
            then "sso"
            else if domainCfg != null
            then domainCfg.defaultAuth
            else "none";
          defaultText = lib.literalExpression ''
            if config.access == "public" && domain.access != "public"
            then "sso"
            else config.site.net.domains.<domain>.defaultAuth
          '';
          description = "Proxy authentication policy enforced before `reverse_proxy`";
        };
        portal = mkPortalOptions {
          defaultShow = config.redirectTo == null;
          defaultShowText = lib.literalExpression "redirectTo == null";
        };
        routes = lib.mkOption {
          default = {};
          description = "Optional path-prefix sub-routes mounted on this virtual host ahead of the primary service upstream (keyed by leading-slash path prefix, e.g. `\"/console\"`)";
          type = lib.types.attrsOf (
            lib.types.submodule ({
              config,
              name,
              ...
            }: {
              options = {
                root = lib.mkOption {
                  type = lib.types.nullOr lib.types.path;
                  default = null;
                  description = "Static file root directory served via reverse-proxy `file_server` (mutually exclusive with `port`)";
                };
                port = lib.mkOption {
                  type = lib.types.nullOr lib.types.port;
                  default = null;
                  description = "Upstream TCP port for a proxied sub-route (mutually exclusive with `root`)";
                };
                protocol = lib.mkOption {
                  type = lib.types.enum ["http" "https"];
                  default = "http";
                  description = "Upstream protocol used when `port` is set";
                };
                backend = lib.mkOption {
                  type = lib.types.str;
                  default = "${serviceName}:${lib.removePrefix "/" name}";
                  defaultText = lib.literalExpression ''"<service>:<route>"'';
                  description = "Logical backend daemon identifier owning `port` for host port tracking";
                };
                stripPrefix = lib.mkOption {
                  type = lib.types.bool;
                  default = config.root != null;
                  defaultText = lib.literalExpression "root != null";
                  description = "Strip the matched route prefix before handling (`handle_path` vs. `handle`)";
                };
                trailingSlashRedirect = lib.mkOption {
                  type = lib.types.bool;
                  default = config.root != null;
                  defaultText = lib.literalExpression "root != null";
                  description = "Emit an HTTP 308 redirect from `<prefix>` to `<prefix>/` so relative asset URLs resolve under the sub-path";
                };
                access = lib.mkOption {
                  type = lib.types.enum ["lan" "public"];
                  default = parentCfg.access;
                  defaultText = lib.literalExpression "parent service `access`";
                  description = "Client reachability policy for this sub-route (inherits from the parent service by default)";
                };
                auth = lib.mkOption {
                  type = lib.types.enum ["sso" "none"];
                  default = parentCfg.auth;
                  defaultText = lib.literalExpression "parent service `auth`";
                  description = "Proxy authentication policy enforced on this sub-route (inherits from the parent service by default)";
                };
                portal = mkPortalOptions {
                  defaultShow = false;
                };
              };
            })
          );
        };
      };
    });
}
