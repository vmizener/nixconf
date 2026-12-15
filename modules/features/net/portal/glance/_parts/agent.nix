# Registers Glance as a `site.portal` provider with its host telemetry agent implementation.
{self, ...}: let
  runtimeConfigPath = "/run/glance-agent/agent.yaml";
in {
  site.portal.providers.glance = {
    defaultAgentPort = 27973;
    agentModule = {
      config,
      lib,
      pkgs,
      utils,
      ...
    }: let
      agentCfg = config.mod."common/site/portal".agent;
      package = self.packages.${pkgs.stdenv.hostPlatform.system}."pkg:glance-agent";
      pruneNulls = lib.filterAttrsRecursive (_: v: v != null);
      baseSettings = pruneNulls {
        server = {
          host = agentCfg.listenAddress;
          inherit (agentCfg) port;
        };
        system = {
          cpu-temp-sensor = agentCfg.cpuTempSensor;
          hide-mountpoints-by-default = agentCfg.hideMountpointsByDefault;
          mountpoints = lib.mapAttrs (_: mp: pruneNulls {inherit (mp) hide name;}) agentCfg.mountpoints;
        };
      };
      staticConfigFile = (pkgs.formats.yaml {}).generate "glance-agent.yaml" baseSettings;
      secretSettings = lib.recursiveUpdate baseSettings {
        server.token._secret = toString agentCfg.tokenFile;
      };
    in {
      config = lib.mkIf (agentCfg.enable && agentCfg.provider == "glance") {
        mod = {
          "common/site/net".ports.portal-agent.tcp = [agentCfg.port];
          "common/firewall".ingress.portal-agent = {
            zones = agentCfg.allowedZones;
            tcp = [agentCfg.port];
            withoutProvider = "assert";
          };
        };

        systemd.services.glance-agent = {
          description = "Glance Agent system metrics API";
          after = ["network.target"];
          wantedBy = ["multi-user.target"];
          serviceConfig =
            {
              ExecStart = "${lib.getExe package} --config ${
                if agentCfg.tokenFile != null
                then runtimeConfigPath
                else staticConfigFile
              }";
              Restart = "on-failure";
              DynamicUser = true;
              RuntimeDirectory = "glance-agent";
              RuntimeDirectoryMode = "0755";
              PrivateTmp = true;
              LockPersonality = true;
              MemoryDenyWriteExecute = true;
              PrivateUsers = true;
              ProtectHostname = true;
              ProtectKernelLogs = true;
              ProtectKernelModules = true;
              ProtectKernelTunables = true;
              ProtectControlGroups = true;
              ProcSubset = "all";
              RestrictNamespaces = true;
              RestrictRealtime = true;
              SystemCallArchitectures = "native";
              UMask = "0077";
            }
            // lib.optionalAttrs (agentCfg.tokenFile != null) {
              ExecStartPre =
                "+"
                + pkgs.writeShellScript "glance-agent-start-pre" ''
                  ${utils.genJqSecretsReplacementSnippet secretSettings runtimeConfigPath}
                  chown "$USER" ${runtimeConfigPath}
                  chmod 0400 ${runtimeConfigPath}
                '';
            };
        };
      };
    };
  };
}
