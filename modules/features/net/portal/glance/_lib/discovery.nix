# Pure cross-host service discovery and remote host stats collection for `feat/net/portal/glance`.
{lib}: let
  hostPrimaryIp = hostCfg:
    if (hostCfg.vpnIpv4 or null) != null
    then hostCfg.vpnIpv4
    else hostCfg.ipv4 or null;
in {
  collectDiscoveredEntries = {
    allowedDomains,
    currentHost,
    discoverRemoteProxies ? true,
    flakeNet,
    netCfg,
    nixosConfigs ? {},
  }: let
    mkMonitorItem = {
      access,
      canProbeProxy ? true,
      fallbackTitle,
      fqdn,
      hostIp,
      portal,
      probePath,
      probePort,
      probeProtocol,
      proxyMode,
      serviceKey,
      svc,
      upstreamHost,
      urlPath,
    }: let
      canProbe =
        if proxyMode
        then canProbeProxy
        else probePort != null;
      dnsIp = flakeNet.allDnsRecords.${fqdn} or null;
      knownIp =
        if dnsIp != null
        then dnsIp
        else hostIp;
      domainCfg =
        if svc.domain != null
        then flakeNet.domains.${svc.domain} or null
        else null;
    in {
      inherit fqdn serviceKey;
      inherit (portal) icon;
      title =
        if portal.title != null
        then portal.title
        else fallbackTitle;
      category =
        if portal.category != null
        then portal.category
        else "Services";
      url = "https://${fqdn}${urlPath}";
      checkUrl =
        if !canProbe
        then null
        else if proxyMode
        then "https://${fqdn}${probePath}"
        else "${probeProtocol}://${upstreamHost}:${toString probePort}${probePath}";
      allowInsecure =
        canProbe
        && (
          if proxyMode
          then domainCfg == null || domainCfg.tls == "internal"
          else probeProtocol == "https"
        );
      sameTab = false;
      needsDns = proxyMode && canProbe;
      needsPublicHttps = proxyMode && canProbe && dnsIp == null && (access == "public" || hostIp == null);
      target =
        if !canProbe
        then null
        else if proxyMode
        then
          if knownIp != null
          then {
            address = knownIp;
            port = 443;
            proto = "tcp";
          }
          else null
        else {
          address = upstreamHost;
          port = probePort;
          proto = "tcp";
        };
    };

    collectFromServices = {
      hostIp ? null,
      proxyMode ? false,
      services,
      upstreamHost ? "127.0.0.1",
    }:
      services
      |> lib.mapAttrsToList (
        name: svc: let
          fqdn = flakeNet.lib.extractHostname (flakeNet.lib.qualifyService svc);
          pathSuffix = lib.optionalString (svc.rootRedirect != null) svc.rootRedirect;
          domainAllowed =
            svc.redirectTo
            == null
            && svc.domain != null
            && (allowedDomains == [] || builtins.elem svc.domain allowedDomains);
        in
          lib.optionals domainAllowed (
            lib.optional (svc.portal.show && svc.port != null) (mkMonitorItem {
              inherit (svc) access portal;
              inherit fqdn hostIp proxyMode svc upstreamHost;
              fallbackTitle = name;
              probePath =
                if svc.portal.healthPath != null
                then svc.portal.healthPath
                else pathSuffix;
              probePort = svc.port;
              probeProtocol = svc.protocol;
              serviceKey = name;
              urlPath = pathSuffix;
            })
            ++ (
              svc.routes
              |> lib.filterAttrs (_: r: r.portal.show)
              |> lib.mapAttrsToList (
                routePath: r:
                  mkMonitorItem {
                    inherit (r) access portal;
                    inherit fqdn hostIp proxyMode svc upstreamHost;
                    canProbeProxy = r.portal.healthPath != null || r.port != null || r.root != null;
                    fallbackTitle = "${name}${routePath}";
                    probePath =
                      if r.portal.healthPath != null
                      then r.portal.healthPath
                      else "";
                    probePort =
                      if r.port != null
                      then r.port
                      else if r.portal.healthPath != null
                      then svc.port
                      else null;
                    probeProtocol =
                      if r.port != null
                      then r.protocol
                      else svc.protocol;
                    serviceKey = "${name}:${routePath}";
                    urlPath =
                      if r.trailingSlashRedirect
                      then "${routePath}/"
                      else routePath;
                  }
              )
            )
          )
      )
      |> lib.concatLists;
  in
    (
      (
        flakeNet.hosts
        |> lib.mapAttrsToList (
          hostName: h: let
            upstreamHost =
              if hostName == currentHost
              then "127.0.0.1"
              else hostPrimaryIp h;
          in
            lib.optionals (upstreamHost != null) (collectFromServices {
              inherit upstreamHost;
              services = h.services;
            })
        )
        |> lib.concatLists
      )
      ++ collectFromServices {services = netCfg.services;}
      ++ lib.optionals discoverRemoteProxies (
        nixosConfigs
        |> lib.mapAttrsToList (
          hostName: hostSys: let
            meta = hostSys.config.mod.meta or {};
            isVm = meta.isVm or false;
            hasNet = (meta ? has) && (meta.has "common/site/net");
            otherNetCfg = hostSys.config.mod."common/site/net";
          in
            lib.optionals (hostName != currentHost && !isVm && hasNet && otherNetCfg.proxy.available) (
              collectFromServices {
                hostIp = hostPrimaryIp (flakeNet.hosts.${hostName} or {});
                proxyMode = true;
                services = otherNetCfg.services;
              }
            )
        )
        |> lib.concatLists
      )
    )
    |> (
      lib.foldl' (
        acc: e:
          if acc.seen ? ${e.url}
          then acc
          else {
            seen = acc.seen // {${e.url} = true;};
            items = acc.items ++ [e];
          }
      ) {
        seen = {};
        items = [];
      }
    )
    |> (acc: acc.items)
    |> builtins.sort (a: b: "${a.category}:${a.title}:${a.fqdn}:${a.url}" < "${b.category}:${b.title}:${b.fqdn}:${b.url}");

  collectRemoteServerStats = {
    currentHost,
    flakeNet,
    nixosConfigs ? {},
    remoteTokens ? {},
    timeout ? "3s",
  }: let
    vpnDomain = flakeNet.lib.resolveTag "vpn";
  in
    builtins.attrNames nixosConfigs
    |> builtins.sort builtins.lessThan
    |> lib.concatMap (
      hostName: let
        hostSys = nixosConfigs.${hostName};
        meta = hostSys.config.mod.meta or {};
        isVm = meta.isVm or false;
        hasPortal = (meta ? has) && (meta.has "common/site/portal");
        hasNet = (meta ? has) && (meta.has "common/site/net");
        agentCfg = hostSys.config.mod."common/site/portal".agent;
        hasVpn = hasNet && (hostSys.config.mod."common/site/net".vpn.available or false);
        staticIp = hostPrimaryIp (flakeNet.hosts.${hostName} or {});
        address =
          if staticIp != null
          then staticIp
          else if hasVpn && vpnDomain != null
          then "${hostName}.tail.${vpnDomain}"
          else null;
      in
        lib.optional (hostName != currentHost && !isVm && hasPortal && agentCfg.enable && agentCfg.provider == "glance" && address != null) {
          target =
            if staticIp != null
            then {
              address = staticIp;
              inherit (agentCfg) port;
              proto = "tcp";
            }
            else {
              address = "100.64.0.0/10";
              inherit (agentCfg) port;
              proto = "tcp";
            };
          needsDns = staticIp == null;
          server =
            {
              type = "remote";
              name = hostName;
              url = "http://${address}:${toString agentCfg.port}";
              inherit timeout;
            }
            // lib.optionalAttrs (remoteTokens ? ${hostName}) {
              token._secret = toString remoteTokens.${hostName};
            };
        }
    );
}
