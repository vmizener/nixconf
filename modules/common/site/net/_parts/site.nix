# Cross-host `options.site.net` schema, DNS synthesis, and topology assertions for `common/site/net`.
{lib, ...} @ flake: let
  moduleName = "common/site/net";
  siteNet = flake.config.site.net;
  dns = (import ../_lib/dns.nix {inherit lib;}).forSite siteNet;
  serviceSubmodule = (import ../_lib/options.nix {inherit lib;}).mkServiceSubmodule siteNet;
  mkPreset = lib.mkOverride 1100;
in {
  options.site.net = {
    defaultDomain = lib.mkOption {
      type = lib.types.str;
      default = "lan";
      description = "Default key in `site.net.domains` used when a service omits both `domain` and `domainTag`";
    };
    proxyHost = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Hostname running the reverse proxy (Caddy) for `site.net.hosts.*.services`";
    };
    vpnUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = let
        vpnDomain = siteNet.lib.resolveTag "vpn";
      in
        if vpnDomain != null
        then "https://vpn.${vpnDomain}"
        else null;
      defaultText = lib.literalExpression ''
        let vpnDomain = config.site.net.lib.resolveTag "vpn";
        in if vpnDomain != null then "https://vpn.''${vpnDomain}" else null
      '';
      example = "https://vpn.example.dev";
      description = "VPN coordination server URL used as the default `loginServer` across `feat/net/tailscale` hosts";
    };
    adminEmails = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Admin identities (`user@domain`) granted VPN route/tag ownership (populated from `[net].admin_emails` in `site.meta.configFiles`)";
    };
    dns = lib.mkOption {
      default = {};
      description = "Named DNS provider accounts mapped 1:1 to `net/dns/<account>/` in `secrets.yaml` (populated from `[net.dns.<account>]` in `site.meta.configFiles`)";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            provider = lib.mkOption {
              type = lib.types.str;
              example = "porkbun";
              description = "Lego DNS-01 provider name for this account";
            };
          };
        }
      );
    };
    domains = lib.mkOption {
      default = {};
      description = "Named network domains and their role tags, reachability, TLS, authentication, and DNS policies";
      type = lib.types.attrsOf (
        lib.types.submodule ({config, ...}: {
          options = {
            tags = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [];
              apply = lib.unique;
              example = ["public" "sso"];
              description = "Role tags advertised by this domain (referenced via `domainTag` on services and feature modules)";
            };
            access = lib.mkOption {
              type = lib.types.enum ["lan" "public"];
              default = "lan";
              description = ''
                Default client reachability policy for virtual hosts in this domain:
                - `"lan"`: Restricted to `mod."common/site/net".trustedCidrs` (LAN + VPN).
                - `"public"`: Reachable from the public internet (opens WAN `httpsPort`).
              '';
            };
            tls = lib.mkOption {
              type = lib.types.enum ["internal" "acme"];
              default =
                if config.access == "public"
                then "acme"
                else "internal";
              defaultText = lib.literalExpression ''if config.access == "public" then "acme" else "internal"'';
              description = ''
                TLS certificate strategy for virtual hosts in this domain:
                - `"internal"`: Self-signed certificate from Caddy's local CA (`tls internal`).
                - `"acme"`: Public wildcard certificate (`<domain>` + `*.<domain>`) via `security.acme` DNS-01.
              '';
            };
            dnsAccount = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "work";
              description = "Optional key in `site.net.dns` overriding the default ACME DNS-01 account for this domain";
            };
            defaultAuth = lib.mkOption {
              type = lib.types.enum ["sso" "none"];
              default =
                if config.access == "public"
                then "sso"
                else "none";
              defaultText = lib.literalExpression ''if config.access == "public" then "sso" else "none"'';
              description = "Default proxy authentication policy inherited by services registered on this domain";
            };
            publishHosts = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Whether to publish `<host>.<domain> -> ipv4` records in `allDnsRecords` for hosts with a static IPv4";
            };
            splitDns = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Whether VPN coordination servers (e.g. Headscale) route DNS queries for this domain to `proxyHost`";
            };
          };
        })
      );
    };
    hosts = lib.mkOption {
      default = {};
      description = "Per-host static IP, DNS record, and reverse-proxy service inventory";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            interface = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Network interface name for static IPv4 assignment (e.g. 'eno1', 'end0', 'eth0')";
            };
            ipv4 = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Static LAN IPv4 address assigned to this host";
            };
            vpnIpv4 = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              example = "100.64.0.2";
              description = "Static VPN/tailnet IPv4 address assigned to this host";
            };
            prefixLength = lib.mkOption {
              type = lib.types.ints.between 1 32;
              default = 24;
              description = "Subnet prefix length for the static IPv4 address";
            };
            gateway = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Default IPv4 gateway address";
            };
            nameservers = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [];
              description = "DNS nameservers to configure on this host";
            };
            dnsRecords = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = {};
              description = "Additional DNS hostname-to-IPv4 mappings published by this host";
            };
            services = lib.mkOption {
              default = {};
              type = lib.types.attrsOf serviceSubmodule;
              description = "Network services exposed by this host for reverse proxying";
            };
          };
        }
      );
    };

    allDnsRecords = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      readOnly = true;
      description = "Merged DNS records across `site.net.hosts` and proxied services";
    };
    lib = lib.mkOption {
      type = lib.types.attrsOf lib.types.raw;
      readOnly = true;
      internal = true;
      description = "Helper functions for resolving domain tags and qualifying `site.net` hostnames";
    };
  };

  config = {
    site.net = {
      domains.lan = {
        tags = mkPreset ["lan"];
        access = mkPreset "lan";
        tls = mkPreset "internal";
        defaultAuth = mkPreset "none";
        publishHosts = mkPreset true;
        splitDns = mkPreset true;
      };
      lib = dns.netLib;
      inherit (dns) allDnsRecords;
    };

    flake.nixosModules.${moduleName} = {config, ...}: let
      netCfg = config.mod.${moduleName};
      hostName = config.networking.hostName;
      declaredDomainNames = builtins.attrNames siteNet.domains;

      siteServiceEntries =
        lib.mapAttrsToList (
          host: h:
            lib.mapAttrsToList (dns.mkServiceEntry "site.net.hosts.${host}.services") h.services
        )
        siteNet.hosts
        |> lib.concatLists;

      localServiceEntries =
        lib.mapAttrsToList (dns.mkServiceEntry "mod.\"common/site/net\".services") netCfg.services;

      ipv4Collisions =
        lib.mapAttrsToList (host: h: {
          inherit host;
          inherit (h) ipv4;
        })
        siteNet.hosts
        |> builtins.filter (e: e.ipv4 != null)
        |> dns.duplicatesBy (e: e.ipv4);

      vpnIpv4Collisions =
        lib.mapAttrsToList (host: h: {
          inherit host;
          inherit (h) vpnIpv4;
        })
        siteNet.hosts
        |> builtins.filter (e: e.vpnIpv4 != null)
        |> dns.duplicatesBy (e: e.vpnIpv4);

      serviceCollisions =
        (siteServiceEntries ++ localServiceEntries)
        |> builtins.filter (e: e.domainCfg != null)
        |> dns.duplicatesBy (e: e.key);

      dnsCollisions = let
        inherit (siteNet.lib) hostRecordsFor proxyIpv4;
        hostDnsEntries =
          lib.mapAttrsToList (
            host: h:
              lib.mapAttrsToList (fqdn: ip: {
                inherit fqdn ip;
                source = "${host} (${ip})";
              })
              (hostRecordsFor host h)
          )
          siteNet.hosts
          |> lib.concatLists;
        serviceDnsEntries =
          lib.optionalAttrs (proxyIpv4 != null) (
            (siteServiceEntries ++ lib.optionals (hostName == siteNet.proxyHost) localServiceEntries)
            |> builtins.filter (e: e.domainCfg != null && lib.hasInfix "." e.fqdn)
            |> builtins.groupBy (e: e.fqdn)
          )
          |> lib.mapAttrsToList (fqdn: entries: {
            inherit fqdn;
            ip = proxyIpv4;
            source = "service ${lib.concatMapStringsSep "/" (e: e.source) entries} (${proxyIpv4})";
          });
      in
        dns.duplicatesBy (e: e.fqdn) (hostDnsEntries ++ serviceDnsEntries);

      remoteHostPortCollisions =
        siteNet.hosts
        |> lib.filterAttrs (host: _: host != hostName)
        |> lib.mapAttrsToList (
          host: h:
            lib.mapAttrsToList (dns.mkServiceEntry "site.net.hosts.${host}.services") h.services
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
            |> builtins.groupBy (e: toString e.port)
            |> lib.filterAttrs (_: group: builtins.length (lib.unique (map (e: e.backend) group)) > 1)
            |> lib.mapAttrsToList (port: entries: {inherit entries host port;})
        )
        |> lib.concatLists;
    in {
      assertions =
        [
          {
            assertion = siteNet.domains ? ${siteNet.defaultDomain};
            message = "site.net.defaultDomain '${siteNet.defaultDomain}' is not declared in site.net.domains (available: ${lib.concatStringsSep ", " declaredDomainNames}).";
          }
          {
            assertion = siteNet.proxyHost == null || siteNet.hosts ? ${siteNet.proxyHost};
            message = "site.net.proxyHost '${toString siteNet.proxyHost}' is not declared in site.net.hosts.";
          }
          {
            assertion = siteServiceEntries == [] || siteNet.proxyHost != null;
            message = "Proxied services are declared under site.net.hosts.*.services, but site.net.proxyHost is not set.";
          }
        ]
        ++ lib.mapAttrsToList (dName: dCfg: {
          assertion = dCfg.tls != "acme" || lib.hasInfix "." dName;
          message = "site.net.domains.${dName}: tls = \"acme\" requires a public multi-label domain name (contains '.'), got '${dName}'.";
        })
        siteNet.domains
        ++ lib.mapAttrsToList (dName: dCfg: {
          assertion = dCfg.dnsAccount == null || siteNet.dns ? ${dCfg.dnsAccount};
          message = "site.net.domains.${dName}: dnsAccount '${toString dCfg.dnsAccount}' is not declared in site.net.dns (available: ${lib.concatStringsSep ", " (builtins.attrNames siteNet.dns)}).";
        })
        siteNet.domains
        ++ dns.serviceEntryAssertions siteServiceEntries
        ++ lib.mapAttrsToList (ip: entries: {
          assertion = false;
          message = "site.net.hosts: static IPv4 '${ip}' is assigned to multiple hosts: ${lib.concatMapStringsSep ", " (e: e.host) entries}";
        })
        ipv4Collisions
        ++ lib.mapAttrsToList (ip: entries: {
          assertion = false;
          message = "site.net.hosts: static VPN IPv4 '${ip}' is assigned to multiple hosts: ${lib.concatMapStringsSep ", " (e: e.host) entries}";
        })
        vpnIpv4Collisions
        ++ lib.mapAttrsToList (key: entries: {
          assertion = false;
          message = "site.net.hosts: colliding service subdomain '${key}' declared by multiple services: ${lib.concatMapStringsSep ", " (e: e.source) entries}";
        })
        serviceCollisions
        ++ lib.mapAttrsToList (fqdn: entries: {
          assertion = false;
          message = "site.net.allDnsRecords: colliding DNS record '${fqdn}' published by multiple sources: ${lib.concatMapStringsSep ", " (e: e.source) entries}";
        })
        dnsCollisions
        ++ map (c: {
          assertion = false;
          message = "site.net.hosts.${c.host}.services: port ${c.port} is assigned to multiple backends: ${lib.concatMapStringsSep ", " (e: "${e.backend} (${e.source})") c.entries}";
        })
        remoteHostPortCollisions;
    };
  };
}
