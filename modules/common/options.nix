/*
  common/options

Core module framework options (`options.mod.meta.*`) tracking imported modules,
target platform/host metadata, deployment/nixconf checkout paths, out-of-store
symlinks, VM targets, and Home-Manager module contracts.

Exposes:

- flake.homeModules."common/options" (options.mod.meta)
- flake.nixosModules."common/options" (options.mod.meta)
*/
{
  lib,
  self,
  ...
}: let
  moduleName = "common/options";
  contracts = import ./_lib/contracts.nix {inherit lib;};
  platformType = lib.types.enum ["nixos" "linux"];

  # Shared framework options for both Home-Manager and NixOS modules
  commonOptions = {config, ...}: {
    options.mod.meta = {
      imported = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        apply = lib.unique;
        description = "List of imported modules";
      };

      has = lib.mkOption {
        default = name:
          if !(self.nixosModules ? ${name} || self.homeModules ? ${name})
          then throw "mod.meta.has: unknown module '${name}'"
          else builtins.elem name config.mod.meta.imported;
        description = "Check whether a module has been imported";
        readOnly = true;
      };
    };

    config.mod.meta.imported = [moduleName];
  };
in {
  flake.homeModules.${moduleName} = {
    config,
    osConfig ? null,
    ...
  }: {
    imports = [commonOptions];
    options.mod.meta = {
      platform = lib.mkOption {
        type = platformType;
        default =
          if osConfig != null
          then osConfig.mod.meta.platform or "nixos"
          else "linux";
        defaultText = lib.literalExpression ''
          if osConfig != null
          then osConfig.mod.meta.platform
          else "linux"
        '';
        readOnly = true;
        description = "Target platform (`\"nixos\"` or generic `\"linux\"`), inherited from `osConfig` on OS-managed hosts.";
      };

      host = lib.mkOption {
        type = lib.types.enum contracts.allHosts;
        default =
          if osConfig == null
          then "home"
          else osConfig.mod.meta.platform or "nixos";
        defaultText = lib.literalExpression ''
          if osConfig == null
          then "home"
          else osConfig.mod.meta.platform
        '';
        readOnly = true;
        description = "Home-Manager host integration mode (`\"nixos\"` or standalone `\"home\"`).";
      };

      contracts = {
        platforms = lib.mkOption {
          type = lib.types.listOf (lib.types.enum contracts.allPlatforms);
          default = contracts.allPlatforms;
          apply = lib.unique;
          description = "Allowed OS platforms (`\"linux\"`) for a Home-Manager module.";
        };

        hosts = lib.mkOption {
          type = lib.types.listOf (lib.types.enum contracts.allHosts);
          default = contracts.allHosts;
          apply = lib.unique;
          description = "Allowed Home-Manager host integration modes (`\"nixos\"` or standalone `\"home\"`).";
        };

        pairedOn = lib.mkOption {
          type = lib.types.listOf (lib.types.enum contracts.osHosts);
          default = [];
          apply = lib.unique;
          description = "OS host types (`\"nixos\"`) on which the matching `flake.nixosModules.<name>` peer must also be imported.";
        };

        conflictsOn = lib.mkOption {
          type = lib.types.listOf (lib.types.enum contracts.osHosts);
          default = [];
          apply = lib.unique;
          description = "OS host types (`\"nixos\"`) on which the matching `flake.nixosModules.<name>` peer must not be imported.";
        };
      };

      isVm = lib.mkOption {
        type = lib.types.bool;
        default = osConfig != null && (osConfig.mod.meta.isVm or false);
        defaultText = lib.literalExpression "osConfig != null && (osConfig.mod.meta.isVm or false)";
        description = "Whether this configuration targets a virtual machine (inherits `osConfig.mod.meta.isVm` on NixOS hosts).";
      };

      flakePath = lib.mkOption {
        type = lib.types.str;
        default =
          if osConfig != null
          then osConfig.mod.meta.flakePath or "/etc/nixos"
          else "${config.xdg.configHome}/home-manager";
        description = "Absolute path to the deployment flake (outside Nix store).  Used for NH_FLAKE.";
      };

      nixconfPath = lib.mkOption {
        type = lib.types.str;
        default =
          if osConfig != null && (osConfig.mod.meta.nixconfPath or null) != null
          then osConfig.mod.meta.nixconfPath
          else "${config.xdg.dataHome}/nixconf";
        defaultText = lib.literalExpression ''
          if osConfig != null && osConfig.mod.meta.nixconfPath != null
          then osConfig.mod.meta.nixconfPath
          else "''${config.xdg.dataHome}/nixconf"
        '';
        description = "Absolute path to the local nixconf repository checkout (outside Nix store).  Used for out-of-store symlinks via `mod.meta.link` and NIXCONF_FLAKE.";
      };

      link = lib.mkOption {
        default = filepath: let
          relpath = lib.removePrefix "./" (lib.path.removePrefix ./../.. filepath);
        in
          config.lib.file.mkOutOfStoreSymlink "${config.mod.meta.nixconfPath}/${relpath}";
        description = "Make a mutable symlink path to the given config source";
        readOnly = true;
      };
    };
  };

  flake.nixosModules.${moduleName} = {...}: {
    imports = [commonOptions];
    options.mod.meta = {
      platform = lib.mkOption {
        type = platformType;
        default = "nixos";
        readOnly = true;
        description = "Target platform (`\"nixos\"` or generic `\"linux\"`).";
      };

      isVm = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether this configuration targets a virtual machine.";
      };

      flakePath = lib.mkOption {
        type = lib.types.str;
        default = "/etc/nixos";
        description = "Absolute path to the deployment flake (outside Nix store).  Used for NH_FLAKE.";
      };

      nixconfPath = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional host-wide path to the local nixconf checkout (inherited by Home-Manager users and exported as NIXCONF_FLAKE when set).";
      };
    };
  };
}
