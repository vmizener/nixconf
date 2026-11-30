/*
  feat/net/caddy

Enables Caddy web server and multi-domain reverse proxy driven by
`site.net.domains`, with per-domain internal/ACME TLS, client CIDR
isolation, `forward_auth` SSO hooks, and `common/firewall` egress sandboxing.

Exposes:

- flake.nixosModules."feat/net/caddy":
*/
{...}: let
  moduleName = "feat/net/caddy";
in {
  imports = [
    ./_parts/acme.nix
    ./_parts/firewall.nix
    ./_parts/vhosts.nix
  ];

  flake.nixosModules.${moduleName} = {...}: {
    mod.meta.imported = [moduleName];
  };
}
