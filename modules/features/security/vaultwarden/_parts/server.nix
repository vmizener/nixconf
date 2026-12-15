# NixOS Vaultwarden server options, reverse-proxy registration, SOPS admin token, and egress sandbox for `feat/security/vaultwarden`.
{lib, ...} @ flake: let
  moduleName = "feat/security/vaultwarden";
  flakeNet = flake.config.site.net;
  optionsLib = import ../_lib/options.nix {inherit lib;};
in {
  flake.nixosModules."common/options" = {config, ...}: let
    selfCfg = config.mod.${moduleName};
    domainCfg =
      if selfCfg.domain != null
      then flakeNet.domains.${selfCfg.domain} or null
      else null;
  in {
    options.mod.${moduleName} =
      optionsLib.mkDomainOptions {inherit flakeNet moduleName selfCfg;}
      // {
        port = lib.mkOption {
          type = lib.types.port;
          default = 8222;
          description = "Local loopback TCP port Vaultwarden listens on.";
        };
        access = lib.mkOption {
          type = lib.types.enum ["lan" "public"];
          default =
            if domainCfg != null
            then domainCfg.access
            else "lan";
          defaultText = lib.literalExpression ''domain.access or "lan"'';
          description = "Client reachability policy when auto-registering Vaultwarden on `site.net.proxyHost`.";
        };
        backupDir = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = "/var/backup/vaultwarden";
          description = "Directory for NixOS's daily online SQLite backup timer (`null` disables local snapshots).";
        };
        signupsAllowed = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether open user registration is permitted without an invitation.";
        };
        enableAdmin = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether to enable the `/admin` portal backed by `adminTokenSecret` or `environmentFiles`.";
        };
        adminTokenSecret = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = "services/vaultwarden/admin_token";
          description = "Key in `sops.secrets` providing the Argon2 PHC `ADMIN_TOKEN` hash when `enableAdmin` is true (`null` disables the default `sops` template).";
        };
        environmentFiles = lib.mkOption {
          type = lib.types.listOf lib.types.path;
          default = [];
          description = "Additional runtime `systemd.exec(5)` environment files passed to `vaultwarden.service`.";
        };
        extraConfig = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.nullOr (
              lib.types.oneOf [
                lib.types.bool
                lib.types.int
                lib.types.str
              ]
            )
          );
          default = {};
          description = "Additional environment settings merged into `services.vaultwarden.config`.";
        };
        egressSandbox = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Restrict outbound connections from `vaultwarden.service` via kernel `nftables` UID filtering.";
          };
          internet = lib.mkOption {
            type = lib.types.enum ["none" "restricted" "full"];
            default = "none";
            description = ''
              Outbound public internet policy for `vaultwarden.service`:
              - `"none"`: Strict air-gap (blocks external favicon fetches, HIBP checks, and mobile push relays).
              - `"restricted"`: Allow outbound HTTPS (`:443` TCP + loopback DNS) for Bitwarden push relays and HIBP breach checks.
              - `"full"`: Allow unrestricted public internet egress.
            '';
          };
        };
      };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    serverFqdn =
      if cfg.domain != null
      then flakeNet.lib.qualifyKeyFor cfg.domain cfg.subdomain
      else null;
    useDefaultAdminTemplate = cfg.enableAdmin && cfg.adminTokenSecret != null;
  in {
    assertions =
      flakeNet.lib.domainAssertions {
        inherit (cfg) domain domainTag;
        optionPrefix = "mod.\"${moduleName}\"";
      }
      ++ [
        {
          assertion = !cfg.enableAdmin || cfg.adminTokenSecret != null || cfg.environmentFiles != [];
          message = "mod.\"${moduleName}\": enableAdmin = true requires either `adminTokenSecret` to be non-null or `environmentFiles` to provide ADMIN_TOKEN.";
        }
      ];

    mod = {
      meta.imported = [moduleName];
      "common/site/net" = {
        ports.vaultwarden.tcp = [cfg.port];
        services =
          lib.optionalAttrs (flakeNet.lib.canAutoRegisterService {
            currentHost = config.networking.hostName;
            inherit (cfg) domain;
            fqdn = serverFqdn;
            hasLocalProxy = config.mod."common/site/net".proxy.available;
          }) {
            vaultwarden = {
              inherit (cfg) access domain port subdomain;
              auth = "none";
              portal = {
                title = "Vaultwarden";
                description = "Password vault";
                category = "Security";
                icon = "sh:vaultwarden";
                healthPath = "/alive";
              };
            };
          };
      };
      "common/firewall".egress.vaultwarden = {
        enable = cfg.egressSandbox.enable;
        required = true;
        allowDns = cfg.egressSandbox.internet != "none";
        allowPrivate = false;
        inherit (cfg.egressSandbox) internet;
        publicPorts = lib.optionalAttrs (cfg.egressSandbox.internet == "restricted") {
          tcp = [443];
        };
      };
    };

    sops = lib.mkIf useDefaultAdminTemplate {
      secrets.${cfg.adminTokenSecret} = {};
      templates."vaultwarden-admin.env" = {
        owner = config.users.users.vaultwarden.name;
        content = "ADMIN_TOKEN=${config.sops.placeholder.${cfg.adminTokenSecret}}\n";
      };
    };

    services.vaultwarden = {
      enable = true;
      inherit (cfg) backupDir;
      domain = serverFqdn;
      environmentFile =
        lib.optional useDefaultAdminTemplate config.sops.templates."vaultwarden-admin.env".path
        ++ cfg.environmentFiles;
      config =
        {
          ROCKET_ADDRESS = lib.mkDefault "127.0.0.1";
          ROCKET_PORT = cfg.port;
          SIGNUPS_ALLOWED = cfg.signupsAllowed;
          INVITATIONS_ALLOWED = lib.mkDefault true;
          SHOW_PASSWORD_HINT = lib.mkDefault false;
          DISABLE_ICON_DOWNLOAD = lib.mkDefault (
            cfg.egressSandbox.enable && cfg.egressSandbox.internet == "none"
          );
        }
        // cfg.extraConfig;
    };
  };
}
