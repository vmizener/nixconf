/*
  feat/media/services/music-assistant

Configures the Music Assistant server on NixOS with `common/site/net` port
tracking and optional local reverse-proxy registration, zone-scoped
`common/firewall` ingress for streaming/Sendspin/provider ports, read-only
local media directory mounts, and `NFTSet` egress sandboxing.

Exposes:

- flake.nixosModules."common/options" (options.mod."feat/media/services/music-assistant")
- flake.nixosModules."feat/media/services/music-assistant"
*/
{lib, ...} @ flake: let
  moduleName = "feat/media/services/music-assistant";
  flakeNet = flake.config.site.net;
  providerCatalog = import ./_catalog.nix;
in {
  flake.nixosModules."common/options" = {config, ...}: {
    options.mod.${moduleName} = {
      domainTag = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = "dev";
        description = "Select the unique domain in `site.net.domains` carrying this tag when auto-registering on a local reverse proxy.";
      };
      domain = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default =
          if config.mod.${moduleName}.domainTag != null
          then flakeNet.lib.resolveTag config.mod.${moduleName}.domainTag
          else null;
        defaultText = lib.literalExpression ''
          if config.mod."${moduleName}".domainTag != null
          then site.net.lib.resolveTag config.mod."${moduleName}".domainTag
          else null
        '';
        description = "Target domain key in `site.net.domains` hosting Music Assistant (`<subdomain>.<domain>`) when auto-registered locally.";
      };
      subdomain = lib.mkOption {
        type = lib.types.str;
        default = "music";
        description = "Subdomain label under `domain` where Music Assistant is served when auto-registered locally.";
      };
      access = lib.mkOption {
        type = lib.types.enum ["lan" "public"];
        default = "lan";
        description = "Client reachability policy when auto-registering Music Assistant on a local reverse proxy.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 8095;
        description = "TCP port Music Assistant's web UI, API, and WebSocket server listens on.";
      };
      streamPort = lib.mkOption {
        type = lib.types.port;
        default = 8097;
        description = "TCP port Music Assistant's raw audio stream server listens on.";
      };
      sendspinPort = lib.mkOption {
        type = lib.types.port;
        default = 8927;
        description = "TCP port Music Assistant's built-in Sendspin server listens on.";
      };
      providers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        apply = lib.unique;
        example = [
          "filesystem_local"
          "opensubsonic"
        ];
        description = "Additional Music Assistant provider names passed to `services.music-assistant.providers` (built-in providers such as `sendspin` are always included by nixpkgs).";
      };
      mediaDirs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        apply = lib.unique;
        example = ["/srv/music"];
        description = "Absolute host directories mounted read-only into `music-assistant.service` (`BindReadOnlyPaths`) so local libraries remain accessible under `DynamicUser` and `ProtectHome`.";
      };
      createMediaDirs = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to ensure `mediaDirs` exist via `systemd.tmpfiles.rules` without modifying permissions of existing directories.";
      };
      environmentFiles = lib.mkOption {
        type = lib.types.listOf lib.types.path;
        default = [];
        description = "Optional runtime `systemd.exec(5)` environment files passed to `music-assistant.service` (e.g. `sops.templates` providing `MASS_APP_VAR_*` or `MASS_APP_VARS_FILE`).";
      };
      extraOptions = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = [
          "--log-level"
          "DEBUG"
        ];
        description = "Additional CLI flags appended after `--config /var/lib/music-assistant` in `services.music-assistant.extraOptions`.";
      };
      openLanFirewall = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to open Music Assistant's stream, Sendspin, and enabled provider ports to `lan` and `vpn` zones via `common/firewall`.";
      };
      openWebFirewall = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to also open the web UI/API port (`port`) directly to `lan` and `vpn` zones (normally unneeded when fronted by a reverse proxy).";
      };
      egressSandbox = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Restrict outbound connections from `music-assistant.service` via kernel `nftables` UID filtering.";
        };
        allowPrivate = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether to allow outbound connections to private/LAN ranges (enable when connecting to LAN players such as Chromecast, AirPlay, Sonos, DLNA, or LAN shares).";
        };
        internet = lib.mkOption {
          type = lib.types.enum ["none" "restricted" "full"];
          default = "restricted";
          description = ''
            Outbound public internet policy for `music-assistant.service`:
            - `"none"`: Block all public internet access (offline local library only).
            - `"restricted"`: Allow only `publicPorts.{tcp,udp}` to public destinations (defaults to HTTPS `443/tcp` and HTTP `80/tcp` for metadata and streaming providers).
            - `"full"`: Allow unrestricted public internet egress (useful for arbitrary internet radio stream ports).
          '';
        };
        publicPorts = {
          tcp = lib.mkOption {
            type = lib.types.listOf lib.types.port;
            default = [
              80
              443
            ];
            apply = lib.unique;
            description = "Outbound public TCP ports allowed when `internet = \"restricted\"`.";
          };
          udp = lib.mkOption {
            type = lib.types.listOf lib.types.port;
            default = [];
            apply = lib.unique;
            description = "Outbound public UDP ports allowed when `internet = \"restricted\"`.";
          };
        };
        extraAllowedTargets = lib.mkOption {
          default = [];
          description = "Additional outbound IP/localhost endpoints `music-assistant.service` may connect to.";
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                address = lib.mkOption {
                  type = lib.types.str;
                  example = "192.168.86.25";
                  description = "Destination IPv4/IPv6 literal, CIDR, or `localhost`.";
                };
                port = lib.mkOption {
                  type = lib.types.nullOr lib.types.port;
                  default = null;
                  description = "Optional destination port (`null` allows any port on `address` for `proto`).";
                };
                proto = lib.mkOption {
                  type = lib.types.enum ["tcp" "udp"];
                  default = "tcp";
                  description = "Transport protocol.";
                };
              };
            }
          );
        };
      };
    };
  };

  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    netCfg = config.mod."common/site/net";
    providerPorts = field:
      lib.concatMap (p: (providerCatalog.${p} or {}).${field} or []) cfg.providers;
  in {
    assertions =
      lib.optionals (config.networking.hostName == flakeNet.proxyHost || netCfg.proxy.available) (
        flakeNet.lib.domainAssertions {
          inherit (cfg) domain domainTag;
          optionPrefix = "mod.\"${moduleName}\"";
        }
      )
      ++ map (dir: {
        assertion = lib.hasPrefix "/" dir;
        message = "mod.\"${moduleName}\".mediaDirs: path '${dir}' must be an absolute path.";
      })
      cfg.mediaDirs;

    mod = {
      meta.imported = [moduleName];
      "common/site/net" = {
        ports.music-assistant = {
          tcp =
            [
              cfg.port
              cfg.streamPort
              cfg.sendspinPort
            ]
            ++ providerPorts "tcp";
          udp = providerPorts "udp";
        };
        services =
          lib.optionalAttrs (flakeNet.lib.canAutoRegisterService {
            currentHost = config.networking.hostName;
            inherit (cfg) domain;
            fqdn =
              if cfg.domain != null
              then flakeNet.lib.qualifyKeyFor cfg.domain cfg.subdomain
              else null;
            hasLocalProxy = netCfg.proxy.available;
          }) {
            music-assistant = {
              inherit (cfg) access domain port subdomain;
              auth = "none";
              portal = {
                title = "Music Assistant";
                description = "Music server & streaming";
                category = "Media";
                icon = "sh:music-assistant";
              };
            };
          };
      };
      "common/firewall" = {
        ingress.music-assistant = {
          enable = cfg.openLanFirewall || cfg.openWebFirewall;
          zones = ["lan" "vpn"];
          tcp =
            lib.optional cfg.openWebFirewall cfg.port
            ++ lib.optionals cfg.openLanFirewall (
              [
                cfg.streamPort
                cfg.sendspinPort
              ]
              ++ providerPorts "tcp"
            );
          udp = lib.optionals cfg.openLanFirewall (providerPorts "udp");
          tcpRanges = lib.optionals cfg.openLanFirewall (providerPorts "tcpRanges");
          udpRanges = lib.optionals cfg.openLanFirewall (providerPorts "udpRanges");
        };
        egress.music-assistant = {
          enable = cfg.egressSandbox.enable;
          required = true;
          allowDns = cfg.egressSandbox.internet != "none";
          inherit (cfg.egressSandbox) allowPrivate internet;
          publicPorts = lib.optionalAttrs (cfg.egressSandbox.internet == "restricted") cfg.egressSandbox.publicPorts;
          allowedTargets =
            lib.optionals (cfg.egressSandbox.internet != "none" && !cfg.egressSandbox.allowPrivate) (
              (
                config.networking.nameservers
                |> map (ns: builtins.head (lib.splitString "#" ns))
                |> builtins.filter (ns: !(builtins.elem ns ["127.0.0.1" "::1" "localhost"]))
              )
              ++ lib.optional netCfg.vpn.available "100.100.100.100"
              |> lib.unique
              |> lib.concatMap (
                address: [
                  {
                    inherit address;
                    port = 53;
                    proto = "udp";
                  }
                  {
                    inherit address;
                    port = 53;
                    proto = "tcp";
                  }
                ]
              )
            )
            ++ cfg.egressSandbox.extraAllowedTargets;
        };
      };
    };

    services.music-assistant = {
      enable = true;
      openFirewall = false;
      inherit (cfg) providers;
      extraOptions =
        [
          "--config"
          "/var/lib/music-assistant"
        ]
        ++ cfg.extraOptions;
    };

    systemd = {
      tmpfiles.rules = lib.mkIf (cfg.createMediaDirs && cfg.mediaDirs != []) (
        map (dir: "d ${dir} - - - -") cfg.mediaDirs
      );
      services.music-assistant.serviceConfig = {
        BindReadOnlyPaths = lib.mkIf (cfg.mediaDirs != []) cfg.mediaDirs;
        EnvironmentFile = lib.mkIf (cfg.environmentFiles != []) cfg.environmentFiles;
      };
    };
  };
}
