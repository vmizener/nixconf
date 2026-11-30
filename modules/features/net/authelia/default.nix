/*
  feat/net/authelia

Configures Authelia SSO (`forward_auth`) for Caddy virtual hosts and an OpenID
Connect (OIDC) identity provider restricting Headscale VPN enrollment to
members of the `devs` group.

Exposes:

- flake.nixosModules."common/options" (options.mod."feat/net/authelia")
- flake.nixosModules."feat/net/authelia":
*/
{...}: let
  moduleName = "feat/net/authelia";
in {
  imports = [
    ./_parts/core.nix
    ./_parts/oidc.nix
  ];

  flake.nixosModules.${moduleName} = {...}: {
    mod.meta.imported = [moduleName];
  };
}
