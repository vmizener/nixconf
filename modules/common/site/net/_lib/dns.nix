# Domain tag resolution, hostname qualification, service helpers, and merged DNS synthesis for `site.net`.
{lib}: let
  duplicatesBy = keyFn: items:
    builtins.groupBy keyFn items
    |> lib.filterAttrs (_: group: builtins.length group > 1);

  forSite = siteNet: let
    netLib = rec {
      extractHostname = key: let
        noHttp = lib.removePrefix "http://" (lib.removePrefix "https://" key);
      in
        builtins.head (lib.splitString ":" noHttp);

      matchesDomain = domain: fqdn:
        fqdn == domain || lib.hasSuffix ".${domain}" fqdn;

      domainsWithTag = tag:
        siteNet.domains
        |> lib.filterAttrs (_: dCfg: builtins.elem tag dCfg.tags)
        |> builtins.attrNames;

      resolveTag = tag: let
        matches = domainsWithTag tag;
      in
        if builtins.length matches == 1
        then builtins.head matches
        else null;

      findDomainName = fqdn: let
        matching =
          builtins.attrNames siteNet.domains
          |> builtins.filter (d: matchesDomain d fqdn)
          |> builtins.sort (a: b: builtins.stringLength a > builtins.stringLength b);
      in
        if matching == []
        then null
        else builtins.head matching;

      qualifyKeyFor = baseDomain: key: let
        hostPart = extractHostname key;
      in
        if baseDomain == null
        then key
        else if hostPart == "@"
        then builtins.replaceStrings ["@"] [baseDomain] key
        else if hostPart == ""
        then baseDomain
        else if matchesDomain baseDomain hostPart || lib.hasInfix "." hostPart
        then key
        else builtins.replaceStrings [hostPart] ["${hostPart}.${baseDomain}"] key;

      qualifyKey = qualifyKeyFor siteNet.defaultDomain;

      qualifyService = svc: let
        hostPart = extractHostname svc.subdomain;
        qualifiedSub =
          if svc.domain == null
          then hostPart
          else if hostPart == "@" || hostPart == ""
          then svc.domain
          else if matchesDomain svc.domain hostPart
          then hostPart
          else "${hostPart}.${svc.domain}";
      in
        if svc.domain == null
        then svc.subdomain
        else if hostPart == ""
        then svc.domain
        else builtins.replaceStrings [hostPart] [qualifiedSub] svc.subdomain;

      declaredServiceFqdns =
        builtins.attrValues siteNet.hosts
        |> lib.concatMap (
          h:
            builtins.attrValues h.services
            |> map (svc: extractHostname (qualifyService svc))
        );

      canAutoRegisterService = {
        currentHost,
        domain,
        fqdn,
        hasLocalProxy ? (siteNet.proxyHost == currentHost),
      }:
        (siteNet.proxyHost == currentHost || hasLocalProxy)
        && domain != null
        && !(builtins.elem fqdn declaredServiceFqdns);

      domainAssertions = {
        domain,
        domainTag ? null,
        optionPrefix,
      }: let
        matches =
          if domainTag != null
          then domainsWithTag domainTag
          else [];
      in [
        {
          assertion = domain != null && siteNet.domains ? ${domain};
          message =
            if domainTag != null && domain == null
            then
              if matches == []
              then "${optionPrefix}: domainTag '${domainTag}' matched no domains in site.net.domains."
              else "${optionPrefix}: domainTag '${domainTag}' is ambiguous (matched: ${lib.concatStringsSep ", " matches}); set `domain` explicitly."
            else "${optionPrefix}.domain ('${toString domain}') must reference a declared domain in site.net.domains.";
        }
      ];
    };

    proxyIpv4 =
      if siteNet.proxyHost != null
      then (siteNet.hosts.${siteNet.proxyHost} or {}).ipv4 or null
      else null;

    publishedHostDomains =
      siteNet.domains
      |> lib.filterAttrs (_: dCfg: dCfg.publishHosts)
      |> builtins.attrNames;

    hostRecordsFor = host: h:
      (lib.optionalAttrs (h.ipv4 != null) (
        builtins.listToAttrs (
          map (d: lib.nameValuePair "${host}.${d}" h.ipv4) publishedHostDomains
        )
      ))
      // h.dnsRecords;

    hostRecords =
      lib.foldlAttrs (
        acc: host: h:
          acc // hostRecordsFor host h
      ) {}
      siteNet.hosts;

    serviceRecords = lib.optionalAttrs (proxyIpv4 != null) (
      lib.foldlAttrs (
        acc: _: h:
          acc
          // (
            h.services
            |> lib.filterAttrs (
              _: svc: svc.domain != null && lib.hasInfix "." (netLib.extractHostname (netLib.qualifyService svc))
            )
            |> lib.mapAttrs' (
              _: svc:
                lib.nameValuePair (netLib.extractHostname (netLib.qualifyService svc)) proxyIpv4
            )
          )
      ) {}
      siteNet.hosts
    );

    mkServiceEntry = sourcePrefix: svcName: svc: let
      key = netLib.qualifyService svc;
      fqdn = netLib.extractHostname key;
      tagMatches =
        if svc.domainTag != null
        then netLib.domainsWithTag svc.domainTag
        else [];
    in {
      inherit fqdn key svc tagMatches;
      domainCfg =
        if svc.domain != null
        then siteNet.domains.${svc.domain} or null
        else null;
      source = "${sourcePrefix}.${svcName}";
    };

    serviceEntryAssertions = entries: let
      declaredDomainNames = builtins.attrNames siteNet.domains;
    in
      lib.concatMap (
        e:
          if e.svc.domainTag != null && e.svc.domain == null
          then [
            {
              assertion = false;
              message =
                if e.tagMatches == []
                then "${e.source}: domainTag '${e.svc.domainTag}' matched no domains in site.net.domains."
                else "${e.source}: domainTag '${e.svc.domainTag}' is ambiguous (matched multiple domains: ${lib.concatStringsSep ", " e.tagMatches}); set `domain` explicitly or make the tag unique.";
            }
          ]
          else
            [
              {
                assertion = e.domainCfg != null;
                message = "${e.source}: references undeclared domain '${toString e.svc.domain}' (declared in site.net.domains: ${lib.concatStringsSep ", " declaredDomainNames}).";
              }
              {
                assertion = e.svc.domainTag == null || builtins.elem e.svc.domain e.tagMatches;
                message = "${e.source}: explicit domain '${toString e.svc.domain}' does not carry domainTag '${toString e.svc.domainTag}'.";
              }
              {
                assertion = e.svc.access != "public" || (e.domainCfg != null && e.domainCfg.tls == "acme");
                message = "${e.source}: access = \"public\" requires domain '${toString e.svc.domain}' to use tls = \"acme\".";
              }
              {
                assertion = e.svc.port != null || e.svc.redirectTo != null;
                message = "${e.source}: must specify either `port` or `redirectTo`.";
              }
              {
                assertion = !(e.svc.port != null && e.svc.redirectTo != null);
                message = "${e.source}: cannot specify both `port` and `redirectTo`.";
              }
              {
                assertion = e.svc.redirectTo == null || e.svc.rootRedirect == null;
                message = "${e.source}: cannot specify both `redirectTo` and `rootRedirect`.";
              }
              {
                assertion = e.svc.redirectTo == null || e.svc.routes == {};
                message = "${e.source}: cannot specify both `redirectTo` and `routes`.";
              }
            ]
            ++ lib.concatLists (
              lib.mapAttrsToList (
                routePath: r: let
                  routeSource = "${e.source}.routes.\"${routePath}\"";
                in [
                  {
                    assertion = lib.hasPrefix "/" routePath && routePath != "/" && !(lib.hasSuffix "/" routePath);
                    message = "${routeSource}: route path must start with '/' and not be '/' or end with '/'.";
                  }
                  {
                    assertion = (r.root != null) != (r.port != null);
                    message = "${routeSource}: must specify exactly one of `root` or `port`.";
                  }
                  {
                    assertion = r.access != "public" || (e.domainCfg != null && e.domainCfg.tls == "acme");
                    message = "${routeSource}: access = \"public\" requires domain '${toString e.svc.domain}' to use tls = \"acme\".";
                  }
                  {
                    assertion = !(e.svc.access == "lan" && r.access == "public");
                    message = "${routeSource}: cannot set access = \"public\" on a route whose parent service has access = \"lan\".";
                  }
                  {
                    assertion = !(e.svc.auth == "sso" && r.auth == "none");
                    message = "${routeSource}: cannot set auth = \"none\" on a route whose parent service has auth = \"sso\".";
                  }
                ]
              )
              e.svc.routes
            )
      )
      entries;
  in {
    inherit duplicatesBy mkServiceEntry serviceEntryAssertions;
    netLib = netLib // {inherit hostRecordsFor proxyIpv4;};
    allDnsRecords = hostRecords // serviceRecords;
  };
in {
  inherit duplicatesBy forSite;
}
