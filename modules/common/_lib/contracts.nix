# Pure contract aggregation, static validation, and runtime evaluation helpers for `mod.meta.contracts`.
{lib}: let
  allPlatforms = ["linux"];
  allHosts = ["nixos" "home"];
  osHosts = ["nixos"];
  contractFields = ["platforms" "hosts" "pairedOn" "conflictsOn"];

  hostPlatforms = {
    nixos = ["linux"];
    home = ["linux"];
  };

  peerModulesAttrForHost = {
    nixos = "nixosModules";
  };

  intersectDefs = fallback: defs:
    if defs == []
    then fallback
    else
      lib.foldl'
      (acc: val: lib.intersectLists acc (lib.unique val))
      (lib.unique (builtins.head defs))
      (builtins.tail defs);

  fmtList = xs: "[${lib.concatStringsSep ", " xs}]";
in {
  inherit
    allHosts
    allPlatforms
    contractFields
    hostPlatforms
    osHosts
    peerModulesAttrForHost
    ;

  osPlatformFor = platform:
    if platform == "nixos"
    then "linux"
    else platform;

  # Aggregate per-module contracts from `options.mod.meta.contracts.<field>.definitionsWithLocations`.
  # `keyForFile` maps each definition's `file` string to a module key string (or `null` if unattributed).
  collectContracts = {
    contractsOpts,
    keyForFile,
  }: let
    rawEntries =
      contractFields
      |> lib.concatMap (
        field:
          contractsOpts.${field}.definitionsWithLocations
          |> map (d: {
            inherit field;
            inherit (d) file value;
            key = keyForFile d.file;
          })
      );

    unattributed = builtins.filter (e: e.key == null) rawEntries;

    byKey =
      rawEntries
      |> builtins.filter (e: e.key != null)
      |> builtins.groupBy (e: e.key)
      |> lib.mapAttrs (
        _: entries: let
          defsFor = field:
            entries
            |> builtins.filter (e: e.field == field)
            |> map (e: e.value);
          platformDefs = defsFor "platforms";
          hostDefs = defsFor "hosts";
        in {
          platforms = intersectDefs allPlatforms platformDefs;
          hosts = intersectDefs allHosts hostDefs;
          pairedOn = lib.unique (lib.concatLists (defsFor "pairedOn"));
          conflictsOn = lib.unique (lib.concatLists (defsFor "conflictsOn"));
          explicitPlatforms = platformDefs != [];
          explicitHosts = hostDefs != [];
        }
      );
  in {
    inherit byKey unattributed;
  };

  # Statically validate a single module's aggregated contract for contradictions and missing peer modules.
  validateStatic = {
    contract,
    label,
    name,
    self,
  }: let
    emptyErrors =
      lib.optional (contract.platforms == [])
      "${label}: mod.meta.contracts.platforms cannot be empty"
      ++ lib.optional (contract.hosts == [])
      "${label}: mod.meta.contracts.hosts cannot be empty";

    hostPlatformErrors =
      if contract.platforms == [] || contract.hosts == []
      then []
      else let
        incompatibleHosts = builtins.filter (h: lib.intersectLists hostPlatforms.${h} contract.platforms == []) contract.hosts;
      in
        if builtins.length incompatibleHosts == builtins.length contract.hosts
        then [
          "${label}: contradictory mod.meta.contracts (platforms ${fmtList contract.platforms} and hosts ${fmtList contract.hosts} have no valid combination)"
        ]
        else if contract.explicitHosts
        then
          map
          (h: "${label}: contradictory mod.meta.contracts (host '${h}' is incompatible with platforms ${fmtList contract.platforms})")
          incompatibleHosts
        else [];

    overlapErrors =
      lib.intersectLists contract.pairedOn contract.conflictsOn
      |> map (h: "${label}: contradictory mod.meta.contracts ('pairedOn' and 'conflictsOn' both include '${h}')");

    checkPeerField = field:
      contract.${field}
      |> lib.concatMap (h: let
        peerAttr = peerModulesAttrForHost.${h};
      in
        lib.optional (!((self.${peerAttr} or {}) ? ${name}))
        "${label}: mod.meta.contracts.${field} includes '${h}', but flake.${peerAttr}.\"${name}\" does not exist"
        ++ lib.optional (contract.hosts != [] && !(builtins.elem h contract.hosts))
        "${label}: contradictory mod.meta.contracts (${field} includes '${h}', which is excluded by hosts ${fmtList contract.hosts})"
        ++ lib.optional (contract.platforms != [] && lib.intersectLists hostPlatforms.${h} contract.platforms == [])
        "${label}: contradictory mod.meta.contracts (${field} includes '${h}', which is incompatible with platforms ${fmtList contract.platforms})");
  in
    emptyErrors
    ++ hostPlatformErrors
    ++ overlapErrors
    ++ checkPeerField "pairedOn"
    ++ checkPeerField "conflictsOn";

  # Produce runtime Home-Manager `assertions` for a single module's aggregated contract.
  evaluateRuntime = {
    contract,
    currentHost,
    currentOsPlatform,
    hostSuffix,
    name,
    osConfig,
    self,
  }: let
    platformAssert = lib.optional (contract.platforms != []) {
      assertion = builtins.elem currentOsPlatform contract.platforms;
      message = "flake.homeModules.\"${name}\" is only supported on platforms ${fmtList contract.platforms} (current platform: '${currentOsPlatform}'${hostSuffix}).";
    };

    hostAssert = lib.optional (contract.hosts != []) {
      assertion = builtins.elem currentHost contract.hosts;
      message = "flake.homeModules.\"${name}\" is only supported on hosts ${fmtList contract.hosts} (current host: '${currentHost}'${hostSuffix}).";
    };

    pairedAsserts =
      contract.pairedOn
      |> lib.concatMap (h: let
        peerAttr = peerModulesAttrForHost.${h};
      in
        lib.optional ((self.${peerAttr} or {}) ? ${name}) {
          assertion = currentHost != h || (osConfig != null && osConfig.mod.meta.has name);
          message = "flake.homeModules.\"${name}\" expects paired flake.${peerAttr}.\"${name}\" to be imported${hostSuffix}.";
        });

    conflictsAsserts =
      contract.conflictsOn
      |> lib.concatMap (h: let
        peerAttr = peerModulesAttrForHost.${h};
      in
        lib.optional ((self.${peerAttr} or {}) ? ${name}) {
          assertion = currentHost != h || osConfig == null || !(osConfig.mod.meta.has name);
          message = "flake.homeModules.\"${name}\" conflicts with flake.${peerAttr}.\"${name}\" and cannot both be imported${hostSuffix}.";
        });
  in
    platformAssert ++ hostAssert ++ pairedAsserts ++ conflictsAsserts;
}
