/*
  feat/system/nix-user-chroot

Configures a rootless user-space Nix + Home-Manager environment using
nix-user-chroot for read-only or non-NixOS hosts (inspired by
https://github.com/quag/user-nix-steam-deck).

Layout on the host filesystem (default `nixDir = "/home/${username}/nix"`):
  - `${nixDir}/nix-user-chroot`: static nix-user-chroot binary
  - `${nixDir}/root-nix`: backing directory bind-mounted to `/nix` inside the chroot
  - `${nixDir}/home`: isolated `$HOME` inside the chroot
  - `${nixDir}/home/${username}`: symlink to `/home/${username}` on the host
  - `${nixDir}/enter`: helper script to enter the chroot environment

Exposes:

- flake.homeModules."feat/system/nix-user-chroot":
*/
{...}: let
  moduleName = "feat/system/nix-user-chroot";
in {
  flake.homeModules."common/options" = {
    config,
    lib,
    ...
  }: let
    cfg = config.mod.${moduleName};
  in {
    options.mod.${moduleName} = {
      hostHomeDirectory = lib.mkOption {
        type = lib.types.str;
        default = "/home/${config.home.username}";
        description = "Path to the user's host HOME directory outside nix-user-chroot.";
      };
      nixDir = lib.mkOption {
        type = lib.types.str;
        default = "${cfg.hostHomeDirectory}/nix";
        description = "Base directory for the nix-user-chroot installation on the host.";
      };
      shell = lib.mkOption {
        type = lib.types.str;
        default = let
          shellHandler = config.mod."common/handlers".get.shell;
        in
          if shellHandler != null
          then "${lib.concatStringsSep " " shellHandler.cmd} -l"
          else "/bin/bash -l";
        description = "Shell command executed by the enter script inside nix-user-chroot.";
      };
    };
  };

  flake.homeModules.${moduleName} = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    nixProfile = ''
      . "${config.home.profileDirectory}/etc/profile.d/nix.sh"
    '';
  in {
    mod.meta = {
      imported = [moduleName];
      contracts = {
        platforms = ["linux"];
        hosts = ["home"];
      };
    };

    home = {
      homeDirectory = lib.mkDefault "${cfg.nixDir}/home";
      packages =
        [
          pkgs.nettools
          # In nix-user-chroot's user namespace, host root (UID 0) is unmapped (nobody),
          # causing OpenSSH to reject /etc/ssh/ssh_config.d/* includes. Wrap client
          # entrypoints with `-F` so they skip /etc/ssh/ssh_config.
          (lib.hiPrio (pkgs.symlinkJoin {
            name = "openssh-nix-user-chroot";
            paths = [pkgs.openssh];
            postBuild =
              ["ssh" "scp" "sftp"]
              |> lib.concatMapStringsSep "\n" (bin: ''
                rm "$out/bin/${bin}"
                install -Dm755 "${pkgs.replaceVars ./ssh-wrapper.sh {
                  TARGET_BIN = lib.getExe' pkgs.openssh bin;
                }}" "$out/bin/${bin}"
                patchShebangs "$out/bin/${bin}"
              '');
          }))
        ]
        # Home-Manager's `nix.package` doesn't install `nix` into `home.packages`,
        # and `chroot-init.sh` removes the bootstrap `nix-env` install after activation.
        ++ lib.optional (config.nix.package != null) config.nix.package;
      activation.setupNixUserChroot = let
        enterScript = pkgs.replaceVars ./enter.sh {
          HOME_DIR = config.home.homeDirectory;
          NIX_DIR = cfg.nixDir;
          DEFAULT_SHELL = cfg.shell;
        };
      in
        lib.hm.dag.entryAfter ["writeBoundary"] ''
          # Maintain symlink from chroot $HOME/$USER -> host $HOME
          run ln -sfn "${cfg.hostHomeDirectory}" "${config.home.homeDirectory}/${config.home.username}"

          # Keep enter script updated outside the store
          if [ -d "${cfg.nixDir}" ]; then
            run install -m 0755 "${enterScript}" "${cfg.nixDir}/enter.tmp"
            run mv -f "${cfg.nixDir}/enter.tmp" "${cfg.nixDir}/enter"
          fi
        '';
    };

    # Inside nix-user-chroot, /nix is only mounted in the user namespace and is
    # invisible to the host's systemd --user daemon.
    nix = {
      gc.automatic = lib.mkForce false;
      # Single-user store owned by the user; deduplicate on write since daemon/timers aren't used.
      settings.auto-optimise-store = lib.mkDefault true;
    };
    systemd.user.startServices = lib.mkForce "suggest";
    targets.genericLinux.enable = false;
    xdg.portal.enable = lib.mkForce false;

    programs = {
      bash.profileExtra = lib.mkIf config.programs.bash.enable nixProfile;
      zsh.profileExtra = lib.mkIf config.programs.zsh.enable nixProfile;
    };
  };
}
