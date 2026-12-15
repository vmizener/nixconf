# Core Authelia SSO (`forward_auth`) options, settings, secrets, and config validation for `feat/net/authelia`.
{lib, ...} @ flake: let
  moduleName = "feat/net/authelia";
  stateDir = "/var/lib/authelia-main";
  credsDir = "/run/credentials/authelia-main.service";
  settingsLib = import ../_lib/settings.nix {inherit lib;};
in {
  flake.nixosModules."common/options" = {config, ...}: let
    selfCfg = config.mod.${moduleName};
  in {
    options.mod.${moduleName} = {
      port = lib.mkOption {
        type = lib.types.port;
        default = 9091;
        description = "Local loopback TCP port Authelia listens on";
      };
      domainTag = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "sso";
        description = "Select the unique domain in `site.net.domains` carrying this tag";
      };
      domain = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default =
          if selfCfg.domainTag != null
          then flake.config.site.net.lib.resolveTag selfCfg.domainTag
          else null;
        defaultText = lib.literalExpression ''
          if config.mod."feat/net/authelia".domainTag != null
          then site.net.lib.resolveTag config.mod."feat/net/authelia".domainTag
          else null
        '';
        description = "Target domain key in `site.net.domains` hosting the Authelia portal and session cookie scope";
      };
      subdomain = lib.mkOption {
        type = lib.types.str;
        default = "auth";
        description = "Subdomain label under `domain` for the Authelia portal";
      };
      jwtSecretFile =
        settingsLib.mkSecretFileOption "services/authelia/jwt_secret"
        "Runtime secret file for Authelia identity validation JWT signing";
      storageEncryptionKeyFile =
        settingsLib.mkSecretFileOption "services/authelia/storage_encryption_key"
        "Runtime secret file for Authelia SQLite storage encryption";
      sessionSecretFile =
        settingsLib.mkSecretFileOption "services/authelia/session_secret"
        "Runtime secret file for Authelia session cookie encryption";
      usersFile =
        settingsLib.mkSecretFileOption "services/authelia/users_yml"
        "Runtime YAML user database file loaded into Authelia";
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    flakeNet = flake.config.site.net;
    package = pkgs.authelia;
    cookieDomain =
      if cfg.domain != null
      then cfg.domain
      else flakeNet.defaultDomain;
    ssoDomains = settingsLib.ssoDomainsFor {
      inherit cookieDomain;
      inherit (flakeNet) domains;
    };
    secretPath = settingsLib.secretPathOr config.sops.secrets;
  in {
    assertions =
      flakeNet.lib.domainAssertions {
        inherit (cfg) domain domainTag;
        optionPrefix = "mod.\"${moduleName}\"";
      }
      ++ [
        {
          assertion = cfg.domain == null || lib.hasInfix "." cfg.domain;
          message = "mod.\"${moduleName}\".domain ('${toString cfg.domain}') must be a multi-label domain name (contains '.') for Authelia session cookies.";
        }
      ];

    mod."common/site/net" = let
      autoAuthDomains = settingsLib.autoAuthDomainsFor {
        inherit flakeNet ssoDomains;
        inherit (cfg) subdomain;
      };
      publicSsoInventoryDomains = settingsLib.publicSsoInventoryDomainsFor flakeNet.hosts;
    in {
      ports.authelia.tcp = [cfg.port];
      forwardAuth = {
        enable = lib.mkDefault true;
        address = lib.mkDefault "127.0.0.1:${toString cfg.port}";
      };
      services = builtins.listToAttrs (
        map (
          d:
            lib.nameValuePair "auth-${d}" (
              {
                backend = "authelia";
                inherit (cfg) port subdomain;
                domain = d;
                auth = "none";
                portal = {
                  title =
                    if builtins.length ssoDomains > 1
                    then "Authelia (${d})"
                    else "Authelia";
                  description = "SSO & 2FA portal";
                  category = "Security";
                  icon = "sh:authelia";
                  healthPath = "/api/health";
                };
              }
              // lib.optionalAttrs (builtins.elem d publicSsoInventoryDomains) {
                access = "public";
              }
            )
        )
        autoAuthDomains
      );
    };

    sops.secrets =
      lib.optionalAttrs (cfg.jwtSecretFile == null) {
        "services/authelia/jwt_secret" = {};
      }
      // lib.optionalAttrs (cfg.storageEncryptionKeyFile == null) {
        "services/authelia/storage_encryption_key" = {};
      }
      // lib.optionalAttrs (cfg.sessionSecretFile == null) {
        "services/authelia/session_secret" = {};
      }
      // lib.optionalAttrs (cfg.usersFile == null) {
        "services/authelia/users_yml" = {};
      };

    # Ensure local daemons (e.g. Headscale OIDC discovery) resolve auth.<domain>
    # via loopback Caddy even before public DNS or the external relay is live.
    networking.hosts."127.0.0.1" = lib.mkIf (cfg.domain != null) (
      ssoDomains
      |> builtins.filter (d: lib.hasInfix "." d)
      |> map (d: flakeNet.lib.qualifyKeyFor d cfg.subdomain)
    );

    services.authelia.instances.main = {
      enable = true;
      inherit package;
      secrets = {
        jwtSecretFile = secretPath cfg.jwtSecretFile "services/authelia/jwt_secret";
        storageEncryptionKeyFile = secretPath cfg.storageEncryptionKeyFile "services/authelia/storage_encryption_key";
        sessionSecretFile = secretPath cfg.sessionSecretFile "services/authelia/session_secret";
      };
      settings = settingsLib.mkCoreSettings {
        inherit cookieDomain credsDir ssoDomains stateDir;
        inherit (cfg) port subdomain;
        inherit (flakeNet.lib) qualifyKeyFor;
      };
    };

    systemd.services.authelia-main.serviceConfig.LoadCredential = [
      "users.yml:${toString (secretPath cfg.usersFile "services/authelia/users_yml")}"
    ];

    system.checks = let
      checkScript = pkgs.replaceVars ../check-config.sh {
        AUTHELIA_BIN = lib.getExe package;
        OPENSSL_BIN = lib.getExe pkgs.openssl;
        CONFIG_FILE = (pkgs.formats.yaml {}).generate "authelia-check-config.yml" config.services.authelia.instances.main.settings;
        # String interpolation copies `oidc-jwks.yaml` into the store and preserves the sandbox reference.
        OIDC_JWKS_FILE = "${../oidc-jwks.yaml}";
        COOKIE_DOMAIN = cookieDomain;
        CREDS_DIR = credsDir;
        STATE_DIR = stateDir;
        ENABLE_OIDC = lib.boolToString cfg.enableOidc;
      };
    in
      lib.mkIf (cfg.domain != null) [
        (pkgs.runCommand "check-authelia-config" {} ''
          ${pkgs.runtimeShell} ${checkScript} "$out"
        '')
      ];
  };
}
