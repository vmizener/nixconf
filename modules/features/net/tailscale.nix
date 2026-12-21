/*
  feat/net/tailscale

Enables the Tailscale client/router daemon using `site.net.vpnUrl` and
registers `vpn` zone ingress and subnet-router forwarding with `common/firewall`.

Exposes:

- flake.nixosModules."feat/net/tailscale":
*/
{...} @ flake: let
  moduleName = "feat/net/tailscale";
  interfaceName = "tailscale0";
  ipv4Prefix = "100.64.0.0/10";
  ipv6Prefix = "fd7a:115c:a1e0::/48";
in {
  flake.nixosModules."common/options" = {lib, ...}: {
    options.mod.${moduleName} = {
      role = lib.mkOption {
        type = lib.types.enum ["client" "router" "both"];
        default = "client";
        description = ''
          Routing role for this Tailscale node:
          - `"client"`: Standard peer (accepts advertised subnet routes by default unless `acceptRoutes = false`).
          - `"router"`: Subnet router enabling kernel IP forwarding (does not accept peer routes by default).
          - `"both"`: Both advertises and accepts routes by default.
        '';
      };
      acceptRoutes = lib.mkOption {
        type = lib.types.bool;
        default = true;
        defaultText = lib.literalExpression ''role != "router"'';
        description = "Whether to accept subnet routes advertised by other Tailscale peers (`--accept-routes`). Defaults to `false` when `role == \"router\"` and `true` otherwise; set to `false` on LAN-resident Linux hosts physically on an advertised subnet to avoid overriding direct LAN routes in table 52.";
      };
      advertiseRoutes = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["192.168.86.0/24"];
        description = "Subnet CIDRs advertised by this node when acting as a subnet router";
      };
      authKeyFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional runtime secret file containing a pre-auth key for unattended node registration";
      };
      openFirewall = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to open Tailscale's WireGuard UDP port in the firewall";
      };
      enableSsh = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable Tailscale SSH (`--ssh`) so authorized tailnet peers (including browser consoles) can open SSH sessions to this host";
      };
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    lib,
    ...
  }: let
    cfg = config.mod.${moduleName};
    loginServer = flake.config.site.net.vpnUrl;
    isRouter = cfg.role == "router" || cfg.role == "both";
    routingFeatures =
      if isRouter && cfg.acceptRoutes
      then "both"
      else if isRouter
      then "server"
      else if cfg.acceptRoutes
      then "client"
      else "none";
    routesArg = "--advertise-routes=${lib.concatStringsSep "," cfg.advertiseRoutes}";
    acceptRoutesArg = "--accept-routes=${lib.boolToString cfg.acceptRoutes}";
    sshArg = "--ssh=${lib.boolToString cfg.enableSsh}";
  in {
    assertions = [
      {
        assertion = cfg.advertiseRoutes == [] || isRouter;
        message = "mod.\"${moduleName}\": advertiseRoutes is non-empty, so role must be \"router\" or \"both\" (currently \"${cfg.role}\").";
      }
    ];

    mod = {
      meta.imported = [moduleName];
      ${moduleName}.acceptRoutes = lib.mkDefault (cfg.role != "router");
      "common/site/net" = {
        vpn.available = true;
        # Allow authenticated tailnet nodes to pass LAN CIDR guards for `access = "lan"` services
        trustedCidrs = [
          ipv4Prefix
          ipv6Prefix
        ];
        ports.tailscale.udp = [config.services.tailscale.port];
      };
      "common/firewall" = {
        zones.vpn.interfaces = [interfaceName];
        ingress.tailscale = {
          enable = cfg.openFirewall;
          zones = ["public"];
          udp = [config.services.tailscale.port];
        };
        forward = {
          enable = lib.mkIf isRouter true;
          rules.tailscale = {
            enable = isRouter;
            fromZones = ["vpn"];
            toCidrs = cfg.advertiseRoutes;
          };
        };
      };
    };

    services.tailscale = {
      enable = true;
      inherit (cfg) authKeyFile;
      openFirewall = false;
      inherit interfaceName;
      useRoutingFeatures = routingFeatures;
      disableUpstreamLogging = true;
      authKeyParameters = lib.optionalAttrs (cfg.authKeyFile != null && loginServer != null) {
        baseURL = loginServer;
      };
      extraUpFlags =
        lib.optional (loginServer != null) "--login-server=${loginServer}"
        ++ [
          acceptRoutesArg
          sshArg
        ]
        ++ lib.optional (cfg.advertiseRoutes != []) routesArg;
      extraSetFlags =
        [
          acceptRoutesArg
          sshArg
        ]
        ++ lib.optional (cfg.advertiseRoutes != []) routesArg;
    };
  };
}
