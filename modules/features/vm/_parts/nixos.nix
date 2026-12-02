# NixOS VM options, `vmVariant` configuration, and `vm:{run,reset}-<host>` apps for `feat/vm`.
{
  inputs,
  lib,
  self,
  ...
}: let
  moduleName = "feat/vm";
  qemu = import ../_lib/qemu.nix {inherit lib;};
  runners = import ../_lib/runners.nix {inherit lib;};
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName}.autologinUser = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "bao";
      description = "User to automatically log in on TTYs inside the VM";
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    options,
    ...
  }: let
    cfg = config.mod.${moduleName};
  in {
    config = lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.autologinUser == null || config.users.users ? ${cfg.autologinUser};
            message = "mod.\"${moduleName}\".autologinUser '${toString cfg.autologinUser}' is not declared in users.users.";
          }
        ];

        virtualisation.vmVariant =
          {
            mod.meta = {
              isVm = lib.mkVMOverride true;
              flakePath = lib.mkVMOverride "${self}";
              nixconfPath = lib.mkVMOverride "${inputs.nixconf}"; # mount nixconf store source for symlink support
            };
            hardware.graphics.enable = lib.mkIf cfg.graphics (lib.mkDefault true);
            services = {
              qemuGuest.enable = true;
              getty.autologinUser = lib.mkIf (cfg.autologinUser != null) cfg.autologinUser;
              openssh = {
                enable = lib.mkDefault true;
                # Safe because forwardPorts binds strictly to 127.0.0.1; lets VM-only
                # users (with `initialPassword = "vm"`) log in without keys.toml entries.
                settings.PasswordAuthentication = lib.mkVMOverride true;
              };
            };
            users.users =
              config.users.users
              |> lib.filterAttrs (_: u: u.isNormalUser)
              |> lib.mapAttrs (_: _: {
                hashedPasswordFile = lib.mkVMOverride null;
                initialPassword = lib.mkVMOverride "vm";
              });
            virtualisation = {
              inherit (cfg) memorySize diskSize cores graphics;
              forwardPorts = lib.mkIf (cfg.sshPort != null) [
                {
                  from = "host";
                  host.address = "127.0.0.1";
                  host.port = cfg.sshPort;
                  guest.port = 22;
                }
              ];
              # Allow vm-run.sh to swap display flags at runtime (e.g. --no-display / -nographic)
              # without rebuilding a separate NixOS system closure.
              qemu.options = lib.mkIf cfg.graphics [
                "\${NIXCONF_VM_DISPLAY_ARGS-${lib.concatStringsSep " " (qemu.mkDisplayArgs {inherit cfg;})}}"
              ];
            };
          }
          // lib.optionalAttrs (options ? sops) {
            sops = {
              validateSopsFiles = lib.mkVMOverride false;
              secrets =
                config.sops.secrets
                |> lib.mapAttrs (_: _: {
                  neededForUsers = lib.mkVMOverride false;
                });
            };
          };
      }
      (lib.mkIf config.mod.meta.isVm {
        boot.loader.grub.enable = lib.mkDefault false;
        fileSystems."/" = {
          device = lib.mkDefault "/dev/vda";
          fsType = lib.mkDefault "ext4";
        };
        # Mesa's virgl disk cache hashes uninitialized padding in `union virgl_caps`,
        # missing on every boot and leaving stale/corrupted cache state across restarts.
        environment.sessionVariables.MESA_SHADER_CACHE_DISABLE = lib.mkIf (cfg.graphics && cfg.gl) (lib.mkDefault "true");
        systemd.globalEnvironment.MESA_SHADER_CACHE_DISABLE = lib.mkIf (cfg.graphics && cfg.gl) (lib.mkDefault "true");
      })
    ];
  };

  perSystem = {
    pkgs,
    system,
    ...
  }: let
    nixglBin = runners.nixglBinFor (inputs.nixgl.packages.${system} or {});
    nixosVmHosts = runners.selectTargets {
      inherit moduleName system;
      configs = self.nixosConfigurations;
      getSystem = hostconf: hostconf.config.nixpkgs.hostPlatform.system;
    };
  in {
    apps =
      (
        lib.mapAttrs' (
          hostname: hostconf:
            lib.nameValuePair "vm:run-${hostname}" (runners.mkRunPkg {
              inherit nixglBin pkgs;
              cfg = hostconf.config.mod.${moduleName};
              hostName = hostconf.config.networking.hostName;
              mode = "nixos";
              name = "vm-run-${hostname}";
              nixosVmBin = "${hostconf.config.system.build.vm}/bin/run-${hostconf.config.networking.hostName}-vm";
            })
        )
        nixosVmHosts
      )
      // (
        lib.mapAttrs' (
          hostname: hostconf:
            lib.nameValuePair "vm:reset-${hostname}" (runners.mkResetPkg {
              inherit pkgs;
              name = "vm-reset-${hostname}";
              inherit (hostconf.config.networking) hostName;
              inherit (hostconf.config.mod.${moduleName}) storageDir;
            })
        )
        nixosVmHosts
      )
      |> lib.mapAttrs runners.mkVmApp;
  };
}
