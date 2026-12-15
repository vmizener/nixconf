/*
feat/net/portal/glance

Configures a self-hosted Glance dashboard behind the local Caddy reverse
proxy (`common/site/net`), registers Glance with `common/site/portal` (including
its host telemetry agent), and auto-discovers local and cross-host published
services, remote host metrics, live Tailnet peer status, and Blocky DNS
blocking stats with `common/firewall` egress sandboxing.

Exposes:

- flake.nixosModules."common/options" (options.mod."feat/net/portal/glance")
- flake.nixosModules."feat/net/portal/glance"
- local package: "pkg:glance-agent"
*/
{...}: let
  moduleName = "feat/net/portal/glance";
in {
  imports = [
    ./_parts/agent.nix
    ./_parts/proxy.nix
    ./_parts/service.nix
    ./_parts/tailnet.nix
  ];

  flake.nixosModules.${moduleName} = {...}: {
    mod.meta.imported = [moduleName];
  };

  perSystem = {pkgs, ...}: {
    packages."pkg:glance-agent" = pkgs.callPackage ./_pkgs/glance-agent.nix {};
  };
}
