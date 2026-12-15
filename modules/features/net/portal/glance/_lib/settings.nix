# Pure Glance YAML settings assembly and config-check sanitization for `feat/net/portal/glance`.
{lib}: {
  sanitizeForCheck = let
    sanitize = value:
      if builtins.isAttrs value
      then
        if value ? _secret && builtins.attrNames value == ["_secret"]
        then "dummy-secret"
        else builtins.mapAttrs (_: sanitize) value
      else if builtins.isList value
      then map sanitize value
      else value;
  in
    sanitize;

  buildSettings = {
    assetsDir,
    dnsBlocker,
    entries,
    extraPages,
    extraServers,
    extraServices,
    extraSettings,
    extraWidgets,
    groupByCategory,
    hostName,
    includeClock,
    includeDnsStats,
    includeSearch,
    includeServerStats,
    listenAddress,
    port,
    prometheus,
    remoteServers,
    searchEngine,
    tailnetWidget,
    title,
  }: let
    allItems = entries ++ extraServices;

    findUrl = key: let
      matches = builtins.filter (e: (e.serviceKey or null) == key) entries;
    in
      if matches == []
      then null
      else (builtins.head matches).url;

    mainWidgets =
      lib.optional includeSearch {
        type = "search";
        search-engine = searchEngine;
        autofocus = true;
      }
      ++ (
        if allItems == []
        then []
        else
          (
            if groupByCategory
            then builtins.groupBy (item: item.category) allItems
            else {Services = allItems;}
          )
          |> lib.mapAttrsToList (
            category: items: {
              type = "monitor";
              title = category;
              sites =
                map (
                  item:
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
                    }
                )
                items;
            }
          )
      )
      ++ lib.optional (includeDnsStats && dnsBlocker.available && dnsBlocker.kind == "blocky") (let
        hasPrometheus = prometheus.available && prometheus.url != null;
        grafanaUrl = findUrl "grafana";
      in
        {
          type = "custom-api";
          title = "DNS Blocking";
          cache = "1m";
          url = "http://${dnsBlocker.address}:${toString dnsBlocker.port}/api/blocking/status";
          template = builtins.readFile (
            if hasPrometheus
            then ../templates/dns-stats.html
            else ../templates/dns-stats-simple.html
          );
        }
        // lib.optionalAttrs (grafanaUrl != null) {
          title-url = grafanaUrl;
        }
        // lib.optionalAttrs hasPrometheus {
          subrequests = {
            queries = {
              url = "${prometheus.url}/api/v1/query";
              parameters.query = "sum(increase(blocky_query_total[24h]))";
            };
            blocked = {
              url = "${prometheus.url}/api/v1/query";
              parameters.query = ''sum(increase(blocky_response_total{response_type="BLOCKED"}[24h]))'';
            };
          };
        })
      ++ lib.optional tailnetWidget.enable (let
        headplaneUrl = findUrl "headplane";
      in
        {
          type = "custom-api";
          title = "Tailnet";
          inherit (tailnetWidget) cache;
          url = "http://127.0.0.1:${toString tailnetWidget.port}/status";
          options.collapse-after = tailnetWidget.collapseAfter;
          template = builtins.readFile ../templates/tailnet.html;
        }
        // lib.optionalAttrs (headplaneUrl != null) {
          title-url = headplaneUrl;
        })
      ++ extraWidgets;

    sideWidgets =
      lib.optional includeClock {
        type = "clock";
        hour-format = "24h";
      }
      ++ lib.optional includeServerStats {
        type = "server-stats";
        servers =
          [
            {
              type = "local";
              name = hostName;
            }
          ]
          ++ remoteServers
          ++ extraServers;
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
  in
    lib.recursiveUpdate {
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
    }
    extraSettings;
}
