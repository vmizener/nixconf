# Pure compilers turning `common/firewall` ingress, forward, and egress policies into `nftables` rules.
{lib}: let
  nft = import ./nft.nix {inherit lib;};

  mkEgressEntry = logRejectedEgress: eName: eCfg: let
    safeId = nft.sanitizeId eName;
    setName = "uids_${safeId}";
    chainName = "egress_${safeId}";
    logPrefix = ''limit rate 5/minute log prefix "nft-egress-${eName}: "'';

    loTargets = builtins.filter (t: nft.isLoopback t.address) eCfg.allowedTargets;
    netTargets = builtins.filter (t: !(nft.isLoopback t.address)) eCfg.allowedTargets;

    loWildcardProtos =
      loTargets
      |> builtins.filter (t: t.port == null)
      |> map (t: t.proto)
      |> lib.unique;

    collectLoPorts = proto: extraPorts:
      if builtins.elem proto loWildcardProtos
      then []
      else
        lib.unique (
          lib.optional eCfg.allowDns 53
          ++ extraPorts
          ++ (
            loTargets
            |> builtins.filter (t: t.proto == proto && t.port != null)
            |> map (t: t.port)
          )
        );

    loTcpExpr = nft.formatDport "tcp" (collectLoPorts "tcp" eCfg.loopbackPorts.tcp) [];
    loUdpExpr = nft.formatDport "udp" (collectLoPorts "udp" eCfg.loopbackPorts.udp) [];

    loRules =
      map (p: ''oifname "lo" meta l4proto ${p} accept'') loWildcardProtos
      ++ lib.optional (loTcpExpr != null) ''oifname "lo" ${loTcpExpr} accept''
      ++ lib.optional (loUdpExpr != null) ''oifname "lo" ${loUdpExpr} accept''
      ++ lib.optional logRejectedEgress ''oifname "lo" ${logPrefix}''
      ++ [''oifname "lo" reject with icmpx type admin-prohibited''];

    lanTargetRules =
      netTargets
      |> map (t: let
        addrMatch =
          if nft.isIpv6 t.address
          then "ip6 daddr ${t.address}"
          else "ip daddr ${t.address}";
        portMatch =
          if t.port != null
          then "${t.proto} dport ${toString t.port}"
          else "meta l4proto ${t.proto}";
      in "${addrMatch} ${portMatch} accept")
      |> lib.unique;

    privateBlockRules = lib.optionals (!eCfg.allowPrivate) (
      lib.optional logRejectedEgress "ip daddr @private_ipv4 ${logPrefix}"
      ++ ["ip daddr @private_ipv4 reject with icmpx type admin-prohibited"]
      ++ lib.optional logRejectedEgress "ip6 daddr @private_ipv6 ${logPrefix}"
      ++ ["ip6 daddr @private_ipv6 reject with icmpx type admin-prohibited"]
    );

    pubTcpExpr = nft.formatDport "tcp" eCfg.publicPorts.tcp [];
    pubUdpExpr = nft.formatDport "udp" eCfg.publicPorts.udp [];

    internetRules =
      if eCfg.internet == "full"
      then ["accept"]
      else
        lib.optionals (eCfg.internet == "restricted") (
          lib.optional (pubTcpExpr != null) "${pubTcpExpr} accept"
          ++ lib.optional (pubUdpExpr != null) "${pubUdpExpr} accept"
        )
        ++ lib.optional logRejectedEgress logPrefix
        ++ ["reject with icmpx type admin-prohibited"];

    bodyLines =
      ["ct state established,related accept"]
      ++ loRules
      ++ lanTargetRules
      ++ privateBlockRules
      ++ internetRules;
  in {
    inherit setName;
    inherit (eCfg) systemdUnits;
    setBlock = ''
      set ${setName} {
        typeof meta skuid
      }
    '';
    chainBlock = ''
      chain ${chainName} {
      ${lib.concatMapStringsSep "\n" (l: "  ${l}") bodyLines}
      }
    '';
    jumpRule = "  meta skuid @${setName} jump ${chainName}";
  };
