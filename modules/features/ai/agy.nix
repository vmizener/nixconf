/*
  feat/ai/agy

Enables Antigravity CLI (`agy`), Google's terminal agent client.

Exposes:

- flake.homeModules."common/options" (options.mod."feat/ai/agy")
- flake.homeModules."feat/ai/agy":
*/
{inputs, ...}: let
  moduleName = "feat/ai/agy";
in {
  flake.homeModules."common/options" = {
    lib,
    pkgs,
    ...
  }: let
    jsonType = (pkgs.formats.json {}).type;
  in {
    options.mod.${moduleName} = {
      package = lib.mkOption {
        type = lib.types.package;
        default = inputs.antigravity-nix.packages.${pkgs.stdenv.hostPlatform.system}.google-antigravity-cli;
        defaultText = lib.literalExpression ''
          inputs.antigravity-nix.packages.''${pkgs.stdenv.hostPlatform.system}.google-antigravity-cli
        '';
        description = "Antigravity CLI package to install.";
      };
      defaultModel = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Default model ID passed via `GEMINI_MODEL` (`null` leaves it unset).";
      };
      settings = lib.mkOption {
        type = jsonType;
        default = {};
        description = ''
          Settings written to `~/.gemini/antigravity-cli/settings.json`.
          Left empty by default so `agy` can persist `/config` and `/model` changes on disk.
        '';
      };
      permissions = lib.mkOption {
        type = lib.types.nullOr (
          lib.types.submodule {
            options = {
              allow = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [];
                description = "Permissions to allow without prompting.";
              };
              deny = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [];
                description = "Permissions to deny without prompting.";
              };
              ask = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [];
                description = "Permissions to ask before using.";
              };
            };
          }
        );
        default = null;
        description = "Fine-grained tool permissions merged into `settings.json` (`null` leaves `settings.json` unmanaged).";
      };
      mcpServers = lib.mkOption {
        type = jsonType;
        default = {};
        description = "MCP server configuration written to `~/.gemini/config/mcp_config.json`.";
      };
      context = lib.mkOption {
        type = lib.types.attrsOf (lib.types.either lib.types.lines lib.types.path);
        default = {};
        description = "Global context files (`<name>.md`) written to `~/.gemini/`.";
      };
      skills = lib.mkOption {
        type = lib.types.either (lib.types.attrsOf (lib.types.either lib.types.lines lib.types.path)) lib.types.path;
        default = {};
        description = "Custom skills written or linked under `~/.gemini/antigravity-cli/skills/`.";
      };
    };
  };

  flake.homeModules.${moduleName} = {
    config,
    lib,
    ...
  }: let
    cfg = config.mod.${moduleName};
  in {
    mod.meta.imported = [moduleName];
    programs.antigravity-cli = {
      enable = true;
      inherit
        (cfg)
        package
        defaultModel
        settings
        mcpServers
        context
        skills
        ;
      permissions = lib.mkIf (cfg.permissions != null) {
        inherit (cfg.permissions) allow deny ask;
      };
    };
  };
}
