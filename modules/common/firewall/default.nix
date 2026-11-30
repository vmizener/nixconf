/*
  common/firewall

Shared NixOS packet-filter broker (`common/firewall`), decoupling trust-zone
ingress rules, packet forwarding, and systemd `NFTSet` per-service egress
sandboxing from concrete firewall providers (e.g. `feat/system/firewall`).

Exposes:

- flake.nixosModules."common/options" (options.mod."common/firewall")
- flake.nixosModules."common/firewall"
*/
{...}: let
  moduleName = "common/firewall";
in {
  imports = [
    ./_parts/providers.nix
    ./_parts/zones.nix
    ./_parts/ingress.nix
    ./_parts/forward.nix
    ./_parts/egress.nix
  ];

  flake.nixosModules.${moduleName} = {
    mod.meta.imported = [moduleName];
  };
}
