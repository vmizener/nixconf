/*
  feat/system/disko

Enables declarative disk partitioning and filesystem provisioning via `disko`.

Exposes:

- flake.nixosModules."feat/system/disko"
*/
{
  inputs,
  lib,
  ...
}: let
  moduleName = "feat/system/disko";
in {
  flake.nixosModules.${moduleName} = {config, ...}: {
    imports = [
      inputs.disko.nixosModules.disko
    ];
    mod.meta.imported = [moduleName];
    # Defer to `feat/vm` virtual root/bootloader when running inside a QEMU VM.
    disko.enableConfig = lib.mkIf config.mod.meta.isVm (lib.mkDefault false);
  };
}
