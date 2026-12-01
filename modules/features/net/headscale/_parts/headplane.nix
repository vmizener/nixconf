# Headplane web UI options, reverse-proxy registration, proxy SSO auth, and secret automation for `feat/net/headscale`.
{lib, ...} @ flake: let
  moduleName = "feat/net/headscale";
  webUiCookieSecretPath = "/var/lib/headplane/cookie_secret";
  webUiApiKeyPath = "/var/lib/headplane/api_key";
  # Rotate at 60 days ahead of Headscale's 90-day API key expiration.
  apiKeyMaxAgeSeconds = 60 * 86400;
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
    # Only delegate Headplane login to `Remote-*` headers when Caddy enforces Authelia `forward_auth`.
    useProxyAuth = netCfg.forwardAuth.enable;

    # Nixpkgs' `services.headplane` option schema (0.7.0) does not yet expose `server.proxy_auth`,
    # so mirror upstream's null/{}/agent pruning and inject `proxy_auth` into `/etc/headplane/config.yaml`.
    headplaneConfigFile = let
      rawSettings = config.services.headplane.settings;
      agentSettings = rawSettings.integration.agent;
      prunedSettings =
        lib.converge (
          lib.filterAttrsRecursive (
            _: v:
              !builtins.elem v [
                {}
                null
              ]
          )
        ) (
          rawSettings
          // {
            integration =
              rawSettings.integration
              // {
                agent =
                  if agentSettings == null || !agentSettings.enabled
                  then null
                  else agentSettings;
              };
          }
        );
      withProxyAuth = lib.recursiveUpdate prunedSettings {
        server.proxy_auth = {
          enabled = true;
          user_header = "Remote-User";
          email_header = "Remote-Email";
          name_header = "Remote-Name";
          # Only accept identity headers over loopback from the local Caddy reverse proxy.
          allowed_cidrs = [
            "127.0.0.1/32"
            "::1/128"
          ];
        };
      };
    in
      (pkgs.formats.yaml {}).generate "headplane-config.yaml" withProxyAuth;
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
            if useProxyAuth
            then "sso"
            else "none";
          portal = {
            title = "Headplane";
            description = "Tailnet mesh & ACLs";
            category = "Networking";
            icon = "sh:headplane";
            healthPath = "/admin/healthz";
          };
        };
      };

      services.headplane = {
        enable = true;
        settings = {
          server = {
            host = "127.0.0.1";
            inherit (cfg.webUi) port;
            base_url = lib.mkIf (cfg.webUi.domain != null) "https://${flakeNet.lib.qualifyKeyFor cfg.webUi.domain cfg.webUi.subdomain}";
            cookie_secret_path = webUiCookieSecretPath;
            cookie_secure = true;
            cookie_max_age = 30 * 24 * 3600;
          };
          headscale = {
            url = "http://127.0.0.1:${toString cfg.port}";
            public_url = "https://${
              if cfg.domain != null
              then toString (flakeNet.lib.qualifyKeyFor cfg.domain cfg.subdomain)
              else ""
            }";
            config_path = config.services.headscale.configFile;
            # Required for Headplane `proxy_auth` (and agent/OIDC) to query Headscale server-side.
            api_key_path = webUiApiKeyPath;
          };
        };
      };

      environment.etc."headplane/config.yaml".source = lib.mkIf useProxyAuth (lib.mkForce headplaneConfigFile);

      systemd = {
        services = {
          headplane = {
            restartTriggers = lib.optional useProxyAuth headplaneConfigFile;
            serviceConfig.ExecStartPre = [
              "${pkgs.runtimeShell} ${pkgs.replaceVars ../ensure-cookie-secret.sh {
                COOKIE_SECRET_PATH = webUiCookieSecretPath;
                OPENSSL_BIN = lib.getExe pkgs.openssl;
              }}"
              "${pkgs.runtimeShell} ${pkgs.replaceVars ../ensure-api-key.sh {
                API_KEY_PATH = webUiApiKeyPath;
                HEADSCALE_BIN = lib.getExe config.services.headscale.package;
                HEADSCALE_SOCKET = config.services.headscale.settings.unix_socket;
                JQ_BIN = lib.getExe pkgs.jq;
                MAX_AGE_SECONDS = toString apiKeyMaxAgeSeconds;
                KEY_EXPIRATION = "90d";
              }}"
            ];
          };

          headplane-api-key-rotate = {
            description = "Rotate Headplane's Headscale API key before expiry";
            after = ["headplane.service"];
            serviceConfig = {
              Type = "oneshot";
              ExecStart = "${pkgs.runtimeShell} ${pkgs.replaceVars ../rotate-api-key.sh {
                API_KEY_PATH = webUiApiKeyPath;
                MAX_AGE_SECONDS = toString apiKeyMaxAgeSeconds;
                SYSTEMCTL_BIN = "${config.systemd.package}/bin/systemctl";
              }}";
            };
          };
        };

        timers.headplane-api-key-rotate = {
          wantedBy = ["timers.target"];
          timerConfig = {
            OnCalendar = "daily";
            Persistent = true;
            RandomizedDelaySec = "1h";
          };
        };
      };
    };
  };
}
