# Loopback Tailscale LocalAPI status bridge options and systemd unit for `feat/net/portal/glance`.
{lib, ...}: let
  moduleName = "feat/net/portal/glance";
in {
  flake.nixosModules."common/options" = {config, ...}: {
    options.mod.${moduleName}.tailnetWidget = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = config.mod."common/site/net".vpn.available;
        defaultText = lib.literalExpression ''config.mod."common/site/net".vpn.available'';
        description = "Whether to render a live Tailnet nodes `custom-api` widget backed by the local `tailscaled` daemon.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 3003;
        description = "Local loopback TCP port serving normalized Tailscale peer status JSON for Glance.";
      };
      collapseAfter = lib.mkOption {
        type = lib.types.int;
        default = 8;
        description = "Maximum number of tailnet nodes shown before collapsing.";
      };
      cache = lib.mkOption {
        type = lib.types.str;
        default = "30s";
        description = "Glance cache duration for tailnet status refreshes.";
      };
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName}.tailnetWidget;
    netCfg = config.mod."common/site/net";
  in {
    config = lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = netCfg.vpn.available;
          message = "mod.\"${moduleName}\".tailnetWidget.enable = true requires a local Tailscale daemon (`feat/net/tailscale`).";
        }
      ];

      mod = {
        "common/site/net".ports.glance-tailnet.tcp = [cfg.port];
        "common/firewall".egress.glance.allowedTargets = [
          {
            address = "127.0.0.1";
            inherit (cfg) port;
            proto = "tcp";
          }
        ];
      };

      systemd.services.glance-tailnet-status = {
        description = "Glance Tailnet peer status JSON bridge";
        after = [
          "network.target"
          "tailscaled.service"
        ];
        wants = ["tailscaled.service"];
        wantedBy = ["multi-user.target"];
        serviceConfig = {
          ExecStart = "${lib.getExe pkgs.python3} ${../tailnet-status.py}";
          Environment = [
            "LISTEN_HOST=127.0.0.1"
            "LISTEN_PORT=${toString cfg.port}"
          ];
          Restart = "on-failure";
          DynamicUser = true;
          BindReadOnlyPaths = ["-/run/tailscale"];
          PrivateTmp = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          NoNewPrivileges = true;
          CapabilityBoundingSet = "";
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
          PrivateUsers = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectControlGroups = true;
          RestrictNamespaces = true;
          RestrictRealtime = true;
          SystemCallArchitectures = "native";
        };
      };

      systemd.services.glance = {
        after = ["glance-tailnet-status.service"];
        wants = ["glance-tailnet-status.service"];
      };
    };
  };
}
