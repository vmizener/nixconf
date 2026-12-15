/*
  common/site/portal

Site-wide web portal/dashboard handler registry (`options.site.portal`) and
host-local provider/telemetry-agent broker (`options.mod."common/site/portal"`),
decoupling dashboard providers (e.g. `feat/net/portal/glance`) from monitored hosts.

Exposes:

- options.site.portal
- flake.nixosModules."common/options" (options.mod."common/site/portal")
- flake.nixosModules."common/site/portal"
*/
{...}: let
  moduleName = "common/site/portal";
in {
  imports = [
    ./_parts/site.nix
    ./_parts/host.nix
  ];

  flake.nixosModules.${moduleName} = {...}: {
    mod.meta.imported = [moduleName];
  };
}
