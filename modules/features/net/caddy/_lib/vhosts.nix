# Pure topology discovery, explicit vhost parsing, and Caddy vhost synthesis for `feat/net/caddy`.
{lib}: let
  acmeLib = import ./acme.nix {inherit lib;};
  endpoints = import ./endpoints.nix {inherit lib;};

  mkDiscoveredService = {
    flakeNet,
    isLocal,
    sourcePrefix,
    svc,
    svcName,
    targetHostName,
    targetIpv4,
    upstreamHost,
  }: let
    key = flakeNet.lib.qualifyService svc;
    domainCfg =
      if svc.domain != null
      then flakeNet.domains.${svc.domain} or null
      else null;
  in {
    inherit domainCfg isLocal key svc svcName targetHostName targetIpv4 upstreamHost;
    fqdn = flakeNet.lib.extractHostname key;
    isHttpOnly = lib.hasPrefix "http://" key;
    source = "${sourcePrefix}.${svcName}";
    upstreamUrl =
      if svc.port != null
      then "${svc.protocol}://${upstreamHost}:${toString svc.port}"
      else null;
  };

  discoverHostServices = {
    currentHost,
    flakeNet,
  }:
    lib.concatLists (
      lib.mapAttrsToList (
        targetHostName: h: let
          isLocal = targetHostName == currentHost;
          upstreamHost =
            if isLocal
            then "127.0.0.1"
            else if h.ipv4 != null
            then h.ipv4
            else "${targetHostName}.local";
        in
          lib.mapAttrsToList (
            svcName: svc:
              mkDiscoveredService {
                inherit flakeNet isLocal svc svcName targetHostName upstreamHost;
                sourcePrefix = targetHostName;
                targetIpv4 = h.ipv4;
              }
          )
          h.services
      )
      flakeNet.hosts
    );

  discoverLocalServices = {
    currentHost,
    flakeNet,
    netCfg,
  }:
    lib.mapAttrsToList (
      svcName: svc:
        mkDiscoveredService {
          inherit flakeNet svc svcName;
          isLocal = true;
          sourcePrefix = "${currentHost}.local";
          targetHostName = currentHost;
          targetIpv4 = (flakeNet.hosts.${currentHost} or {}).ipv4 or null;
          upstreamHost = "127.0.0.1";
        }
    )
    netCfg.services;
