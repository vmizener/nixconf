# Pure module and option contract check functions for `lint:modules`.
{lib}: let
  paths = import ./paths.nix {inherit lib;};
  inherit
    (paths)
    collectOptionDecls
    collectOptionDefs
    commonDir
    commonOptionsFile
    commonPrefix
    expectedModFor
    expectedSiteFor
    extractFeatModRefs
    featuresDir
    featuresPrefix
    hasPrivateSegment
    modulesDir
    repoPrefix
    siteDir
    siteMetaFile
    sitePrefix
    stripVia
    ;
in {
  # 1. Enforce top-level flake option namespaces (`options.site.*` under `modules/common/site/`).
  checkSiteNamespaces = {flake}: let
    allowedRepoFlakeTopOpts = ["flake" "perSystem" "site"];
    siteOpts = lib.filterAttrs (k: _: !(lib.hasPrefix "_" k)) (flake.options.site or {});
    siteDeclFiles = lib.unique (collectOptionDecls siteOpts);

    flakeTopOptionErrors =
      flake.options
      |> lib.filterAttrs (k: _: !(lib.hasPrefix "_" k) && !(builtins.elem k allowedRepoFlakeTopOpts))
      |> lib.mapAttrsToList (
        k: v: let
          repoDecls =
            lib.unique (collectOptionDecls {${k} = v;})
            |> builtins.filter (lib.hasPrefix repoPrefix);
        in
          lib.optional (repoDecls != [])
          "Unexpected top-level flake option 'options.${k}' (declared in ${lib.concatStringsSep ", " repoDecls}); use options.site.* under modules/common/site/ for flake-wide data and common/options for NixOS/HM options.mod.*"
      )
      |> lib.concatLists;

    nsErrors =
      siteOpts
      |> lib.mapAttrsToList (
        ns: subOpts: let
          declFiles = lib.unique (collectOptionDecls {${ns} = subOpts;});
        in
          if ns == "meta"
          then
            declFiles
            |> builtins.filter (f: f != siteMetaFile)
            |> map (f: "${f}: declares options under options.site.meta (only modules/common/site/default.nix may declare options.site.meta.*)")
          else
            declFiles
            |> lib.concatMap (
              file:
                if expectedSiteFor file == null
                then ["${file}: declares options under options.site.\"${ns}\" outside modules/common/site/"]
                else let
                  inherit (expectedSiteFor file) label expectedSite;
                in
                  lib.optional (expectedSite != ns)
                  "${label}: declares options under options.site.\"${ns}\" (expected options.site.\"${expectedSite}\")"
            )
      )
      |> lib.concatLists;

    declaredSiteNamespaces =
      siteDeclFiles
      |> map expectedSiteFor
      |> builtins.filter (info: info != null)
      |> map (info: info.expectedSite)
      |> lib.unique;

    siteFileErrors =
      lib.filesystem.listFilesRecursive siteDir
      |> map toString
      |> builtins.filter (f: lib.hasSuffix ".nix" f && !(hasPrivateSegment (lib.removePrefix sitePrefix f)))
      |> lib.concatMap (
        f: let
          inherit (expectedSiteFor f) label expectedSite;
        in
          lib.optional (lib.hasInfix "/" expectedSite)
          "${label}: nested site namespace '${expectedSite}' is disallowed; use modules/common/site/<name>.nix or <name>/default.nix"
          ++ lib.optional (!(builtins.elem expectedSite declaredSiteNamespaces))
          "${label}: does not declare any options under options.site.${expectedSite}"
      );

    siteSchemaErrors =
      flake.config.site.meta.assertions
      |> builtins.filter (a: !a.assertion)
      |> map (a: a.message);
  in
    flakeTopOptionErrors ++ nsErrors ++ siteFileErrors ++ siteSchemaErrors;

  # 2. Verify module export keys, `perSystem.packages` prefixes, and non-empty `common/options` blocks.
  checkModuleExports = {
    flake,
    nixdOpts,
    options,
  }: let
    nixosOptFiles = collectOptionDecls nixdOpts.nixos.options.mod;
    hmOptFiles = collectOptionDecls nixdOpts.home.options.mod;
    managedDefs =
      flake.options.flake.definitionsWithLocations
      |> builtins.filter (d: expectedModFor d.file != null)
      |> builtins.groupBy (d: d.file);

    checkOptionsPair = {
      expectedMod,
      exportsMod,
      file,
      label,
      modAttr,
      optFiles,
      targetKeys,
    }:
      lib.optional (exportsMod && builtins.elem "common/options" targetKeys && !(builtins.elem expectedMod targetKeys))
      "${label}: defines flake.${modAttr}.\"common/options\" without flake.${modAttr}.\"${expectedMod}\""
      ++ lib.optional (builtins.elem "common/options" targetKeys && !(builtins.elem file optFiles))
      "${label}: defines flake.${modAttr}.\"common/options\" without declaring any options under options.mod";

    fileExportErrors =
      managedDefs
      |> lib.mapAttrsToList (
        file: defs: let
          inherit (expectedModFor file) label expectedMod;
          nixosKeys = lib.unique (lib.concatMap (d: builtins.attrNames (d.value.nixosModules or {})) defs);
          hmKeys = lib.unique (lib.concatMap (d: builtins.attrNames (d.value.homeModules or {})) defs);
          allKeys = nixosKeys ++ hmKeys;
          allowedKeys = lib.unique [expectedMod "common/options"];
          exportsMod = expectedMod != "common/options" && builtins.elem expectedMod allKeys;
        in
          if file == siteMetaFile
          then [
            "${label}: owns options.site.meta.* and may not export flake.{nixosModules,homeModules} (exported: ${lib.concatStringsSep ", " (lib.unique allKeys)})"
          ]
          else
            (
              lib.unique allKeys
              |> builtins.filter (k: !(builtins.elem k allowedKeys))
              |> map (k: "${label}: exports unexpected module '${k}' (expected '${expectedMod}')")
            )
            ++ checkOptionsPair {
              inherit expectedMod exportsMod file label;
              modAttr = "nixosModules";
              optFiles = nixosOptFiles;
              targetKeys = nixosKeys;
            }
            ++ checkOptionsPair {
              inherit expectedMod exportsMod file label;
              modAttr = "homeModules";
              optFiles = hmOptFiles;
              targetKeys = hmKeys;
            }
      )
      |> lib.concatLists;

    packageExportErrors =
      options.packages.definitionsWithLocations
      |> lib.concatMap (
        d: let
          file = stripVia d.file;
          modInfo = expectedModFor file;
          loc =
            if modInfo != null
            then modInfo.label
            else file;
          keys = builtins.attrNames d.value;
        in
          if file == siteMetaFile && keys != []
          then [
            "${loc}: owns options.site.meta.* and may not export perSystem.packages (exported: ${lib.concatStringsSep ", " keys})"
          ]
          else
            keys
            |> builtins.filter (k: builtins.match "pkg:.+" k == null)
            |> map (k: "${loc}: exports unprefixed package '${k}' in perSystem.packages (expected 'pkg:<name>')")
      );
  in
    fileExportErrors ++ packageExportErrors;

  # 3. Verify `options.mod.*` keys match `meta`, `"common/<name>"`, or `"feat/<path>"`.
  checkModOptionNamespaces = {nixdOpts}: let
    checkOptNamespaces = kind: modOptSet:
      modOptSet
      |> lib.mapAttrsToList (
        ns: subOpts: let
          declFiles = lib.unique (collectOptionDecls {${ns} = subOpts;});
          checkDirPrefix = dirPrefix: dirName:
            declFiles
            |> lib.concatMap (
              file:
                if !(lib.hasPrefix dirPrefix file)
                then ["${file}: declares ${kind} options under options.mod.\"${ns}\" outside modules/${dirName}/"]
                else if file == siteMetaFile
                then ["${file}: declares ${kind} options under options.mod.\"${ns}\" (modules/common/site/default.nix may only declare options.site.meta.*)"]
                else let
                  inherit (expectedModFor file) label expectedMod;
                in
                  lib.optional (expectedMod != ns)
                  "${label}: declares ${kind} options under options.mod.\"${ns}\" (expected options.mod.\"${expectedMod}\")"
            );
        in
          if ns == "meta"
          then
            declFiles
            |> builtins.filter (f: f != commonOptionsFile)
            |> map (f: "${f}: declares ${kind} options under options.mod.meta (only modules/common/options.nix may declare options.mod.meta.*)")
          else if lib.hasPrefix "common/" ns
          then checkDirPrefix commonPrefix "common"
          else if lib.hasPrefix "feat/" ns
          then checkDirPrefix featuresPrefix "features"
          else [
            "Unexpected ${kind} option namespace options.mod.\"${ns}\" (declared in ${lib.concatStringsSep ", " declFiles}); expected options.mod.meta, options.mod.\"common/<name>\", or options.mod.\"feat/<path>\""
          ]
      )
      |> lib.concatLists;
  in
    checkOptNamespaces "NixOS" nixdOpts.nixos.options.mod
    ++ checkOptNamespaces "Home-Manager" nixdOpts.home.options.mod;

  # 4. Verify every exported `common`/`feat` module registers `mod.meta.imported`.
  checkModImported = {
    allHmEval,
    allNixosEval,
    self,
  }: let
    trackedModFilter = k: _: k == "common" || lib.hasPrefix "common/" k || lib.hasPrefix "feat/" k;
    trackedNixos = lib.filterAttrs trackedModFilter self.nixosModules;
    trackedHm = lib.filterAttrs trackedModFilter self.homeModules;

    checkTarget = kind: modAttrs: importedDefs: let
      registeredNames = lib.concatMap (d: d.value) importedDefs;
      missingErrors =
        builtins.attrNames modAttrs
        |> builtins.filter (k: !(builtins.elem k registeredNames))
        |> map (k: "${kind}.${k}: missing `mod.meta.imported = [\"${k}\"]`");
      mismatchErrors =
        importedDefs
        |> map (d: {
          file = stripVia d.file;
          values = d.value;
        })
        |> builtins.filter (d: expectedModFor d.file != null)
        |> lib.concatMap (
          d: let
            inherit (expectedModFor d.file) label expectedMod;
          in
            d.values
            |> builtins.filter (v: v != expectedMod)
            |> map (v: "${label}: sets mod.meta.imported to '${v}' (expected '${expectedMod}')")
        );
    in
      missingErrors ++ mismatchErrors;
  in
    checkTarget "nixosModules" trackedNixos allNixosEval.options.mod.meta.imported.definitionsWithLocations
    ++ checkTarget "homeModules" trackedHm allHmEval.options.mod.meta.imported.definitionsWithLocations;

  # 5. Verify `mod.meta.asserts` entries are internally consistent and have NixOS peers when required.
  checkMetaAsserts = {
    allHmEval,
    self,
  }:
    allHmEval.options.mod.meta.asserts.definitionsWithLocations
    |> builtins.filter (d: d.value != [] && expectedModFor (stripVia d.file) != null)
    |> lib.concatMap (d: let
      inherit (expectedModFor (stripVia d.file)) label expectedMod;
      vals = lib.unique d.value;
      featAsserts = builtins.filter (v: builtins.elem v ["pairedNixosFeat" "conflictsNixosFeat"]) vals;
    in
      (
        featAsserts
        |> builtins.filter (_: !(self.nixosModules ? ${expectedMod}))
        |> map (v: "${label}: sets mod.meta.asserts '${v}' without flake.nixosModules.\"${expectedMod}\"")
      )
      ++ lib.optional (builtins.elem "nixosOnly" vals && builtins.elem "standaloneOnly" vals)
      "${label}: sets contradictory mod.meta.asserts ('nixosOnly' and 'standaloneOnly')"
      ++ lib.optional (builtins.elem "pairedNixosFeat" vals && builtins.elem "conflictsNixosFeat" vals)
      "${label}: sets contradictory mod.meta.asserts ('pairedNixosFeat' and 'conflictsNixosFeat')"
      ++ (
        if builtins.elem "standaloneOnly" vals
        then map (v: "${label}: sets contradictory mod.meta.asserts ('standaloneOnly' with '${v}')") featAsserts
        else []
      ));

  # 6. Disallow cross-feature `mod."feat/*"` option definitions and references.
  checkCrossFeatRefs = {
    allHmEval,
    allNixosEval,
  }: let
    checkCrossFeatDefs = kind: modOptSet:
      modOptSet
      |> lib.filterAttrs (ns: _: lib.hasPrefix "feat/" ns)
      |> lib.mapAttrsToList (
        ns: subOpts:
          lib.unique (collectOptionDefs subOpts)
          |> builtins.filter (f: expectedModFor f != null)
          |> lib.concatMap (
            file: let
              inherit (expectedModFor file) label expectedMod;
            in
              lib.optional (expectedMod != ns)
              "${label}: defines ${kind} options under mod.\"${ns}\" (cross-feature mod option references are disallowed)"
          )
      )
      |> lib.concatLists;

    crossFeatRefErrors =
      (lib.filesystem.listFilesRecursive commonDir ++ lib.filesystem.listFilesRecursive featuresDir)
      |> map toString
      |> builtins.filter (lib.hasSuffix ".nix")
      |> lib.concatMap (
        file: let
          inherit (expectedModFor file) label expectedMod;
        in
          extractFeatModRefs (builtins.readFile file)
          |> builtins.filter (ref: ref != expectedMod)
          |> map (ref: "${label}: references mod.\"${ref}\" (cross-feature mod option references are disallowed)")
      );
  in
    checkCrossFeatDefs "NixOS" allNixosEval.options.mod
    ++ checkCrossFeatDefs "Home-Manager" allHmEval.options.mod
    ++ crossFeatRefErrors;

  # 7. Enforce that all `_lib/*.nix` files take strictly `{lib}:` and return an attrset of functions.
  checkLibContracts = _:
    lib.filesystem.listFilesRecursive modulesDir
    |> map toString
    |> builtins.filter (
      f:
        lib.hasSuffix ".nix" f
        && builtins.elem "_lib" (lib.splitString "/" (lib.removePrefix repoPrefix f))
    )
    |> lib.concatMap (
      file: let
        rel = lib.removePrefix repoPrefix file;
        val = import file;
      in
        if !(builtins.isFunction val)
        then ["${rel}: _lib/*.nix files must export a function taking `{lib}:`"]
        else if builtins.functionArgs val != {lib = false;}
        then ["${rel}: _lib/*.nix files must take strictly `{lib}:` (found args: ${lib.concatStringsSep ", " (builtins.attrNames (builtins.functionArgs val))})"]
        else if !(builtins.isAttrs (val {inherit lib;}))
        then ["${rel}: _lib/*.nix files must return an attrset of named functions"]
        else []
    );
}
