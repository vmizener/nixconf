/*
  feat/desktop/manager/xfce

Enables the XFCE desktop environment and window manager.

Exposes:

- flake.homeModules."feat/desktop/manager/xfce":
  - Configures XFCE desktop settings and preferred applications.

- flake.nixosModules."feat/desktop/manager/xfce":
  - Enables XFCE desktop manager and registers built-in apps in `common/handlers`
  - Configures X11 server.
*/
{...}: {
  imports = [
    ./_parts/home.nix
    ./_parts/nixos.nix
  ];
}
