# Reverse-proxy, zone-apex redirect, and SSO policy options for `feat/net/portal/glance`.
{lib, ...} @ flake: let
  moduleName = "feat/net/portal/glance";
  flakeNet = flake.config.site.net;
in {
  flake.nixosModules."common/options" = {config, ...}: let
    selfCfg = config.mod.${moduleName};
    domainCfg =
      if selfCfg.domain != null
      then flakeNet.domains.${selfCfg.domain} or null
      else null;
  in {
    options.mod.${moduleName} = {
      port = lib.mkOption {
        type = lib.types.port;
        default = 3002;
        description = "Local loopback TCP port Glance listens on.";
      };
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
        description = "Target domain key in `site.net.domains` hosting Glance (`<subdomain>.<domain>`).";
      };
      subdomain = lib.mkOption {
        type = lib.types.str;
        default = "home";
        description = "Subdomain label under `domain` where Glance is served (`\"@\"` for the zone apex).";
      };
      apexRedirect = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Register a redirect-only virtual host at the zone apex (`@`) redirecting to `https://<subdomain>.<domain>`.";
      };
      apexRedirectCode = lib.mkOption {
        type = lib.types.enum [301 302 307 308];
        default = 302;
        description = "HTTP status code used for the zone-apex redirect when `apexRedirect` is true.";
      };
      access = lib.mkOption {
        type = lib.types.enum ["lan" "public"];
        default =
          if domainCfg != null
          then domainCfg.access
          else "lan";
        defaultText = lib.literalExpression ''domain.access or "lan"'';
        description = "Client reachability policy when auto-registering Glance on `site.net.proxyHost`.";
      };
      auth = lib.mkOption {
        type = lib.types.enum ["auto" "sso" "none"];
        default = "auto";
        description = ''
          Proxy authentication policy applied before `reverse_proxy`:
          - `"auto"`: Inherit `domain.defaultAuth` (and require `"sso"` for `"public"` overrides on `"lan"` domains).
          - `"sso"`: Require Authelia `forward_auth`.
          - `"none"`: Skip `forward_auth` and rely on `access` / network reachability.
        '';
      };
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    netCfg = config.mod."common/site/net";
    domainCfg =
      if cfg.domain != null
      then flakeNet.domains.${cfg.domain} or null
      else null;
    serverFqdn =
      if cfg.domain != null
      then flakeNet.lib.qualifyKeyFor cfg.domain cfg.subdomain
      else null;
    resolvedAuth =
      if cfg.auth == "auto"
      then
        if cfg.access == "public" && (domainCfg == null || domainCfg.access != "public")
        then "sso"
        else if domainCfg != null
        then domainCfg.defaultAuth
        else "none"
      else cfg.auth;
    currentHost = config.networking.hostName;
  in {
    assertions =
      flakeNet.lib.domainAssertions {
        inherit (cfg) domain domainTag;
        optionPrefix = "mod.\"${moduleName}\"";
      }
      ++ [
        {
          assertion = !(cfg.apexRedirect && cfg.subdomain == "@");
          message = "mod.\"${moduleName}\": `apexRedirect = true` requires `subdomain` to differ from `@`.";
        }
        {
          assertion = resolvedAuth != "sso" || (netCfg.forwardAuth.enable && netCfg.forwardAuth.address != null);
          message = "mod.\"${moduleName}\": resolved auth = \"sso\", but mod.\"common/site/net\".forwardAuth is not enabled.";
        }
      ];

    mod."common/site/net" = {
      ports.glance.tcp = [cfg.port];
      services =
        lib.optionalAttrs (flakeNet.lib.canAutoRegisterService {
          inherit currentHost;
          inherit (cfg) domain;
          fqdn = serverFqdn;
          hasLocalProxy = netCfg.proxy.available;
        }) {
          glance = {
            inherit (cfg) access domain port subdomain;
            auth = resolvedAuth;
            portal.show = false;
          };
        }
        // lib.optionalAttrs (cfg.apexRedirect
          && serverFqdn != null
          && flakeNet.lib.canAutoRegisterService {
            inherit currentHost;
            inherit (cfg) domain;
            fqdn = cfg.domain;
            hasLocalProxy = netCfg.proxy.available;
          }) {
          glance-apex = {
            inherit (cfg) access domain;
            subdomain = "@";
            auth = resolvedAuth;
            redirectTo = "https://${serverFqdn}";
            redirectCode = cfg.apexRedirectCode;
            portal.show = false;
          };
        };
    };
  };
}
