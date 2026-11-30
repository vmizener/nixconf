# Shared VM runner script, target selection, and flake app helpers for `feat/vm`.
{lib}: let
  inherit (import ./qemu.nix {inherit lib;}) boolToStr;
in rec {
  nixglBinFor = nixglPkgs: let
    pkg = nixglPkgs.nixGLIntel or null;
  in
    if pkg != null
    then "${pkg}/bin/nixGLIntel"
    else "";

  selectTargets = {
    configs,
    getSystem,
    moduleName,
    system,
  }:
    lib.filterAttrs (
      _: conf:
        getSystem conf == system && ((conf.config.mod.meta or {}).has or (_: false)) moduleName
    )
    configs;

  inferHostName = {
    confKey,
    hmConf,
    moduleName,
  }: let
    explicit = hmConf.config.mod.${moduleName}.hostName;
    parts = lib.splitString "@" confKey;
  in
    if explicit != null
    then explicit
    else if builtins.length parts > 1
    then lib.last parts
    else confKey;

  withVmOverrides = {
    flakeSrc,
    hmConf,
    nixconfSrc,
  }: let
    vmOverride = {options, ...}: {
      config =
        {
          mod.meta = {
            isVm = lib.mkVMOverride true;
            flakePath = lib.mkVMOverride "${flakeSrc}";
            nixconfPath = lib.mkVMOverride nixconfSrc;
          };
        }
        // lib.optionalAttrs (options ? sops) {
          sops.validateSopsFiles = lib.mkVMOverride false;
        };
    };
  in
    if hmConf ? extendModules
    then hmConf.extendModules {modules = [vmOverride];}
    else hmConf;

  resolveBaseImage = {
    activationPkg,
    image,
    moduleName,
    pkgs,
  }:
    if image == null
    then builtins.seq activationPkg (throw "${moduleName}: mod.\"${moduleName}\".image must be set")
    else if builtins.isPath image || builtins.isString image
    then image
    else pkgs.fetchurl {inherit (image) url hash;};

  mkBinScript = {
    name,
    pkgs,
    replacements,
    src,
  }: let
    script = pkgs.replaceVars src replacements;
  in
    pkgs.runCommand name {
      nativeBuildInputs = [pkgs.shellcheck];
      meta.mainProgram = name;
    } ''
      install -Dm755 "${script}" "$out/bin/${name}"
      shellcheck -s bash "$out/bin/${name}"
    '';

  mkRunPkg = {
    baseImage ? "",
    cfg,
    displayArgsFile ? "",
    diskSize ? "",
    hostName,
    mode,
    name,
    nixglBin,
    nixosVmBin ? "",
    pkgs,
    qemuArgsFile ? "",
    qemuBin ? "",
    qemuImgBin ? "",
  }:
    mkBinScript {
      inherit name pkgs;
      src = ../scripts/vm-run.sh;
      replacements = {
        MODE = mode;
        HOST_NAME = hostName;
        STORAGE_DIR = cfg.storageDir;
        GRAPHICS = boolToStr cfg.graphics;
        GL = boolToStr cfg.gl;
        NIXGL_BIN = nixglBin;
        NIXOS_VM_BIN = nixosVmBin;
        QEMU_BIN = qemuBin;
        QEMU_IMG_BIN = qemuImgBin;
        BASE_IMAGE = baseImage;
        DISK_SIZE = diskSize;
        QEMU_ARGS_FILE = qemuArgsFile;
        DISPLAY_ARGS_FILE = displayArgsFile;
      };
    };

  mkResetPkg = {
    hostName,
    name,
    pkgs,
    storageDir,
  }:
    mkBinScript {
      inherit name pkgs;
      src = ../scripts/vm-reset.sh;
      replacements = {
        HOST_NAME = hostName;
        STORAGE_DIR = storageDir;
      };
    };

  mkVmApp = name: pkg: {
    type = "app";
    program = lib.getExe pkg;
    meta.description =
      if lib.hasPrefix "vm:reset-" name
      then "Reset QEMU VM disk image for '${lib.removePrefix "vm:reset-" name}'"
      else "Run QEMU VM for '${lib.removePrefix "vm:run-" name}'";
  };
}
