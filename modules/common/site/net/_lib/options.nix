# Reverse-proxied service submodule schema shared by `site.net.hosts.*.services`
# and `mod."common/site/net".services`.
{lib}: {
  mkServiceSubmodule = siteNet:
    lib.types.submodule ({
      config,
      name,
      ...
    }: let
      domainCfg =
        if config.domain != null
        then siteNet.domains.${config.domain} or null
        else null;
    in {
      options = {
        port = lib.mkOption {
          type = lib.types.port;
          description = "Port the service listens on";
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
      };
    });
}
