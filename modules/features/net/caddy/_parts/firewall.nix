# Zone ingress and systemd `NFTSet` egress sandbox rules for `feat/net/caddy`.
{lib, ...} @ flake: let
  moduleName = "feat/net/caddy";
  endpoints = import ../_lib/endpoints.nix {inherit lib;};
  vhostsLib = import ../_lib/vhosts.nix {inherit lib;};
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName} = {
      egressSandbox = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Restrict outbound connections from `caddy.service` via kernel `nftables` UID filtering";
        };
        extraAllowedTargets = lib.mkOption {
          default = [];
          description = "Additional outbound IP/localhost endpoints `caddy.service` may connect to";
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                address = lib.mkOption {
                  type = lib.types.str;
                  example = "192.168.86.138";
                  description = "Destination IPv4/IPv6 literal or `127.0.0.1`/`localhost`";
                };
                port = lib.mkOption {
                  type = lib.types.port;
                  description = "Destination port";
                };
                proto = lib.mkOption {
                  type = lib.types.enum ["tcp" "udp"];
                  default = "tcp";
                  description = "Transport protocol";
                };
              };
            }
          );
        };
      };
      openLanFirewall = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to open HTTP/HTTPS ports to `mod.\"common/site/net\".trustedCidrs`";
      };
      openPublicFirewall = lib.mkOption {
        type = lib.types.nullOr lib.types.bool;
        default = null;
        description = "Whether to open HTTPS (443 TCP/UDP) globally; defaults to true when any public virtual host is configured";
      };
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    netCfg = config.mod."common/site/net";
    flakeNet = flake.config.site.net;
    inherit (config.services.caddy) httpPort httpsPort;

    discoveredServices = vhostsLib.discoverServices {
      inherit flakeNet netCfg;
      currentHost = config.networking.hostName;
    };
    explicitEntries = vhostsLib.parseExplicitEntries {
      inherit flakeNet;
      inherit (cfg) virtualHosts;
    };
    forwardAuthEp =
      if netCfg.forwardAuth.address != null
      then endpoints.parseEndpoint netCfg.forwardAuth.address
      else null;
  in {
    assertions = lib.optionals cfg.egressSandbox.enable (let
      remoteHostsWithoutIpv4 =
        discoveredServices
        |> builtins.filter (
          d:
            !d.isLocal
            && d.targetIpv4 == null
            && (d.svc.port != null || builtins.any (r: r.port != null) (builtins.attrValues d.svc.routes))
        )
        |> map (d: d.targetHostName)
        |> lib.unique;
      invalidExtraTargets =
        builtins.filter (t: !(endpoints.isValidSandboxHost t.address)) cfg.egressSandbox.extraAllowedTargets;
    in
      (map (host: {
          assertion = false;
          message = "site.net.hosts.${host}: static ipv4 must be set when exposing proxied services with mod.\"${moduleName}\".egressSandbox.enable = true.";
        })
        remoteHostsWithoutIpv4)
      ++ lib.optional (netCfg.forwardAuth.enable && netCfg.forwardAuth.address != null) {
        assertion = forwardAuthEp != null && endpoints.isValidSandboxHost forwardAuthEp.host;
        message = "mod.\"common/site/net\".forwardAuth.address '${toString netCfg.forwardAuth.address}' must be a literal IP:port or localhost:port when egressSandbox is enabled.";
      }
      ++ map (t: {
        assertion = false;
        message = "mod.\"${moduleName}\".egressSandbox.extraAllowedTargets: address '${t.address}' must be an IPv4/IPv6 literal or localhost.";
      })
      invalidExtraTargets);

    mod."common/firewall" = {
      ingress = let
        hasPublicVHosts =
          builtins.any (
            d:
              d.svc.access
              == "public"
              || builtins.any (r: r.access == "public") (builtins.attrValues d.svc.routes)
          )
          discoveredServices
          || builtins.any (e: e.access == "public") explicitEntries;
        openPublic =
          if cfg.openPublicFirewall != null
          then cfg.openPublicFirewall
          else hasPublicVHosts;
      in {
        caddy-http = {
          enable = cfg.openLanFirewall;
          zones = ["lan" "vpn"];
          tcp = [httpPort];
        };
        caddy-https = {
          enable = openPublic || cfg.openLanFirewall;
          zones =
            if openPublic
            then ["public"]
            else ["lan" "vpn"];
          tcp = [httpsPort];
          udp = [httpsPort];
        };
      };

      egress.caddy = {
        enable = cfg.egressSandbox.enable;
        required = true;
        loopbackPorts.tcp = [2019];
        allowedTargets =
          (
            discoveredServices
            |> builtins.filter (d: d.isLocal || d.targetIpv4 != null)
            |> lib.concatMap (
              d: let
                address =
                  if d.isLocal
                  then "127.0.0.1"
                  else d.targetIpv4;
                ports =
                  lib.optional (d.svc.port != null) d.svc.port
                  ++ (
                    builtins.attrValues d.svc.routes
                    |> builtins.filter (r: r.port != null)
                    |> map (r: r.port)
                  );
              in
                map (port: {
                  inherit address port;
                  proto = "tcp";
                }) (lib.unique ports)
            )
          )
          ++ (
            explicitEntries
            |> builtins.filter (e: e.upstream != null && endpoints.isValidSandboxHost e.upstream.host)
            |> map (e: {
              address = e.upstream.host;
              inherit (e.upstream) port;
              proto = "tcp";
            })
          )
          ++ lib.optional (netCfg.forwardAuth.enable && forwardAuthEp != null && endpoints.isValidSandboxHost forwardAuthEp.host) {
            address = forwardAuthEp.host;
            inherit (forwardAuthEp) port;
            proto = "tcp";
          }
          ++ cfg.egressSandbox.extraAllowedTargets;
        internet = "restricted";
        publicPorts = {
          tcp = [
            httpPort
            httpsPort
          ];
          udp = [
            53
            httpsPort
          ];
        };
      };
    };
  };
}
