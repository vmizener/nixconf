# Wildcard ACME DNS-01 certificate options, secrets, and assertions for `feat/net/caddy`.
{lib, ...} @ flake: let
  moduleName = "feat/net/caddy";
  acmeLib = import ../_lib/acme.nix {inherit lib;};

  acmeProviderOpts = {
    dnsAccount = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "default";
      description = "Account key in `site.net.dns` and `net/dns/<account>/` in `sops.secrets`";
    };
    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Runtime environment file containing DNS provider API credentials";
    };
    credentialFiles = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = {};
      description = "Runtime secret files injected into `security.acme` via systemd `LoadCredential` (keys must end in `_FILE` or `_PATH`)";
    };
  };
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName}.acme =
      acmeProviderOpts
      // {
        dnsAccount = lib.mkOption {
          type = lib.types.str;
          default = "default";
          example = "personal";
          description = "Default account key in `site.net.dns` and `net/dns/<account>/` in `sops.secrets`";
        };
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Issue wildcard ACME DNS-01 certificates via `security.acme` for every domain in `site.net.domains` with `tls = \"acme\"`";
        };
        email = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Optional contact email address for Let's Encrypt ACME account registration";
        };
        domains = lib.mkOption {
          default = {};
          type = lib.types.attrsOf (lib.types.submodule {options = acmeProviderOpts;});
          description = "Optional per-domain DNS-01 provider/credential overrides (keyed by domain name in `site.net.domains`)";
        };
      };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    flakeNet = flake.config.site.net;
    managedDomains = acmeLib.managedDomains flakeNet;
    resolvedDomains = lib.genAttrs managedDomains (
      domain:
        acmeLib.resolveDomain {
          inherit domain flakeNet;
          acmeCfg = cfg.acme;
          sopsSecrets = config.sops.secrets;
        }
    );
  in {
    assertions = let
      unknownOverrideDomains =
        builtins.attrNames cfg.acme.domains
        |> builtins.filter (d: !(builtins.elem d managedDomains));
    in
      [
        {
          assertion = !cfg.acme.enable || managedDomains != [];
          message = "mod.\"${moduleName}\".acme.enable = true requires at least one domain in site.net.domains with tls = \"acme\".";
        }
        {
          assertion = unknownOverrideDomains == [];
          message = "mod.\"${moduleName}\".acme.domains references domain(s) without tls = \"acme\" in site.net.domains: ${lib.concatStringsSep ", " unknownOverrideDomains}";
        }
      ]
      ++ lib.optionals cfg.acme.enable (
        lib.concatLists (
          lib.mapAttrsToList (d: resolved: [
            {
              assertion = resolved.dnsProvider != null;
              message = "mod.\"${moduleName}\".acme: domain '${d}' references undeclared DNS account '${resolved.dnsAccount}' (declare [net.dns.${resolved.dnsAccount}] in config.toml / site.net.dns).";
            }
            {
              assertion =
                resolved.dnsProvider
                == null
                || resolved.environmentFile != null
                || resolved.credentialFiles != {};
              message = "mod.\"${moduleName}\".acme: domain '${d}' (provider '${toString resolved.dnsProvider}') has no built-in sops mapping and requires either environmentFile or credentialFiles.";
            }
          ])
          resolvedDomains
        )
      );

    sops.secrets = lib.mkIf cfg.acme.enable (
      builtins.attrValues resolvedDomains
      |> lib.concatMap (r: r.sopsSecretKeys)
      |> lib.unique
      |> (keys: lib.genAttrs keys (_: {}))
    );

    security.acme = lib.mkIf (cfg.acme.enable && managedDomains != []) {
      acceptTerms = true;
      defaults = lib.optionalAttrs (cfg.acme.email != null) {
        inherit (cfg.acme) email;
      };
      certs =
        lib.mapAttrs (d: resolved: {
          domain = d;
          extraDomainNames = ["*.${d}"];
          inherit (resolved) credentialFiles dnsProvider environmentFile;
          group = config.services.caddy.group;
        })
        resolvedDomains;
    };
  };
}