in {
  compileIngress = fwCfg: let
    enabledIngress =
      fwCfg.ingress
      |> builtins.attrValues
      |> builtins.filter (r: r.enable);
    isPublicRule = r:
      builtins.any (z: (fwCfg.zones.${z} or {}).any or false) r.zones;
    publicRules = builtins.filter isPublicRule enabledIngress;
    scopedRules = builtins.filter (r: !(isPublicRule r)) enabledIngress;
    zoneInputRules =
      lib.concatLists (
        lib.mapAttrsToList (zName: zCfg: let
          matching = builtins.filter (r: builtins.elem zName r.zones) scopedRules;
          dportExprs =
            [
              (nft.formatDport "tcp" (lib.concatMap (r: r.tcp) matching) (lib.concatMap (r: r.tcpRanges) matching))
              (nft.formatDport "udp" (lib.concatMap (r: r.udp) matching) (lib.concatMap (r: r.udpRanges) matching))
            ]
            |> builtins.filter (x: x != null);
          ifaceExpr = nft.formatIifname zCfg.interfaces;
        in
          if zCfg.any || matching == [] || dportExprs == []
          then []
          else
            lib.optionals (ifaceExpr != null) (
              map (dp: "${ifaceExpr} ${dp} accept") dportExprs
            )
            ++ lib.concatMap (cidr: let
              src = nft.formatSrcCidr cidr;
            in
              map (dp: "${src.expr} ${dp} accept") dportExprs)
            zCfg.cidrs)
        fwCfg.zones
      )
      |> lib.unique;
  in {
    publicPorts = {
      tcp = lib.unique (lib.concatMap (r: r.tcp) publicRules);
      udp = lib.unique (lib.concatMap (r: r.udp) publicRules);
      tcpRanges = lib.concatMap (r: r.tcpRanges) publicRules;
      udpRanges = lib.concatMap (r: r.udpRanges) publicRules;
    };
    extraInputRules = lib.concatStringsSep "\n" zoneInputRules;
  };

  compileForward = fwCfg:
    lib.optionals fwCfg.forward.enable (
      fwCfg.forward.rules
      |> lib.filterAttrs (_: r: r.enable)
      |> lib.mapAttrsToList (_: r: let
        zones = map (z: fwCfg.zones.${z}) r.fromZones;
        hasAnyZone = builtins.any (z: z.any) zones;
        allIfaces = lib.unique (lib.concatMap (z: z.interfaces) zones);
        allCidrs = lib.unique (lib.concatMap (z: z.cidrs) zones);
        srcMatchers =
          if hasAnyZone
          then [
            {
              expr = "";
              family = "any";
            }
          ]
          else
            lib.optional (allIfaces != []) {
              expr = nft.formatIifname allIfaces;
              family = "any";
            }
            ++ map nft.formatSrcCidr allCidrs;
        dstMatchers =
          if r.toCidrs == []
          then [
            {
              expr = "";
              family = "any";
              isWildcard = false;
            }
          ]
          else map nft.formatDstCidr r.toCidrs;
        l4Exprs =
          if r.tcp == [] && r.udp == []
          then
            if r.proto == "any"
            then [""]
            else ["meta l4proto ${r.proto}"]
          else
            builtins.filter (x: x != null) [
              (nft.formatDport "tcp" r.tcp [])
              (nft.formatDport "udp" r.udp [])
            ];
      in
        lib.concatMap (
          src:
            lib.concatMap (
              dst:
                if src.family != "any" && dst.family != "any" && src.family != dst.family
                then []
                else let
                  dstToken =
                    if dst.isWildcard && src.family == dst.family
                    then ""
                    else dst.expr;
                in
                  map (
                    l4:
                      [src.expr dstToken l4 "accept"]
                      |> builtins.filter (s: s != "")
                      |> lib.concatStringsSep " "
                  )
                  l4Exprs
            )
            dstMatchers
        )
        srcMatchers)
      |> lib.concatLists
      |> lib.unique
    )
    |> lib.concatStringsSep "\n";

  compileEgress = {
    fwCfg,
    logRejectedEgress,
  }: let
    entries =
      fwCfg.egress
      |> lib.filterAttrs (_: e: e.enable)
      |> lib.mapAttrsToList (mkEgressEntry logRejectedEgress);
  in {
    inherit entries;
    hasEgress = entries != [];
    sandboxTemplateVars = {
      SANDBOX_SETS = lib.concatStringsSep "\n" (map (e: lib.removeSuffix "\n" e.setBlock) entries);
      SANDBOX_CHAINS = lib.concatStringsSep "\n\n" (map (e: lib.removeSuffix "\n" e.chainBlock) entries);
      SANDBOX_JUMPS = lib.concatStringsSep "\n" (map (e: e.jumpRule) entries);
    };
  };
}
