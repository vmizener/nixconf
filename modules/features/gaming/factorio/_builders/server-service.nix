# Builds a hardened `systemd.services."factorio-<name>"` unit definition.
{
  extraAdmins,
  lib,
  name,
  pkgs,
  srv,
}: let
  stateDir = "/var/lib/${srv.stateDirName}";
  runtimeName = "factorio/${name}";
  runtimeDir = "/run/${runtimeName}";
  savePath = "${stateDir}/saves/${srv.saveName}.zip";

  credentials =
    lib.optional (srv.tokenFile != null) "token:${srv.tokenFile}"
    ++ lib.optional (srv.gamePasswordFile != null) "game-password:${srv.gamePasswordFile}"
    ++ lib.optional (srv.rcon.enable && srv.rcon.passwordFile != null) "rcon-password:${srv.rcon.passwordFile}"
    ++ lib.optional (srv.extraSettingsFile != null) "extra-settings:${srv.extraSettingsFile}";
in {
  description = "Factorio headless server (${name})";
  wantedBy = ["multi-user.target"];
  wants = ["network-online.target"];
  after =
    ["network-online.target"]
    ++ lib.optional (credentials != []) "sops-install-secrets.service";
  path = [
    pkgs.findutils
    pkgs.jq
  ];

  serviceConfig = {
    Type = "simple";
    User = "factorio";
    Group = "factorio";
    Restart = "on-failure";
    RestartSec = "5s";
    KillSignal = "SIGINT";
    TimeoutStopSec = "2min";
    StateDirectory = srv.stateDirName;
    StateDirectoryMode = "0770";
    RuntimeDirectory = runtimeName;
    RuntimeDirectoryMode = "0700";
    UMask = "0007";
    LoadCredential = credentials;

    ExecStartPre = let
      preStartScript = pkgs.replaceVars ../pre-start.sh {
        FACTORIO_BIN = lib.getExe srv.package;
        STATE_DIR = stateDir;
        RUNTIME_DIR = runtimeDir;
        SAVE_PATH = savePath;

        CONFIG_FILE = pkgs.writeText "factorio-${name}.conf" ''
          use-system-read-write-data-directories=true
          [path]
          read-data=${srv.package}/share/factorio/data
          write-data=${stateDir}
        '';

        MOD_DIR =
          if srv.mods == []
          then ""
          else "${pkgs.factorio-utils.mkModDirDrv srv.mods null}";
        MODS_DAT =
          if srv.modsDat == null
          then ""
          else "${srv.modsDat}";

        MOD_LIST_FILE =
          {
            mods =
              (
                {
                  "base" = true;
                  "elevated-rails" = srv.dlc.elevatedRails;
                  "quality" = srv.dlc.quality;
                  "space-age" = srv.dlc.spaceAge;
                }
                // srv.extraModList
              )
              |> lib.mapAttrsToList (modName: enabled: {
                name = modName;
                inherit enabled;
              });
          }
          |> builtins.toJSON
          |> pkgs.writeText "factorio-${name}-mod-list.json";

        BASE_SETTINGS_FILE =
          (
            {
              name = srv.gameName;
              inherit (srv) description tags username;
              max_players = srv.maxPlayers;
              visibility = {inherit (srv) public lan;};
              require_user_verification = srv.requireUserVerification;
              max_upload_in_kilobytes_per_second = 0;
              max_upload_slots = 5;
              minimum_latency_in_ticks = 0;
              ignore_player_limit_for_returning_players = false;
              allow_commands = srv.allowCommands;
              autosave_interval = srv.autosaveInterval;
              autosave_slots = srv.autosaveSlots;
              afk_autokick_interval = 0;
              auto_pause = srv.autoPause;
              only_admins_can_pause_the_game = true;
              autosave_only_on_server = true;
              non_blocking_saving = srv.nonBlockingSaving;
            }
            // srv.extraSettings
            |> lib.filterAttrsRecursive (_: v: v != null)
            |> builtins.toJSON
          )
          |> pkgs.writeText "factorio-${name}-server-settings.json";

        MAP_PRESET =
          if srv.mapPreset == null
          then ""
          else srv.mapPreset;
        MAP_GEN_SEED =
          if srv.mapGenSeed == null
          then ""
          else toString srv.mapGenSeed;
        MAP_GEN_SETTINGS =
          if srv.mapGenSettings == {}
          then ""
          else "${pkgs.writeText "factorio-${name}-map-gen-settings.json" (builtins.toJSON srv.mapGenSettings)}";
        MAP_SETTINGS =
          if srv.mapSettings == {}
          then ""
          else "${pkgs.writeText "factorio-${name}-map-settings.json" (builtins.toJSON srv.mapSettings)}";
      };
    in "${lib.getExe pkgs.bash} ${preStartScript}";

    ExecStart = let
      allAdmins = lib.unique (extraAdmins ++ srv.admins);
      writeList = suffix: items:
        pkgs.writeText "factorio-${name}-${suffix}.json" (builtins.toJSON items);
      startArgs =
        [
          (lib.getExe srv.package)
          "--config=${runtimeDir}/factorio.conf"
          "--port=${toString srv.port}"
          "--bind=${srv.bind}"
          "--server-settings=${runtimeDir}/server-settings.json"
          (
            if srv.loadLatestSave
            then "--start-server-load-latest"
            else "--start-server=${savePath}"
          )
        ]
        ++ lib.optional (allAdmins != []) "--server-adminlist=${writeList "admins" allAdmins}"
        ++ lib.optionals (srv.allowedPlayers != []) [
          "--server-whitelist=${writeList "whitelist" srv.allowedPlayers}"
          "--use-server-whitelist"
        ]
        ++ srv.extraArgs;
    in
      if !srv.rcon.enable
      then lib.escapeShellArgs startArgs
      else "${lib.getExe pkgs.bash} ${pkgs.replaceVars ../start.sh {
        TR_BIN = lib.getExe' pkgs.coreutils "tr";
        START_ARGS_FILE = pkgs.writeText "factorio-${name}-start-args" (lib.concatLines startArgs);
        RCON_BIND = "${srv.rcon.bind}:${toString srv.rcon.port}";
      }}";

    # Hardening
    NoNewPrivileges = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectProc = "invisible";
    ProcSubset = "pid";
    ProtectSystem = "strict";
    ProtectHome = true;
    ProtectControlGroups = true;
    ProtectKernelModules = true;
    ProtectKernelTunables = true;
    RestrictAddressFamilies = [
      "AF_UNIX"
      "AF_INET"
      "AF_INET6"
      "AF_NETLINK"
    ];
    RestrictRealtime = true;
    RestrictNamespaces = true;
    MemoryDenyWriteExecute = true;
  };
}
