# Shared NixOS and Home-Manager VM options and registration for `feat/vm`.
{lib, ...}: let
  moduleName = "feat/vm";

  sharedOptionsModule = {...}: {
    options.mod.${moduleName} = {
      storageDir = lib.mkOption {
        type = lib.types.str;
        default = "$HOME/.local/share/nix-vm";
        description = "Directory to store VM disk images";
      };
      memorySize = lib.mkOption {
        type = lib.types.ints.positive;
        default = 4096;
        description = "Memory size in MiB allocated to the VM";
      };
      diskSize = lib.mkOption {
        type = lib.types.ints.positive;
        default = 20480;
        description = "Virtual disk size in MiB allocated to the VM";
      };
      cores = lib.mkOption {
        type = lib.types.ints.positive;
        default = 3;
        description = "Number of CPU cores allocated to the VM";
      };
      graphics = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable graphical SDL display for the VM";
      };
      gl = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable OpenGL/VirGL acceleration for the graphical display";
      };
      resolution = lib.mkOption {
        type = lib.types.nullOr (lib.types.submodule {
          options = {
            width = lib.mkOption {
              type = lib.types.ints.positive;
              description = "Horizontal resolution in pixels";
            };
            height = lib.mkOption {
              type = lib.types.ints.positive;
              description = "Vertical resolution in pixels";
            };
          };
        });
        default = {
          width = 640;
          height = 480;
        };
        example = {
          width = 1280;
          height = 720;
        };
        description = "Initial display resolution for graphical VMs";
      };
      sshPort = lib.mkOption {
        type = lib.types.nullOr lib.types.port;
        default = 2222;
        description = "Host loopback TCP port forwarded to guest SSH port 22 (null disables forwarding)";
      };
    };
  };

  sharedConfigModule = {
    config,
    options,
    ...
  }: {
    config = lib.mkMerge [
      {mod.meta.imported = [moduleName];}
      (lib.mkIf config.mod.meta.isVm (
        lib.optionalAttrs (options ? sops) {
          sops.validateSopsFiles = lib.mkDefault false;
        }
      ))
    ];
  };
in {
  flake.nixosModules."common/options" = sharedOptionsModule;
  flake.homeModules."common/options" = sharedOptionsModule;

  flake.nixosModules.${moduleName} = sharedConfigModule;
  flake.homeModules.${moduleName} = sharedConfigModule;
}
