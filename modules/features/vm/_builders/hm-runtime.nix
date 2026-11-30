# Builds the closure registration and guest activation runtime directory for Home-Manager VMs.
{
  flakeSrc,
  hmCfg,
  hostName,
  lib,
  moduleName,
  nixconfSrc,
  pkgs,
}: let
  qemu = import ../_lib/qemu.nix {inherit lib;};
  cfg = hmCfg.mod.${moduleName};
  activationPkg = hmCfg.home.activationPackage;
  nixPkg = hmCfg.nix.package;
  useUserChroot = hmCfg.mod.meta.has "feat/system/nix-user-chroot";
  shellHandler = hmCfg.mod."common/handlers".get.shell;

  closure = pkgs.closureInfo {
    rootPaths =
      lib.unique [activationPkg nixPkg "${flakeSrc}" nixconfSrc]
      ++ lib.optional useUserChroot pkgs.nix-user-chroot;
  };

  activateGuestScript = pkgs.replaceVars ../scripts/activate-guest.sh {
    USE_USER_CHROOT = qemu.boolToStr useUserChroot;
    USER_NAME = hmCfg.home.username;
    HOME_DIR = hmCfg.home.homeDirectory;
    NIX_DIR =
      if useUserChroot
      then dirOf hmCfg.home.homeDirectory
      else "";
    CHROOT_BIN_STORE_REL =
      if useUserChroot
      then lib.removePrefix "/nix/store/" "${pkgs.nix-user-chroot}/bin/nix-user-chroot"
      else "";
    NIX_BIN_DIR = "${nixPkg}/bin";
    ACTIVATION_PKG = "${activationPkg}";
    FLAKE_SRC = "${flakeSrc}";
    DESIRED_SHELL =
      if !useUserChroot && shellHandler != null
      then builtins.head shellHandler.cmd
      else "";
    GUEST_PACKAGES = lib.concatStringsSep " " cfg.guestPackages;
  };
in
  pkgs.runCommand "hm-vm-runtime-${hostName}" {
    nativeBuildInputs = [pkgs.shellcheck];
  } ''
    mkdir -p "$out"
    ln -s "${closure}/registration" "$out/registration"
    install -Dm755 "${activateGuestScript}" "$out/activate-guest.sh"
    shellcheck -s bash "$out/activate-guest.sh"
  ''
