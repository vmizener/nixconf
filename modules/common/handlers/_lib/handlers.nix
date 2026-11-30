# Pure category normalization, sorting, XDG MIME, assertion, and NixOS-bridge helpers for `common/handlers`.
{lib}: let
  sortEntries = entries:
    entries
    |> builtins.attrValues
    |> builtins.filter (e: e.enable)
    |> builtins.sort (
      a: b: a.priority < b.priority || (a.priority == b.priority && a.id < b.id)
    );

  sortedDesktops = cfg: catName:
    cfg.add.${catName}
    |> sortEntries
    |> map (e: e.desktop)
    |> builtins.filter (d: d != null)
    |> lib.unique;
in {
  inherit sortEntries sortedDesktops;

  normalizeCategories = builtins.mapAttrs (
    _: {
      description,
      mimes ? [],
      actions ? {},
    }: {
      inherit description mimes;
      actions = builtins.mapAttrs (_: {description}: {inherit description;}) actions;
    }
  );

  mkDefaultApplications = categories: cfg:
    categories
    |> lib.mapAttrsToList (catName: cat: let
      desktops = sortedDesktops cfg catName;
    in
      lib.optionalAttrs (cat.mimes != [] && desktops != []) (
        lib.genAttrs cat.mimes (_: desktops)
      ))
    |> lib.zipAttrsWith (_: lib.flatten);

  mkAssertions = {
    categories,
    cfg,
    moduleName,
  }:
    categories
    |> lib.mapAttrsToList (
      catName: cat:
        cfg.add.${catName}
        |> lib.filterAttrs (_: entry: entry.enable)
        |> lib.mapAttrsToList (id: entry: let
          loc = "mod.\"${moduleName}\".add.${catName}.${id}";
          hasAction =
            cat.actions
            != {}
            && lib.any (a: a != null) (builtins.attrValues entry.actions);
        in [
          {
            assertion = cat.mimes == [] || entry.desktop != null;
            message = "${loc}: MIME-backed category '${catName}' requires `desktop` to be set.";
          }
          {
            assertion = cat.mimes != [] || entry.cmd != null || hasAction;
            message =
              if cat.actions == {}
              then "${loc}: action category '${catName}' requires `cmd` to be set."
              else "${loc}: category '${catName}' requires `cmd` or at least one entry in `actions` to be set.";
          }
        ])
    )
    |> lib.flatten;

  bridgeOsEntry = let
    mkOsDefault = lib.mkOverride 1100;
  in
    entry:
      {
        priority = mkOsDefault entry.priority;
        label = mkOsDefault entry.label;
        desktop = mkOsDefault entry.desktop;
        cmd = mkOsDefault entry.cmd;
      }
      // lib.optionalAttrs (entry ? actions) {
        actions =
          entry.actions
          |> lib.filterAttrs (_: a: a != null)
          |> builtins.mapAttrs (_: a: {
            label = mkOsDefault a.label;
            cmd = mkOsDefault a.cmd;
          });
      };
}
