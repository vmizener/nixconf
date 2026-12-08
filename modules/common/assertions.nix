/*
  common (assertions)

Runtime `mod.meta.*`, `site.meta.assertions`, Home-Manager module contracts
(`mod.meta.contracts`), and unimported-feature option assertions evaluated on
NixOS and Home-Manager builds.
*/
{
  lib,
  self,
  ...
} @ flake: let
  contractsLib = import ./_lib/contracts.nix {inherit lib;};
  siteAssertions = flake.config.site.meta.assertions;

  importedAssertions = modAttr: validModules: config:
    map (name: {
      assertion = validModules ? ${name};
      message = "mod.meta.imported contains '${name}', which is not an exported flake.${modAttr} module.";
    })
    config.mod.meta.imported;

  metaPathAssertions = {
    flakePath,
    nixconfPath,
  }:
    [
      {
        assertion = lib.hasPrefix "/" flakePath;
        message = "mod.meta.flakePath ('${flakePath}') must be an absolute path.";
      }
    ]
    ++ lib.optional (nixconfPath != null) {
      assertion = lib.hasPrefix "/" nixconfPath;
      message = "mod.meta.nixconfPath ('${nixconfPath}') must be an absolute path.";
    };

  collectExplicitPaths = viaCommonOptions: prefix: optSet:
    lib.concatLists (
      lib.mapAttrsToList (
        k: v: let
          path = prefix ++ [k];
          explicitDefs =
            if lib.isOption v
            then builtins.filter (d: !(lib.hasSuffix viaCommonOptions d.file)) v.definitionsWithLocations
            else [];
        in
          if lib.isOption v
          then lib.optional (explicitDefs != []) (lib.showOption path)
          else if builtins.isAttrs v
          then collectExplicitPaths viaCommonOptions path v
          else []
      )
      optSet
    );

  unimportedFeatAssertions = modAttr: config: modOptSet: let
    viaCommonOptions = ", via option ${lib.showOption ["flake" modAttr "common/options"]}";
  in
    modOptSet
    |> lib.filterAttrs (ns: _: lib.hasPrefix "feat/" ns && !(config.mod.meta.has ns))
    |> lib.mapAttrsToList (
      ns: subOpts: let
        definedPaths = collectExplicitPaths viaCommonOptions ["mod" ns] subOpts;
      in
        lib.optional (definedPaths != []) {
          assertion = false;
          message = "mod.\"${ns}\" options are defined (${lib.concatStringsSep ", " definedPaths}), but flake.${modAttr}.\"${ns}\" is not imported.";
        }
    )
    |> lib.concatLists;
in {
  flake.nixosModules."common" = {
    config,
    options,
    ...
  }: {
    config.assertions =
      siteAssertions
      ++ importedAssertions "nixosModules" self.nixosModules config
      ++ metaPathAssertions {
        inherit (config.mod.meta) flakePath nixconfPath;
      }
      ++ unimportedFeatAssertions "nixosModules" config options.mod;
  };

  flake.homeModules."common" = {
    config,
    options,
    osConfig ? null,
    ...
  }: let
    hmLocMap =
      lib.mapAttrs' (
        name: _:
          lib.nameValuePair (lib.showOption ["flake" "homeModules" name]) name
      )
      self.homeModules;
    hostSuffix =
      if osConfig != null
      then " on ${config.mod.meta.host} host '${osConfig.networking.hostName}'"
      else "";
    collected = contractsLib.collectContracts {
      contractsOpts = options.mod.meta.contracts;
      keyForFile = file: let
        parts = lib.splitString ", via option " file;
        viaOpt = lib.last parts;
      in
        if builtins.length parts > 1 && hmLocMap ? ${viaOpt}
        then hmLocMap.${viaOpt}
        else null;
    };
  in {
    config.assertions =
      lib.optionals (osConfig == null) siteAssertions
      ++ importedAssertions "homeModules" self.homeModules config
      ++ metaPathAssertions {
        inherit (config.mod.meta) flakePath nixconfPath;
      }
      ++ unimportedFeatAssertions "homeModules" config options.mod
      ++ builtins.deepSeq config.mod.meta.contracts (
        (
          collected.unattributed
          |> map (e: {
            assertion = false;
            message = "mod.meta.contracts.${e.field} must be set inside an exported flake.homeModules.<name> module (found in '${e.file}').";
          })
        )
        ++ (
          collected.byKey
          |> lib.mapAttrsToList (
            name: contract:
              (
                contractsLib.validateStatic {
                  inherit contract name self;
                  label = "flake.homeModules.\"${name}\"";
                }
                |> map (msg: {
                  assertion = false;
                  message = "${msg}.";
                })
              )
              ++ contractsLib.evaluateRuntime {
                inherit contract hostSuffix name osConfig self;
                currentHost = config.mod.meta.host;
                currentOsPlatform = contractsLib.osPlatformFor config.mod.meta.platform;
              }
          )
          |> lib.concatLists
        )
      );
  };
}
