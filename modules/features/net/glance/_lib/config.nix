# Pure service discovery, Glance YAML settings assembly, and egress-target helpers for `feat/net/glance`.
{lib}: let
  toMonitorSite = item:
    {
      inherit (item) title url;
    }
    // lib.optionalAttrs (item.checkUrl != null && item.checkUrl != item.url) {
      check-url = item.checkUrl;
    }
    // lib.optionalAttrs (item.icon != null) {
      inherit (item) icon;
    }
    // lib.optionalAttrs (item.allowInsecure or false) {
      allow-insecure = true;
    }
    // lib.optionalAttrs (item.sameTab or false) {
      same-tab = true;
    };

  sanitizeForCheck = value:
    if builtins.isAttrs value
    then
      if value ? _secret && builtins.attrNames value == ["_secret"]
      then "dummy-secret"
      else builtins.mapAttrs (_: sanitizeForCheck) value
    else if builtins.isList value
    then map sanitizeForCheck value
    else value;
in {
  inherit sanitizeForCheck;

  collectDiscoveredEntries = {
    allowedDomains,
    currentHost,
    flakeNet,
    netCfg,
  }: let
    isIncluded = svc:
      svc.portal.show
      && svc.port != null
      && svc.redirectTo == null
      && svc.domain != null
      && (allowedDomains == [] || builtins.elem svc.domain allowedDomains);

    mkEntry = {
      name,
      svc,
      upstreamHost,
    }: let
      fqdn = flakeNet.lib.extractHostname (flakeNet.lib.qualifyService svc);
      pathSuffix = lib.optionalString (svc.rootRedirect != null) svc.rootRedirect;
      checkPath =
        if svc.portal.healthPath != null
        then svc.portal.healthPath
        else pathSuffix;
    in {
      inherit fqdn;
      title =
        if svc.portal.title != null
        then svc.portal.title
        else name;
      category =
        if svc.portal.category != null
        then svc.portal.category
        else "Services";
      url = "https://${fqdn}${pathSuffix}";
      checkUrl = "${svc.protocol}://${upstreamHost}:${toString svc.port}${checkPath}";
      inherit (svc.portal) icon;
      allowInsecure = svc.protocol == "https";
      sameTab = false;
      target = {
        address = upstreamHost;
        inherit (svc) port;
        proto = "tcp";
      };
    };

    hostEntries =
      flakeNet.hosts
      |> lib.mapAttrsToList (
        hostName: h: let
          upstreamHost =
            if hostName == currentHost
            then "127.0.0.1"
            else h.ipv4;
        in
          lib.optionals (upstreamHost != null) (
            h.services
            |> lib.filterAttrs (_: isIncluded)
            |> lib.mapAttrsToList (
              name: svc:
                mkEntry {
                  inherit name svc upstreamHost;
                }
            )
          )
      )
      |> lib.concatLists;

    localEntries =
      netCfg.services
      |> lib.filterAttrs (_: isIncluded)
      |> lib.mapAttrsToList (
        name: svc:
          mkEntry {
            inherit name svc;
            upstreamHost = "127.0.0.1";
          }
      );
  in
    (hostEntries ++ localEntries)
    |> builtins.sort (a: b: "${a.category}:${a.title}:${a.fqdn}" < "${b.category}:${b.title}:${b.fqdn}");

  buildSettings = {
    assetsDir,
    entries,
    extraPages,
    extraServices,
    extraSettings,
    extraWidgets,
    groupByCategory,
    hostName,
    includeClock,
    includeSearch,
    includeServerStats,
    listenAddress,
    port,
    searchEngine,
    title,
  }: let
    allItems = entries ++ extraServices;
    monitorWidgets =
      if allItems == []
      then []
      else if groupByCategory
      then
        builtins.groupBy (item: item.category) allItems
        |> lib.mapAttrsToList (
          category: items: {
            type = "monitor";
            title = category;
            sites = map toMonitorSite items;
          }
        )
      else [
        {
          type = "monitor";
          title = "Services";
          sites = map toMonitorSite allItems;
        }
      ];

    mainWidgets =
      lib.optional includeSearch {
        type = "search";
        search-engine = searchEngine;
        autofocus = true;
      }
      ++ monitorWidgets
      ++ extraWidgets;

    sideWidgets =
      lib.optional includeClock {
        type = "clock";
        hour-format = "24h";
      }
      ++ lib.optional includeServerStats {
        type = "server-stats";
        servers = [
          {
            type = "local";
            name = hostName;
          }
        ];
      };

    homeColumns =
      lib.optional (sideWidgets != []) {
        size = "small";
        widgets = sideWidgets;
      }
      ++ lib.optional (mainWidgets != []) {
        size = "full";
        widgets = mainWidgets;
      };

    baseSettings = {
      server =
        {
          host = listenAddress;
          inherit port;
        }
        // lib.optionalAttrs (assetsDir != null) {
          assets-path = toString assetsDir;
        };
      pages =
        lib.optional (homeColumns != []) {
          name = title;
          columns = homeColumns;
        }
        ++ extraPages;
    };
  in
    lib.recursiveUpdate baseSettings extraSettings;
}
