/*
  common/handlers

Priority-ranked registry for default XDG MIME applications and desktop UI/IPC
action handlers across NixOS and Home-Manager.

Exposes:

- flake.nixosModules."common/handlers"
- flake.nixosModules."common/options" (options.mod."common/handlers")
- flake.homeModules."common/handlers"
- flake.homeModules."common/options" (options.mod."common/handlers")
*/
{...}: {
  imports = [
    ./_parts/options.nix
    ./_parts/nixos.nix
    ./_parts/hm.nix
  ];
}
