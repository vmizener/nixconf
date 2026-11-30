/*
  feat/vm

Provides QEMU virtual machine runner generation for NixOS and standalone
Home-Manager configurations.

Exposes:

- flake.nixosModules."feat/vm":
  - Enables NixOS virtualization features and VM variant overrides.

- flake.homeModules."feat/vm":
  - Enables standalone Home-Manager non-NixOS guest VM configuration.

- perSystem.apps:
  - Generates `vm:run-<hostname>` app (to run the <hostname> VM).
  - Generates `vm:reset-<hostname>` app (to reset the <hostname> VM).
*/
{...}: {
  imports = [
    ./_parts/common.nix
    ./_parts/hm.nix
    ./_parts/nixos.nix
  ];
}
