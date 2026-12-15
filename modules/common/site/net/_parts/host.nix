# Host-local service, port, firewall, and networking broker for `common/site/net`.
{lib, ...} @ flake: let
  moduleName = "common/site/net";
  siteNet = flake.config.site.net;
  dns = (import ../_lib/dns.nix {inherit lib;}).forSite siteNet;
  serviceSubmodule = (import ../_lib/options.nix {inherit lib;}).mkServiceSubmodule siteNet;
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName} = {
      trustedCidrs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        apply = lib.unique;
        description = "Trusted client CIDRs (loopback, RFC1918/ULA LAN, and local VPN prefixes) allowed to access `access = \"lan\"` services and HTTP port 80 (use `lib.mkForce` to replace defaults).";
      };

      dnsRecords = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
        description = "Host-local DNS hostname-to-IPv4 mappings (e.g. explicit reverse-proxy virtual hosts) merged by local DNS resolvers.";
      };

      services = lib.mkOption {
        default = {};
        type = lib.types.attrsOf serviceSubmodule;
        description = "Host-local network services registered by feature modules for local reverse proxying and DNS synthesis.";
      };

      proxy = {
        available = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether a local reverse proxy (e.g. `feat/net/caddy`) is active on this host to serve `mod.\"common/site/net\".services`.";
        };
      };

      vpn = {
        available = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether a local VPN/Tailscale client daemon is active on this host.";
        };
      };

      # Exclusive host-local TCP/UDP port claims keyed by logical daemon name.
      # Register configurable or fixed single-daemon sockets here (including loopback
      # daemons that never touch `networking.firewall`); omit shared multicast ports
      # (e.g. mDNS 5353/udp) and opaque upstream multi-port firewall bundles.
      ports = lib.mkOption {
        default = {};
        description = "Exclusive host-local TCP/UDP ports claimed by active daemons on this host (keyed by logical backend name) for collision and proxy-drift assertions.";
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              tcp = lib.mkOption {
                type = lib.types.listOf lib.types.port;
                default = [];
                apply = lib.unique;
                description = "TCP ports bound by this service.";
              };
              udp = lib.mkOption {
                type = lib.types.listOf lib.types.port;
                default = [];
                apply = lib.unique;
                description = "UDP ports bound by this service.";
              };
            };
          }
        );
      };

      forwardAuth = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable local `forward_auth` SSO delegation for proxied services with `auth = \"sso\"`.";
        };
        address = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "127.0.0.1:9091";
          description = "Upstream authentication server `host:port` passed to reverse-proxy `forward_auth`.";
        };
      };

      oidc = {
        available = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether a local OpenID Connect 1.0 identity provider module is imported on this host.";
        };
        requested = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether any local service on this host requests OpenID Connect authentication.";
        };
        issuerUrl = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "https://auth.example.dev";
          description = "OpenID Connect 1.0 issuer URL (`https://<fqdn>`) advertised to relying parties on this host.";
        };
        systemdUnits = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          apply = lib.unique;
          description = "Local systemd units (reverse proxy and identity provider) that OIDC relying parties order `after`/`wants`.";
        };
      };
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    netCfg = config.mod.${moduleName};
    hostName = config.networking.hostName;
    hostCfg = siteNet.hosts.${hostName} or null;
    inherit (config.mod.meta) isVm;

    remoteProxiedPorts =
      if hostCfg != null && hostName != siteNet.proxyHost
      then
        builtins.attrValues hostCfg.services
        |> lib.concatMap (
          svc:
            lib.optional (svc.port != null) svc.port
            ++ (
              builtins.attrValues svc.routes
              |> builtins.filter (r: r.port != null)
              |> map (r: r.port)
            )
        )
        |> lib.unique
      else [];

    localServiceEntries =
      lib.mapAttrsToList (dns.mkServiceEntry "mod.\"common/site/net\".services") netCfg.services;

    # Proxied services targeting `hostName` (`site.net.hosts.<hostName>` + `mod."common/site/net".services`),
    # checked against `netCfg.ports.<backend>.tcp` to catch proxy/daemon port drift.
    localHostServiceEntries =
      (
        if hostCfg != null
        then lib.mapAttrsToList (dns.mkServiceEntry "site.net.hosts.${hostName}.services") hostCfg.services
        else []
      )
      ++ localServiceEntries;

    mkLocalPortCollisions = proto:
      lib.mapAttrsToList (
        daemon: pCfg:
          map (port: {inherit daemon port;}) pCfg.${proto}
      )
      netCfg.ports
      |> lib.concatLists
      |> dns.duplicatesBy (e: toString e.port);
  in {
    mod = {
      "common/firewall" = {
        zones = {
          lan.cidrs = netCfg.trustedCidrs ++ lib.optional isVm "10.0.2.0/24";
          proxy.cidrs = lib.optional (siteNet.lib.proxyIpv4 != null) "${siteNet.lib.proxyIpv4}/32";
        };
        ingress.proxy-upstreams = lib.mkIf (remoteProxiedPorts != []) {
          zones = ["proxy"];
          tcp = remoteProxiedPorts;
          withoutProvider = "assert";
        };
      };
      ${moduleName} = {
        trustedCidrs = [
          "127.0.0.0/8"
          "::1/128"
          "10.0.0.0/8"
          "172.16.0.0/12"
          "192.168.0.0/16"
          "fd00::/8"
        ];
        dnsRecords = lib.mkIf (hostCfg != null && hostCfg.ipv4 != null) (
          netCfg.services
          |> lib.filterAttrs (
            _: svc: svc.domain != null && lib.hasInfix "." (siteNet.lib.extractHostname (siteNet.lib.qualifyService svc))
          )
          |> lib.mapAttrs' (
            _: svc:
              lib.nameValuePair (siteNet.lib.extractHostname (siteNet.lib.qualifyService svc)) (lib.mkDefault hostCfg.ipv4)
          )
        );
        # Seed `ports.<backend>.tcp` at `mkDefault` priority from proxied services on
        # this host so standalone `site.net.hosts` entries participate in collision
        # checks, while explicit `ports.<backend>.tcp` claims from feature modules
        # take precedence and let host assertions detect proxy-vs-daemon port drift.
        ports = let
          localProxiedServices =
            lib.optionalAttrs (hostCfg != null) hostCfg.services
            // netCfg.services;
          localPortTargets =
            builtins.attrValues localProxiedServices
            |> lib.concatMap (
              svc:
                lib.optional (svc.port != null) {inherit (svc) backend port;}
                ++ (
                  builtins.attrValues svc.routes
                  |> builtins.filter (r: r.port != null)
                  |> map (r: {inherit (r) backend port;})
                )
            );
        in
          localPortTargets
          |> builtins.groupBy (t: t.backend)
          |> builtins.mapAttrs (_: targets: {
            tcp = lib.mkDefault (map (t: t.port) targets);
          });
      };
    };

    networking = lib.mkIf (hostCfg != null && hostCfg.ipv4 != null && !isVm) {
      interfaces = lib.optionalAttrs (hostCfg.interface != null) {
        ${hostCfg.interface} = {
          useDHCP = false;
          ipv4.addresses = [
            {
              address = hostCfg.ipv4;
              inherit (hostCfg) prefixLength;
            }
          ];
        };
      };
      defaultGateway = lib.mkIf (hostCfg.gateway != null) hostCfg.gateway;
      nameservers = lib.mkIf (hostCfg.nameservers != []) hostCfg.nameservers;
    };

    assertions =
      [
        {
          assertion = netCfg.services == {} || siteNet.proxyHost == hostName || netCfg.proxy.available;
          message = "mod.\"common/site/net\".services is non-empty on '${hostName}', which has no local reverse proxy and is not site.net.proxyHost ('${toString siteNet.proxyHost}'); import a reverse proxy (e.g. `feat/net/caddy`) or declare remote services under site.net.hosts.${hostName}.services instead.";
        }
        {
          assertion = !netCfg.forwardAuth.enable || netCfg.forwardAuth.address != null;
          message = "mod.\"common/site/net\".forwardAuth.address must be set when forwardAuth.enable is true.";
        }
      ]
      ++ lib.optional (hostCfg != null && hostCfg.ipv4 != null && !isVm) {
        assertion = hostCfg.interface != null;
        message = "site.net.hosts.${hostName}.interface must be set when ipv4 is specified.";
      }
      ++ lib.optional (hostCfg != null && hostName != siteNet.proxyHost && hostCfg.services != {} && siteNet.proxyHost != null) {
        assertion = siteNet.lib.proxyIpv4 != null;
        message = "site.net.hosts.${siteNet.proxyHost}.ipv4 must be set so backend host '${hostName}' can allow inbound connections from proxyHost.";
      }
      ++ dns.serviceEntryAssertions localServiceEntries
      ++ (
        localHostServiceEntries
        |> lib.concatMap (
          e:
            lib.optional (e.svc.port != null) {
              inherit (e) source;
              inherit (e.svc) backend port;
            }
            ++ (
              lib.mapAttrsToList (
                routePath: r:
                  lib.optional (r.port != null) {
                    source = "${e.source}.routes.\"${routePath}\"";
                    inherit (r) backend port;
                  }
              )
              e.svc.routes
              |> lib.concatLists
            )
        )
        |> map (t: let
          backendTcp = (netCfg.ports.${t.backend} or {}).tcp or [];
        in {
          assertion = builtins.elem t.port backendTcp;
          message = "${t.source}: proxied port ${toString t.port} does not match local '${t.backend}' TCP port(s) (${lib.concatMapStringsSep ", " toString backendTcp}).";
        })
      )
      ++ lib.concatMap (
        proto:
          lib.mapAttrsToList (port: entries: {
            assertion = false;
            message = "mod.\"common/site/net\".ports: ${lib.toUpper proto} port ${port} on '${hostName}' is claimed by multiple services: ${lib.concatMapStringsSep ", " (e: e.daemon) entries}";
          })
          (mkLocalPortCollisions proto)
      )
      ["tcp" "udp"];
  };
}
