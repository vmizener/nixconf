# Home-Manager XDG MIME and terminal-exec handler wiring (with NixOS bridging) for `common/handlers`.
{lib, ...}: let
  moduleName = "common/handlers";
  handlers = import ../_lib/handlers.nix {inherit lib;};
  categories = handlers.normalizeCategories (import ../_catalog.nix);
in {
  flake.homeModules.${moduleName} = {
    config,
    osConfig ? null,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    terminalDesktops = handlers.sortedDesktops cfg "terminal";
  in {
    mod =
      {
        meta.imported = [moduleName];
      }
      // lib.optionalAttrs (osConfig != null && osConfig.mod.meta.has moduleName) (let
        osCfg = osConfig.mod.${moduleName};
      in {
        ${moduleName} = {
          add =
            osCfg.add
            |> builtins.mapAttrs (
              _: entries:
                entries
                |> lib.filterAttrs (_: e: e.enable)
                |> builtins.mapAttrs (_: handlers.bridgeOsEntry)
            );
          inherit (osCfg) associations;
        };
      });

    assertions = handlers.mkAssertions {inherit categories cfg moduleName;};

    xdg = {
      mime.enable = true;
      mimeApps = {
        enable = true;
        associations.added = cfg.associations;
        defaultApplications = handlers.mkDefaultApplications categories cfg;
      };
      terminal-exec = lib.mkIf (!pkgs.stdenv.hostPlatform.isDarwin && terminalDesktops != []) {
        enable = true;
        settings.default = terminalDesktops;
      };
    };
  };
}
