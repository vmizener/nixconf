/*
feat/net/glance

Configures a self-hosted Glance dashboard behind the local Caddy reverse
proxy (`common/site/net`), auto-discovering published services with direct
upstream health probes, optional zone-apex redirection, and `common/firewall`
egress sandboxing.

Exposes:

- flake.nixosModules."common/options" (options.mod."feat/net/glance")
- flake.nixosModules."feat/net/glance"
*/
{...}: let
  moduleName = "feat/net/glance";
in {
  imports = [
    ./_parts/proxy.nix
    ./_parts/service.nix
  ];

  flake.nixosModules.${moduleName} = {...}: {
    mod.meta.imported = [moduleName];
  };
}
