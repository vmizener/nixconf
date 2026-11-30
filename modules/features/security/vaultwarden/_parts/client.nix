# Home-Manager Bitwarden desktop and `rbw` CLI client options and configuration for `feat/security/vaultwarden`.
{lib, ...} @ flake: let
  moduleName = "feat/security/vaultwarden";
  flakeNet = flake.config.site.net;
  optionsLib = import ../_lib/options.nix {inherit lib;};
in {
  flake.homeModules."common/options" = {
    config,
    pkgs,
    ...
  }: let
    selfCfg = config.mod.${moduleName};
    resolvedFqdn =
      if selfCfg.domain != null
      then flakeNet.lib.qualifyKeyFor selfCfg.domain selfCfg.subdomain
      else null;
  in {
    options.mod.${moduleName} =
      optionsLib.mkDomainOptions {inherit flakeNet moduleName selfCfg;}
      // {
        baseUrl = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default =
            if resolvedFqdn != null
            then "https://${resolvedFqdn}"
            else null;
          defaultText = lib.literalExpression ''
            if config.mod."${moduleName}".domain != null
            then "https://<subdomain>.<domain>"
            else null
          '';
          description = "Vaultwarden server URL configured in `rbw` (`null` uses upstream Bitwarden cloud default).";
        };
        email = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default =
            if flakeNet.adminEmails != []
            then builtins.head flakeNet.adminEmails
            else null;
          defaultText = lib.literalExpression "builtins.head site.net.adminEmails or null";
          description = "Account email address written to `rbw` settings when non-null.";
        };
        enableDesktop = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Whether to install the Bitwarden desktop GUI client (`pkgs.bitwarden-desktop`).";
        };
        enableCli = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Whether to enable the `rbw` Bitwarden CLI and agent.";
        };
        lockTimeout = lib.mkOption {
          type = lib.types.ints.unsigned;
          default = 3600;
          description = "Seconds `rbw-agent` caches unlocked vault keys in memory.";
        };
        pinentry = lib.mkOption {
          type = lib.types.nullOr lib.types.package;
          default = pkgs.pinentry-curses;
          defaultText = lib.literalExpression "pkgs.pinentry-curses";
          description = "Pinentry package used by `rbw` when unlocking the vault.";
        };
      };
  };

  flake.homeModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
  in {
    mod.meta.imported = [moduleName];

    home.packages = lib.optional cfg.enableDesktop pkgs.bitwarden-desktop;

    programs.rbw = lib.mkIf cfg.enableCli {
      enable = true;
      settings = lib.mkIf (cfg.email != null) {
        inherit (cfg) email pinentry;
        base_url = cfg.baseUrl;
        lock_timeout = cfg.lockTimeout;
      };
    };
  };
}
