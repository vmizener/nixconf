/*
  feat/net/headscale

Configures a self-hosted Headscale coordination server behind Caddy with
automatic Split-DNS integration across `site.net.domains` and Authelia OIDC
authentication.

Exposes:

- flake.nixosModules."common/options" (options.mod."feat/net/headscale")
- flake.nixosModules."feat/net/headscale":
- local package: "pkg:headscale-console"
*/
{...}: let
  moduleName = "feat/net/headscale";
in {
  imports = [
    ./_parts/console.nix
    ./_parts/headscale.nix
    ./_parts/headplane.nix
  ];

  flake.nixosModules.${moduleName} = {...}: {
    mod.meta.imported = [moduleName];
  };

  perSystem = {pkgs, ...}: {
    packages."pkg:headscale-console" = pkgs.callPackage ./_pkgs/headscale-console.nix {};
  };
}
