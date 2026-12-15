# Headscale coordination server options, ACL policy, OIDC integration, and config validation for `feat/net/headscale`.
{lib, ...} @ flake: let
  moduleName = "feat/net/headscale";
  ipv4Prefix = "100.64.0.0/10";
  ipv6Prefix = "fd7a:115c:a1e0::/48";
in {
  flake.nixosModules."common/options" = {config, ...}: let
    selfCfg = config.mod.${moduleName};
    domainCfg =
      if selfCfg.domain != null
      then flake.config.site.net.domains.${selfCfg.domain} or null
      else null;
  in {
    options.mod.${moduleName} = {
      port = lib.mkOption {
        type = lib.types.port;
        default = 8085;
        description = "Local loopback TCP port Headscale listens on";
      };
      domainTag = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "vpn";
        description = "Select the unique domain in `site.net.domains` carrying this tag";
      };
      domain = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default =
          if selfCfg.domainTag != null
          then flake.config.site.net.lib.resolveTag selfCfg.domainTag
          else null;
        defaultText = lib.literalExpression ''
          if config.mod."feat/net/headscale".domainTag != null
          then site.net.lib.resolveTag config.mod."feat/net/headscale".domainTag
          else null
        '';
        description = "Base domain key in `site.net.domains` hosting Headscale (`<subdomain>.<domain>`) and MagicDNS (`tail.<domain>`)";
      };
      subdomain = lib.mkOption {
        type = lib.types.str;
        default = "vpn";
        description = "Subdomain label under `domain` where Tailscale clients reach Headscale";
      };
      access = lib.mkOption {
        type = lib.types.enum ["lan" "public"];
        default =
          if domainCfg != null && domainCfg.tls == "acme"
          then "public"
          else "lan";
        defaultText = lib.literalExpression ''if domain.tls == "acme" then "public" else "lan"'';
        description = "Client reachability policy when auto-registering Headscale on `site.net.proxyHost`";
      };
      adminUsers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = flake.config.site.net.adminEmails;
        defaultText = lib.literalExpression "site.net.adminEmails";
        example = ["user@example.net"];
        description = "User email identifiers (`user@domain`) placed in `group:devs` for `tag:router` ownership and route auto-approval";
      };
      autoApproveRoutes = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["192.168.1.0/24"];
        description = "Subnet CIDRs automatically approved in Headscale's ACL policy when advertised by `adminUsers` or `tag:router`";
      };
      enableSsh = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Allow `adminUsers` (`group:devs`) to connect via Tailscale SSH to their own devices (`autogroup:self`) and `tag:router` nodes in Headscale's ACL policy";
      };
      sshUsers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = ["autogroup:nonroot"];
        example = ["autogroup:nonroot" "root"];
        description = "Target OS usernames (or `autogroup:nonroot`) permitted by Headscale's Tailscale SSH policy when `enableSsh` is enabled";
      };
      splitDnsNameservers = lib.mkOption {
        type = lib.types.nullOr (lib.types.listOf lib.types.str);
        default = null;
        example = ["192.168.86.25"];
        description = "DNS server IPv4/IPv6 addresses advertised via Headscale Split-DNS for `site.net.domains` with `splitDns = true` (`null` defaults to this host's `site.net.hosts.<host>.ipv4` when set)";
      };
      enableOidc = lib.mkOption {
        type = lib.types.bool;
        default = config.mod."common/site/net".oidc.available;
        defaultText = lib.literalExpression ''config.mod."common/site/net".oidc.available'';
        description = "Enable OpenID Connect node authentication via `mod.\"common/site/net\".oidc`";
      };
      oidcClientSecretFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Runtime secret file containing Headscale's OIDC client secret when `enableOidc` is enabled (defaults to `config.sops.secrets.\"services/headscale/oidc_client_secret\".path`; for custom `sops.secrets.<key>`, use `\"\${config.sops.defaultSymlinkPath}/<key>\"`)";
      };
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    netCfg = config.mod."common/site/net";
    flakeNet = flake.config.site.net;
    currentHost = config.networking.hostName;
    package = pkgs.headscale;

    serverDomain =
      if cfg.domain != null
      then flakeNet.lib.qualifyKeyFor cfg.domain cfg.subdomain
      else null;
    magicDnsDomain =
      if cfg.domain != null
      then "tail.${cfg.domain}"
      else null;
    oidcIssuerUrl = netCfg.oidc.issuerUrl;
    oidcSecretPath =
      if !cfg.enableOidc
      then ""
      else if cfg.oidcClientSecretFile != null
      then toString cfg.oidcClientSecretFile
      else config.sops.secrets."services/headscale/oidc_client_secret".path;
  in {
    assertions =
      flakeNet.lib.domainAssertions {
        inherit (cfg) domain domainTag;
        optionPrefix = "mod.\"${moduleName}\"";
      }
      ++ [
        {
          assertion = serverDomain == null || serverDomain != magicDnsDomain;
          message = "mod.\"${moduleName}\": subdomain '${cfg.subdomain}' collides with MagicDNS domain 'tail'.";
        }
        {
          assertion =
            flakeNet.vpnUrl
            == null
            || serverDomain == null
            || lib.removeSuffix "/" flakeNet.vpnUrl == "https://${serverDomain}";
          message = "mod.\"${moduleName}\": server URL ('https://${toString serverDomain}') disagrees with site.net.vpnUrl ('${toString flakeNet.vpnUrl}').";
        }
        {
          assertion = cfg.autoApproveRoutes == [] || cfg.adminUsers != [];
          message = "mod.\"${moduleName}\": adminUsers (e.g. [\"user@example.com\"]) must be set when autoApproveRoutes is non-empty.";
        }
        {
          assertion = !cfg.enableSsh || cfg.adminUsers != [];
          message = "mod.\"${moduleName}\": adminUsers (e.g. [\"user@example.com\"]) must be set when enableSsh is true.";
        }
        {
          assertion = !cfg.enableSsh || cfg.sshUsers != [];
          message = "mod.\"${moduleName}\": sshUsers must be non-empty when enableSsh is true.";
        }
        {
          assertion = !cfg.enableOidc || oidcIssuerUrl != null;
          message = "mod.\"${moduleName}\".enableOidc requires mod.\"common/site/net\".oidc.issuerUrl to be set (e.g. via `feat/net/authelia` with a configured domain on this host).";
        }
      ];

    mod."common/site/net" = {
      # Allow authenticated tailnet nodes to pass LAN CIDR guards for `access = "lan"` services
      trustedCidrs = [
        ipv4Prefix
        ipv6Prefix
      ];
      oidc.requested = lib.mkIf cfg.enableOidc true;
      ports.headscale.tcp = [cfg.port];
      services =
        lib.optionalAttrs (flakeNet.lib.canAutoRegisterService {
          inherit currentHost;
          inherit (cfg) domain;
          fqdn = serverDomain;
          hasLocalProxy = netCfg.proxy.available;
        }) {
          headscale = {
            inherit (cfg) access domain port subdomain;
            auth = "none";
            portal = {
              show = lib.mkDefault false;
              title = "Headscale";
              description = "Tailnet coordination server";
              category = "Networking";
              icon = "sh:headscale";
              healthPath = "/health";
            };
          };
        };
    };

    sops.secrets = lib.mkIf (cfg.enableOidc && cfg.oidcClientSecretFile == null) {
      "services/headscale/oidc_client_secret" = {
        owner = lib.mkDefault config.services.headscale.user;
      };
    };

    services.headscale = let
      hostIpv4 = (flakeNet.hosts.${currentHost} or {}).ipv4 or null;
      splitDnsNameservers =
        if cfg.splitDnsNameservers != null
        then cfg.splitDnsNameservers
        else lib.optional (hostIpv4 != null) hostIpv4;
      splitDnsDomains =
        flakeNet.domains
        |> lib.filterAttrs (_: dCfg: dCfg.splitDns)
        |> builtins.attrNames;
      policyFile = (pkgs.formats.json {}).generate "headscale-policy.json" (
        {
          acls = [
            {
              action = "accept";
              src = ["*"];
              dst = ["*:*"];
            }
          ];
        }
        // lib.optionalAttrs (cfg.adminUsers != []) {
          groups = {
            "group:devs" = cfg.adminUsers;
          };
          tagOwners = {
            "tag:router" = ["group:devs"];
          };
        }
        // lib.optionalAttrs (cfg.autoApproveRoutes != [] && cfg.adminUsers != []) {
          autoApprovers = {
            routes = lib.genAttrs cfg.autoApproveRoutes (_: [
              "group:devs"
              "tag:router"
            ]);
          };
        }
        // lib.optionalAttrs (cfg.enableSsh && cfg.adminUsers != []) {
          ssh = [
            {
              action = "accept";
              src = ["group:devs"];
              dst = ["autogroup:self"];
              users = cfg.sshUsers;
            }
            {
              action = "accept";
              src = ["group:devs"];
              dst = ["tag:router"];
              users = cfg.sshUsers;
            }
          ];
        }
      );
    in {
      enable = true;
      inherit package;
      inherit (cfg) port;
      address = "127.0.0.1";
      settings =
        {
          server_url = "https://${toString serverDomain}";
          prefixes = {
            v4 = ipv4Prefix;
            v6 = ipv6Prefix;
          };
          dns = {
            magic_dns = true;
            base_domain = toString magicDnsDomain;
            override_local_dns = false;
            nameservers.split = lib.optionalAttrs (splitDnsNameservers != []) (
              lib.genAttrs splitDnsDomains (_: splitDnsNameservers)
            );
          };
          policy = {
            mode = "file";
            path = policyFile;
          };
        }
        // lib.optionalAttrs cfg.enableOidc {
          oidc = {
            only_start_if_oidc_is_available = false;
            issuer = toString oidcIssuerUrl;
            client_id = "headscale";
            client_secret_path = oidcSecretPath;
            scope = [
              "openid"
              "profile"
              "email"
              "groups"
            ];
            allowed_groups = ["devs"];
            pkce = {
              enabled = true;
              method = "S256";
            };
          };
        };
    };

    systemd.services.headscale = lib.mkIf (cfg.enableOidc && netCfg.oidc.systemdUnits != []) {
      after = netCfg.oidc.systemdUnits;
      wants = netCfg.oidc.systemdUnits;
    };

    system.checks = let
      checkScript = pkgs.replaceVars ../check-config.sh {
        HEADSCALE_BIN = lib.getExe package;
        CONFIG_FILE = config.services.headscale.configFile;
        OIDC_SECRET_PATH = oidcSecretPath;
      };
    in
      lib.mkIf (serverDomain != null && magicDnsDomain != null) [
        (pkgs.runCommand "check-headscale-config" {} ''
          ${pkgs.runtimeShell} ${checkScript} "$out"
        '')
      ];
  };
}