in rec {
  discoverServices = {
    currentHost,
    flakeNet,
    netCfg,
  }:
    lib.optionals (flakeNet.proxyHost == currentHost) (
      discoverHostServices {inherit currentHost flakeNet;}
    )
    ++ discoverLocalServices {inherit currentHost flakeNet netCfg;};

  parseExplicitEntries = {
    flakeNet,
    virtualHosts,
  }:
    lib.mapAttrsToList (
      rawKey: vhostVal: let
        key = flakeNet.lib.qualifyKey rawKey;
        fqdn = flakeNet.lib.extractHostname key;
        matchedDomain = flakeNet.lib.findDomainName fqdn;
        domainCfg =
          if matchedDomain != null
          then flakeNet.domains.${matchedDomain}
          else null;
        access =
          if domainCfg != null
          then domainCfg.access
          else "public";
      in {
        inherit access domainCfg fqdn key matchedDomain rawKey vhostVal;
        isHttpOnly = lib.hasPrefix "http://" key;
        upstream =
          if builtins.isString vhostVal
          then endpoints.parseEndpoint vhostVal
          else null;
      }
    )
    virtualHosts;

  indentLines = prefix: text:
    lib.splitString "\n" (lib.removeSuffix "\n" text)
    |> map (line:
      if line == ""
      then ""
      else "${prefix}${line}")
    |> lib.concatStringsSep "\n"
    |> (s: "${s}\n");

  mkProxyVhost = {
    access,
    acmeDomain,
    acmeEnable,
    domainCfg,
    forwardAuthAddress,
    isHttpOnly,
    redirectCode ? 302,
    redirectTo ? null,
    rootRedirect ? null,
    routes ? {},
    trustedCidrs,
    upstreamHost ? "127.0.0.1",
    upstreamUrl ? null,
    useSso,
  }: let
    wantsAcme = domainCfg != null && domainCfg.tls == "acme";
    useAcme = acmeEnable && wantsAcme && !isHttpOnly;
    useInternalTls = !isHttpOnly && !useAcme && access == "lan";
    sortedRoutes =
      lib.mapAttrsToList (path: route: {inherit path route;}) routes
      |> builtins.sort (
        a: b:
          builtins.stringLength a.path
          > builtins.stringLength b.path
          || (builtins.stringLength a.path == builtins.stringLength b.path && a.path < b.path)
      );
    hasSubRoutes = sortedRoutes != [];
    hasLanSubRoute = access != "lan" && builtins.any (r: r.route.access == "lan") sortedRoutes;
    notLanMatcherDecl = lib.optionalString (trustedCidrs != []) ''
      @not_lan not remote_ip ${lib.concatStringsSep " " trustedCidrs}
    '';
    lanGuardConfig =
      if trustedCidrs == []
      then "abort\n"
      else "${notLanMatcherDecl}abort @not_lan\n";
    forwardAuthConfig = ''
      forward_auth ${toString forwardAuthAddress} {
        uri /api/authz/forward-auth
        copy_headers Remote-User Remote-Groups Remote-Email Remote-Name
      }
    '';
    renderedSubRoutes =
      lib.imap0 (
        idx: {
          path,
          route,
        }: let
          needsRouteLanGuard = access != "lan" && route.access == "lan";
          needsRouteSso = !useSso && route.auth == "sso";
          routeLanAbort =
            if !needsRouteLanGuard
            then ""
            else if trustedCidrs == []
            then "  abort\n"
            else "  abort @not_lan\n";
          routeSsoBlock = lib.optionalString needsRouteSso (indentLines "  " forwardAuthConfig);
          routeTarget =
            if route.root != null
            then "  root * ${toString route.root}\n  file_server\n"
            else "  reverse_proxy ${route.protocol}://${upstreamHost}:${toString route.port}\n";
          matcherName = "@route_${toString idx}";
        in
          if route.trailingSlashRedirect
          then {
            matcherDecl = "";
            handlers = ''
              handle ${path} {
              ${routeLanAbort}  redir ${path}/ 308
              }
              ${
                if route.stripPrefix
                then "handle_path ${path}/*"
                else "handle ${path}/*"
              } {
              ${routeLanAbort}${routeSsoBlock}${routeTarget}}
            '';
          }
          else if route.stripPrefix
          then {
            matcherDecl = "";
            handlers = ''
              handle_path ${path}/* {
              ${routeLanAbort}${routeSsoBlock}${routeTarget}}
            '';
          }
          else {
            matcherDecl = "${matcherName} path ${path} ${path}/*\n";
            handlers = ''
              handle ${matcherName} {
              ${routeLanAbort}${routeSsoBlock}${routeTarget}}
            '';
          }
      )
      sortedRoutes;
    subRouteMatchers = lib.concatMapStrings (r: r.matcherDecl) renderedSubRoutes;
    subRouteHandlers = lib.concatMapStrings (r: r.handlers) renderedSubRoutes;
    routeConfig =
      if redirectTo != null
      then "redir ${lib.removeSuffix "/" redirectTo}{uri} ${toString redirectCode}\n"
      else if hasSubRoutes
      then
        lib.optionalString (rootRedirect != null) "@root path /\n"
        + subRouteMatchers
        + subRouteHandlers
        + ''
          handle {
          ${lib.optionalString (rootRedirect != null) "  redir @root ${rootRedirect} 302\n"}  reverse_proxy ${upstreamUrl}
          }
        ''
      else
        lib.optionalString (rootRedirect != null) ''
          @root path /
          redir @root ${rootRedirect} 302
        ''
        + "reverse_proxy ${upstreamUrl}\n";
  in
    {
      extraConfig =
        lib.optionalString useInternalTls "tls internal\n"
        + (
          if access == "lan"
          then lanGuardConfig
          else lib.optionalString hasLanSubRoute notLanMatcherDecl
        )
        + lib.optionalString useSso forwardAuthConfig
        + routeConfig;
    }
    // lib.optionalAttrs useAcme {
      useACMEHost = acmeDomain;
    };

  synthesizeVHosts = {
    acmeEnable,
    currentHost,
    flakeNet,
    netCfg,
    virtualHosts,
  }: let
    mkVhost = args:
      mkProxyVhost (
        args
        // {
          inherit acmeEnable;
          inherit (netCfg) trustedCidrs;
          forwardAuthAddress = netCfg.forwardAuth.address;
        }
      );

    discoveredServices = discoverServices {inherit currentHost flakeNet netCfg;};
    discoveredVHosts = builtins.listToAttrs (
      map (
        d:
          lib.nameValuePair d.key (mkVhost {
            inherit (d) domainCfg isHttpOnly upstreamHost upstreamUrl;
            inherit (d.svc) access redirectCode redirectTo rootRedirect routes;
            acmeDomain = d.svc.domain;
            useSso = d.svc.auth == "sso";
          })
      )
      discoveredServices
    );

    explicitEntries = parseExplicitEntries {inherit flakeNet virtualHosts;};
    groupedExplicit = builtins.groupBy (e: e.key) explicitEntries;
    explicitVHosts =
      lib.mapAttrs (
        _: entries: let
          e = builtins.head entries;
        in
          if builtins.isString e.vhostVal
          then
            mkVhost {
              inherit (e) access domainCfg isHttpOnly;
              acmeDomain = e.matchedDomain;
              upstreamUrl = e.vhostVal;
              useSso = e.domainCfg != null && e.domainCfg.defaultAuth == "sso";
            }
          else e.vhostVal
      )
      groupedExplicit;

    wildcardFallbackVHosts = lib.optionalAttrs acmeEnable (
      acmeLib.managedDomains flakeNet
      |> builtins.filter (
        d: !(discoveredVHosts ? "*.${d}") && !(explicitVHosts ? "*.${d}")
      )
      |> map (
        d:
          lib.nameValuePair "*.${d}" {
            useACMEHost = d;
            extraConfig = ''
              abort
            '';
          }
      )
      |> builtins.listToAttrs
    );

    allVHosts = wildcardFallbackVHosts // discoveredVHosts // explicitVHosts;
  in {
    inherit allVHosts discoveredServices explicitVHosts;
    explicitCollisions = lib.filterAttrs (_: entries: builtins.length entries > 1) groupedExplicit;
    usesRuntimeAcmeCerts = builtins.any (v: (v.useACMEHost or null) != null) (builtins.attrValues allVHosts);
  };
}
