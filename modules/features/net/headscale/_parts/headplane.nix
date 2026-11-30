# Headplane web UI options, reverse-proxy registration, and cookie secret setup for `feat/net/headscale`.
{lib, ...} @ flake: let
  moduleName = "feat/net/headscale";
  webUiCookieSecretPath = "/var/lib/headplane/cookie_secret";
in {
  flake.nixosModules."common/options" = {config, ...}: let
    selfCfg = config.mod.${moduleName};
  in {
    options.mod.${moduleName}.webUi = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable the Headplane web UI for Headscale behind the local reverse proxy";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 3000;
        description = "Local loopback TCP port Headplane listens on";
      };
      domain = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default =
          if selfCfg.domain != null
          then selfCfg.domain
          else flake.config.site.net.defaultDomain;
        defaultText = lib.literalExpression ''config.mod."feat/net/headscale".domain or site.net.defaultDomain'';
        description = "Target domain key in `site.net.domains` hosting the Headplane web UI";
      };
      subdomain = lib.mkOption {
        type = lib.types.str;
        default = "headplane";
        description = "Subdomain label under `webUi.domain` for the Headplane web UI";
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
    flakeNet = flake.config.site.net;
  in {
    config = lib.mkIf cfg.webUi.enable {
      assertions = flakeNet.lib.domainAssertions {
        inherit (cfg.webUi) domain;
        optionPrefix = "mod.\"${moduleName}\".webUi";
      };

      mod."common/site/net" = {
        ports.headplane.tcp = [cfg.webUi.port];
        services.headplane = {
          inherit (cfg.webUi) domain port subdomain;
          rootRedirect = "/admin";
          access = "lan";
          auth =
            if netCfg.forwardAuth.enable
            then "sso"
            else "none";
        };
      };

      services.headplane = let
        webUiFqdn =
          if cfg.webUi.domain != null
          then flakeNet.lib.qualifyKeyFor cfg.webUi.domain cfg.webUi.subdomain
          else null;
        serverDomain =
          if cfg.domain != null
          then flakeNet.lib.qualifyKeyFor cfg.domain cfg.subdomain
          else null;
      in {
        enable = true;
        settings = {
          server = {
            host = "127.0.0.1";
            inherit (cfg.webUi) port;
            base_url = lib.mkIf (webUiFqdn != null) "https://${webUiFqdn}";
            cookie_secret_path = webUiCookieSecretPath;
            cookie_secure = true;
            cookie_max_age = 30 * 24 * 3600;
          };
          headscale = {
            url = "http://127.0.0.1:${toString cfg.port}";
            public_url = "https://${toString serverDomain}";
            config_path = config.services.headscale.configFile;
          };
        };
      };

      systemd.services.headplane = let
        ensureCookieSecretScript = pkgs.replaceVars ../ensure-cookie-secret.sh {
          COOKIE_SECRET_PATH = webUiCookieSecretPath;
          OPENSSL_BIN = lib.getExe pkgs.openssl;
        };
      in {
        serviceConfig.ExecStartPre = ["${pkgs.runtimeShell} ${ensureCookieSecretScript}"];
      };
    };
  };
}
