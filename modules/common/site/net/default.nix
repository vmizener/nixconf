/*
  common/site/net

Cross-host network topology, domain policy & tag registry, static IPv4
assignment, merged DNS record synthesis (`options.site.net`), and host-local
proxy/SSO/VPN/DNS/port brokering (`options.mod."common/site/net"`).

Port management model:
- Host-scoped, not flake-wide: ports are tracked per NixOS host under
  `mod."common/site/net".ports.<daemon>.{tcp,udp}` so independent hosts can
  freely reuse ports while catching `(proto, port)` collisions on each host.
  Cross-host port knowledge is limited to reverse-proxied upstreams under
  `site.net.hosts.<host>.services.<name>.port`.
- Explicit sockets only: feature modules register configurable or fixed single-socket
  daemon ports (especially loopback daemons invisible to `networking.firewall`).
  Opaque upstream multi-port firewall presets (e.g. `services.sunshine`,
  `programs.steam.remotePlay`) and shared multicast sockets (e.g. mDNS 5353/udp)
  are intentionally left to nixpkgs rather than mirrored here.

Exposes:

- options.site.net
- flake.nixosModules."common/options" (options.mod."common/site/net")
- flake.nixosModules."common/site/net"
*/
{...}: let
  moduleName = "common/site/net";
in {
  imports = [
    ./_parts/site.nix
    ./_parts/host.nix
  ];

  flake.nixosModules.${moduleName} = {...}: {
    mod.meta.imported = [moduleName];
  };
}
