# Virtual host synthesis, DNS/port registration, and config validation for `feat/net/caddy`.
{lib, ...} @ flake: let
  moduleName = "feat/net/caddy";
  httpPort = 80;
  httpsPort = 443;
  vhostsLib = import ../_lib/vhosts.nix {inherit lib;};
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName}.virtualHosts = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.either lib.types.str (lib.types.attrsOf lib.types.anything)
      );
      default = {};
      description = ''
        Declarative virtual hosts. Keys without a dot automatically get `.${flake.config.site.net.defaultDomain}` appended.
        Values can be either an upstream URL/address string (shorthand for `reverse_proxy <upstream>`)
        or a `services.caddy.virtualHosts` submodule attrset.
      '';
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
    synthesized = vhostsLib.synthesizeVHosts {
      inherit currentHost flakeNet netCfg;
      acmeEnable = cfg.acme.enable;
      inherit (cfg) virtualHosts;
    };
  in {
    assertions =
      [
        {
          assertion = flakeNet.proxyHost == currentHost;
          message = "Host '${currentHost}' imports ${moduleName}; set site.net.proxyHost = \"${currentHost}\" so service DNS records point to this proxy.";
        }
      ]
      ++ lib.mapAttrsToList (key: entries: {
        assertion = false;
        message =
          "mod.\"${moduleName}\".virtualHosts: multiple keys qualify to '${key}': "
          + lib.concatMapStringsSep ", " (e: "'${e.rawKey}'") entries;
      })
      synthesized.explicitCollisions
      ++ (
        synthesized.discoveredServices
        |> builtins.filter (d: d.svc.auth == "sso")
        |> map (d: {
          assertion = netCfg.forwardAuth.enable && netCfg.forwardAuth.address != null;
          message = "site.net.hosts.${d.source}: service requires auth = \"sso\", but mod.\"common/site/net\".forwardAuth is not enabled.";
        })
      );

    mod."common/site/net" = let
      hostIpv4 = (flakeNet.hosts.${currentHost} or {}).ipv4 or null;
      explicitDnsVHosts =
        lib.filterAttrs (
          key: _: !(lib.hasPrefix "*." (flakeNet.lib.extractHostname key))
        )
        synthesized.explicitVHosts;
    in {
      ports.caddy = {
        tcp = [
          httpPort
          httpsPort
        ];
        udp = [httpsPort];
      };
      dnsRecords = lib.mkIf (hostIpv4 != null) (
        lib.mapAttrs' (
          key: _:
            lib.nameValuePair (flakeNet.lib.extractHostname key) (lib.mkDefault hostIpv4)
        )
        explicitDnsVHosts
      );
      oidc.systemdUnits = lib.mkIf netCfg.oidc.available ["caddy.service"];
    };

    services.caddy = let
      hasHttpsVHosts =
        builtins.any (k: !(lib.hasPrefix "http://" k)) (builtins.attrNames synthesized.allVHosts);
    in {
      enable = true;
      inherit httpPort httpsPort;
      package = pkgs.caddy;
      # Managed via `common/firewall` so port 80 stays restricted to `lan`/`vpn` zones
      openFirewall = false;
      globalConfig = lib.optionalString hasHttpsVHosts ''
        servers :${toString httpsPort} {
          strict_sni_host
        }
      '';
      virtualHosts = synthesized.allVHosts;
    };

    system.checks = let
      checkScript = pkgs.replaceVars ../check-config.sh {
        CADDY_BIN = lib.getExe config.services.caddy.package;
        CONFIG_FILE = config.services.caddy.configFile;
        LOG_DIR = config.services.caddy.logDir;
        MODE =
          if synthesized.usesRuntimeAcmeCerts
          then "adapt"
          else "validate";
      };
    in [
      (pkgs.runCommand "check-caddy-config" {} ''
        ${pkgs.runtimeShell} ${checkScript} "$out"
      '')
    ];
  };
}
