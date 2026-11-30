/*
  feat/gaming/factorio

Declarative headless Factorio (Space Age) dedicated server manager
supporting multiple server instances per NixOS host.

Note: Wube's free `factorio-headless` package already ships the built-in
`space-age`, `elevated-rails`, and `quality` expansion data—no Factorio account
credentials are required at Nix build time. Credentials (`username` + `tokenFile`)
are only required at runtime when publishing to the public Factorio server browser
(`public = true`), and are injected via systemd `LoadCredential` so secrets never
enter `/nix/store`.

Example host configuration:

  sops.secrets = {
    "factorio/token" = {};
    "factorio/game_password" = {};
  };

  mod."feat/gaming/factorio" = {
    username = "my-factorio-user";
    tokenFile = config.sops.secrets."factorio/token".path;
    extraAdmins = ["my-factorio-user"];

    servers.my-server = {
      port = 34197;
      gameName = "My Server";
      description = "Factorio: Space Age dedicated server";
      public = true;
      gamePasswordFile = config.sops.secrets."factorio/game_password".path;
      mapPreset = "rail-world";
      mapGenSettings = {
        starting_area = 1.5;
      };
    };
  };

Exposes:

- flake.nixosModules."feat/gaming/factorio":
*/
{lib, ...}: let
  moduleName = "feat/gaming/factorio";
in {
  flake.nixosModules."common/options" = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
  in {
    options.mod.${moduleName} = {
      package = lib.mkOption {
        type = lib.types.package;
        default = pkgs.factorio-headless;
        defaultText = lib.literalExpression "pkgs.factorio-headless";
        description = "Default Factorio headless server package (`pkgs.factorio-headless` or `pkgs.factorio-headless-experimental`).";
      };
      openFirewall = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether enabled servers open their UDP `port` in the firewall by default.";
      };
      extraAdmins = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Admin player usernames applied across every Factorio server on this host.";
      };
      username = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Default factorio.com account username shared across public servers on this host.";
      };
      tokenFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Default Factorio service token file shared across public servers (e.g. `config.sops.secrets.\"factorio/token\".path`).";
      };
      gamePasswordFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Default join password file shared across servers unless overridden per server.";
      };
      rconPasswordFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Default RCON password file shared across RCON-enabled servers unless overridden per server.";
      };
      servers = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            (import ./_lib/server-options.nix {inherit lib;}).mkServerSubmodule {
              inherit cfg moduleName;
            }
          )
        );
        default = {};
        description = "Attribute set of headless Factorio server instances (`factorio-<name>.service`).";
      };
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    enabledServers = lib.filterAttrs (_: srv: srv.enable) cfg.servers;
  in {
    mod = {
      meta.imported = [moduleName];
      "common/site/net".ports =
        lib.mapAttrs' (
          name: srv:
            lib.nameValuePair "factorio-${name}" {
              udp = [srv.port];
              tcp = lib.optional srv.rcon.enable srv.rcon.port;
            }
        )
        enabledServers;
    };

    assertions = let
      serverItems = lib.mapAttrsToList (name: srv: {inherit name srv;}) enabledServers;
      mkCollisionAssertions = keyFn: fmtMsg: items:
        builtins.groupBy keyFn items
        |> lib.filterAttrs (_: group: builtins.length group > 1)
        |> lib.mapAttrsToList (key: entries: {
          assertion = false;
          message = fmtMsg key (lib.concatMapStringsSep ", " (e: e.name) entries);
        });
    in
      (lib.concatMap (
          {
            name,
            srv,
          }: [
            {
              assertion = builtins.match "^[a-zA-Z0-9_-]+$" name != null;
              message = "mod.\"${moduleName}\".servers: invalid server name '${name}' (use alphanumeric, '_', or '-').";
            }
            {
              assertion = builtins.match "^[a-zA-Z0-9_-]+(/[a-zA-Z0-9_-]+)*$" srv.stateDirName != null;
              message = "mod.\"${moduleName}\".servers.${name}.stateDirName '${srv.stateDirName}' must be a clean relative path under /var/lib.";
            }
            {
              assertion = !srv.dlc.spaceAge || (srv.dlc.elevatedRails && srv.dlc.quality);
              message = "mod.\"${moduleName}\".servers.${name}: Factorio 'space-age' requires both `dlc.elevatedRails` and `dlc.quality` to be enabled.";
            }
            {
              assertion = !srv.public || (srv.username != null && srv.tokenFile != null) || srv.extraSettingsFile != null;
              message = "mod.\"${moduleName}\".servers.${name}: `public = true` requires `username` + `tokenFile` (or `extraSettingsFile`) for Factorio matching server authentication.";
            }
            {
              assertion = !srv.rcon.enable || srv.rcon.passwordFile != null;
              message = "mod.\"${moduleName}\".servers.${name}: `rcon.enable = true` requires `rcon.passwordFile` (or top-level `rconPasswordFile`).";
            }
          ]
        )
        serverItems)
      ++ mkCollisionAssertions (e: toString e.srv.port) (
        port: names: "mod.\"${moduleName}\".servers: UDP port ${port} is assigned to multiple enabled servers: ${names}"
      )
      serverItems
      ++ mkCollisionAssertions (e: toString e.srv.rcon.port) (
        port: names: "mod.\"${moduleName}\".servers: RCON TCP port ${port} is assigned to multiple enabled servers: ${names}"
      ) (builtins.filter (e: e.srv.rcon.enable) serverItems)
      ++ mkCollisionAssertions (e: e.srv.stateDirName) (
        dir: names: "mod.\"${moduleName}\".servers: stateDirName '${dir}' is shared by multiple enabled servers: ${names}"
      )
      serverItems;

    users = lib.mkIf (enabledServers != {}) {
      groups.factorio = {};
      users.factorio = {
        isSystemUser = true;
        group = "factorio";
        home = "/var/lib/factorio";
        description = "Factorio headless server user";
      };
    };

    systemd.services =
      lib.mapAttrs' (
        name: srv:
          lib.nameValuePair "factorio-${name}" (import ./_builders/server-service.nix {
            inherit (cfg) extraAdmins;
            inherit lib name pkgs srv;
          })
      )
      enabledServers;

    networking.firewall = lib.mkIf (enabledServers != {}) {
      allowedUDPPorts =
        builtins.attrValues enabledServers
        |> builtins.filter (srv: srv.openFirewall)
        |> map (srv: srv.port);
      allowedTCPPorts =
        builtins.attrValues enabledServers
        |> builtins.filter (srv: srv.rcon.enable && srv.rcon.openFirewall)
        |> map (srv: srv.rcon.port);
    };
  };
}
