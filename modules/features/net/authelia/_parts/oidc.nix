# OpenID Connect 1.0 provider options, Headscale client policy, and secrets for `feat/net/authelia`.
{lib, ...} @ flake: let
  moduleName = "feat/net/authelia";
  settingsLib = import ../_lib/settings.nix {inherit lib;};
in {
  flake.nixosModules."common/options" = {config, ...}: {
    options.mod.${moduleName} = {
      enableOidc = lib.mkOption {
        type = lib.types.bool;
        default = config.mod."common/site/net".oidc.requested;
        defaultText = lib.literalExpression ''config.mod."common/site/net".oidc.requested'';
        description = "Enable Authelia's OpenID Connect 1.0 provider (`group:devs`)";
      };
      oidcHmacSecretFile =
        settingsLib.mkSecretFileOption "services/authelia/oidc_hmac_secret"
        "Runtime secret file for Authelia OIDC HMAC signing when `enableOidc` is enabled";
      oidcIssuerPrivateKeyFile =
        settingsLib.mkSecretFileOption "services/authelia/oidc_issuer_key"
        "Runtime PEM private key file for Authelia OIDC token signing when `enableOidc` is enabled";
      headscaleClientSecretHashFile =
        settingsLib.mkSecretFileOption "services/authelia/headscale_client_secret_hash"
        "Runtime file containing the hashed OIDC client secret for Headscale when `enableOidc` is enabled";
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    flakeNet = flake.config.site.net;
    headscaleRedirectUri = settingsLib.headscaleRedirectUriFor flakeNet.vpnUrl;
    secretPath = settingsLib.secretPathOr config.sops.secrets;
  in {
    assertions = [
      {
        assertion = !cfg.enableOidc || headscaleRedirectUri != null;
        message = "mod.\"${moduleName}\".enableOidc requires site.net.vpnUrl to be set for Headscale's callback URI.";
      }
    ];

    mod."common/site/net".oidc = {
      available = lib.mkDefault true;
      issuerUrl = lib.mkIf (cfg.enableOidc && cfg.domain != null) (
        lib.mkDefault "https://${flakeNet.lib.qualifyKeyFor cfg.domain cfg.subdomain}"
      );
      systemdUnits = lib.mkIf cfg.enableOidc ["authelia-main.service"];
    };

    sops.secrets =
      lib.optionalAttrs (cfg.enableOidc && cfg.oidcHmacSecretFile == null) {
        "services/authelia/oidc_hmac_secret" = {};
      }
      // lib.optionalAttrs (cfg.enableOidc && cfg.oidcIssuerPrivateKeyFile == null) {
        "services/authelia/oidc_issuer_key" = {};
      }
      // lib.optionalAttrs (cfg.enableOidc && cfg.headscaleClientSecretHashFile == null) {
        "services/authelia/headscale_client_secret_hash" = {};
      };

    services.authelia.instances.main = lib.mkIf cfg.enableOidc {
      secrets = {
        oidcHmacSecretFile = secretPath cfg.oidcHmacSecretFile "services/authelia/oidc_hmac_secret";
        oidcIssuerPrivateKeyFile = secretPath cfg.oidcIssuerPrivateKeyFile "services/authelia/oidc_issuer_key";
      };
      settings.identity_providers.oidc = settingsLib.mkOidcSettings headscaleRedirectUri;
    };

    systemd.services.authelia-main = lib.mkIf cfg.enableOidc {
      environment.X_AUTHELIA_CONFIG_FILTERS = "template";
      serviceConfig.LoadCredential = [
        "headscaleClientSecretHash:${toString (secretPath cfg.headscaleClientSecretHashFile "services/authelia/headscale_client_secret_hash")}"
      ];
    };
  };
}
