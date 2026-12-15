/*
  feat/desktop/manager/niri

Enables the Niri Wayland compositor and desktop environment.

Exposes:

- flake.homeModules."feat/desktop/manager/niri":
  - Configures Niri wayland compositor and startup applications.

- flake.nixosModules."feat/desktop/manager/niri":
  - Enables Niri wayland session and XDG desktop portals.
*/
{
  inputs,
  lib,
  ...
}: let
  moduleName = "feat/desktop/manager/niri";

  # Overrides niri-portals.conf from configPackages so FileChooser uses GTK
  # instead of xdg-desktop-portal-gnome (which requires Nautilus), and wires
  # the active `common/keyring` Secret portal backend when present.
  mkNiriPortalConfig = secretPortal:
    {
      default = lib.mkDefault ["gnome" "gtk"];
      "org.freedesktop.impl.portal.Access" = lib.mkDefault "gtk";
      "org.freedesktop.impl.portal.FileChooser" = lib.mkDefault "gtk";
      "org.freedesktop.impl.portal.Notification" = lib.mkDefault "gtk";
    }
    // lib.optionalAttrs (secretPortal != null) {
      "org.freedesktop.impl.portal.Secret" = lib.mkDefault secretPortal;
    };
in {
  flake.homeModules."common/options" = {...}: {
    options.mod.${moduleName} = {
      extraConfig = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Any additional config entries to add";
      };
    };
  };
  flake.homeModules.${moduleName} = {
    config,
    lib,
    pkgs,
    specialArgs,
    ...
  }: let
    cfg = config.mod.${moduleName};

    isNixOs = (specialArgs.osConfig or null) != null;
    useFlakeNiri = !isNixOs;
    inherit (config.mod.meta) isVm;

    handlers = config.mod."common/handlers".get;
    getAction = handler: act:
      if handler != null
      then handler.actions.${act}
      else null;
    mkBind = key: title: handler:
      lib.optional (handler != null && handler.cmd != null) (
        let
          args = lib.concatMapStringsSep " " builtins.toJSON handler.cmd;
        in
          "    " + ''${key} hotkey-overlay-title="${title} (${handler.label})" repeat=false { spawn ${args}; }''
      );
    dynamicBinds =
      [
        (mkBind "Mod+Return" "Open Terminal" handlers.terminal)
        (mkBind "Mod+D" "Open Launcher" handlers.launcher)
        (mkBind "Mod+M" "Open Menu" handlers.menu)
        (mkBind "Mod+P" "Open Clipboard" handlers.clipboard)
        (mkBind "Mod+E" "Dismiss Notifications" (getAction handlers.notifier "dismiss"))
        (mkBind "Mod+Shift+E" "Restore Notification" (getAction handlers.notifier "restore"))
        (mkBind "Mod+Shift+P" "Open Power Menu" handlers.powerMenu)
      ]
      |> lib.flatten
      |> lib.concatStringsSep "\n";

    generatedKdl = pkgs.replaceVars ./generated.kdl {
      XWAYLAND_SATELLITE = lib.getExe pkgs.xwayland-satellite-unstable;
      VM_INPUT = lib.optionalString isVm (lib.removeSuffix "\n" ''
        input {
            mod-key "Alt"
            mod-key-nested "Mod5"
        }
      '');
      BINDS = dynamicBinds;
    };
  in {
    imports = lib.optional useFlakeNiri inputs.niri.homeModules.niri;
    config = lib.mkMerge [
      (lib.optionalAttrs useFlakeNiri {
        nixpkgs.overlays = [inputs.niri.overlays.niri];
        home.packages = [pkgs.xwayland-satellite-unstable];
        targets.genericLinux.nixGL.packages = lib.mkDefault inputs.nixgl.packages;
        programs.niri = {
          enable = true;
          package = config.lib.nixGL.wrap pkgs.niri-unstable;
        };
        xdg = {
          # niri-flake's HM module doesn't install systemd user units (required by `niri-session`);
          # use `share/` over `lib/` so `ExecStart` uses the nixGL-wrapped binary.
          dataFile = {
            "systemd/user/niri.service".source = "${config.programs.niri.package}/share/systemd/user/niri.service";
            "systemd/user/niri-shutdown.target".source = "${config.programs.niri.package}/share/systemd/user/niri-shutdown.target";
          };
          # Standalone HM leaves portals disabled unless explicitly enabled (NixOS enables via niri-flake).
          portal = {
            enable = lib.mkDefault true;
            extraPortals = [pkgs.xdg-desktop-portal-gtk];
            config.niri = mkNiriPortalConfig config.mod."common/keyring".xdgPortal;
            xdgOpenUsePortal = lib.mkDefault true;
          };
        };
      })
      {
        mod.meta = {
          imported = [moduleName];
          contracts = {
            platforms = ["linux"];
            pairedOn = ["nixos"];
          };
        };
        xdg.configFile = {
          "niri/config.kdl".source = config.mod.meta.link ./config.kdl;
          "niri/local.kdl".source = pkgs.writeText "local.kdl" cfg.extraConfig;
          "niri/generated.kdl".source = generatedKdl;
        };
        home.packages = [pkgs.brightnessctl];
        home.sessionVariables.NIXOS_OZONE_WL = lib.mkIf isNixOs "1";
      }
    ];
  };

  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    keyring = config.mod."common/keyring";
  in {
    imports = [inputs.niri.nixosModules.niri];
    config = {
      mod.meta.imported = [moduleName];
      nixpkgs.overlays = [inputs.niri.overlays.niri];
      programs.niri = {
        enable = true;
        package = pkgs.niri-unstable;
      };
      # Prevent niri-flake from implicitly enabling gnome-keyring unless selected via common/keyring
      services.gnome.gnome-keyring.enable = lib.mkIf (keyring.provider != "gnome-keyring") (lib.mkForce false);
      xdg.portal = {
        extraPortals = [pkgs.xdg-desktop-portal-gtk];
        config.niri = mkNiriPortalConfig keyring.xdgPortal;
      };
      environment = {
        sessionVariables.NIXOS_OZONE_WL = "1";
        systemPackages = with pkgs; [xwayland-satellite-unstable];
      };
    };
  };
}
