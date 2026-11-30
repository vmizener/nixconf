# NixOS XDG MIME and terminal-exec handler wiring for `common/handlers`.
{lib, ...}: let
  moduleName = "common/handlers";
  handlers = import ../_lib/handlers.nix {inherit lib;};
  categories = handlers.normalizeCategories (import ../_catalog.nix);
in {
  flake.nixosModules.${moduleName} = {config, ...}: let
    cfg = config.mod.${moduleName};
    defaultApplications = handlers.mkDefaultApplications categories cfg;
    terminalDesktops = handlers.sortedDesktops cfg "terminal";
  in {
    mod.meta.imported = [moduleName];
    assertions = handlers.mkAssertions {inherit categories cfg moduleName;};

    xdg = {
      mime = lib.mkIf (cfg.associations != {} || defaultApplications != {}) {
        enable = true;
        addedAssociations = cfg.associations;
        defaultApplications = builtins.mapAttrs (_: lib.mkDefault) defaultApplications;
      };
      terminal-exec = lib.mkIf (terminalDesktops != []) {
        enable = true;
        settings.default = lib.mkDefault terminalDesktops;
      };
    };
  };
}
