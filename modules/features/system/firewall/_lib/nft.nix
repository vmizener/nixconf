# Pure low-level nftables expression formatters and port-interval helpers for `feat/system/firewall`.
{lib}: let
  mergeIntervals = intervals: let
    sorted =
      builtins.sort (
        a: b: a.from < b.from || (a.from == b.from && a.to < b.to)
      )
      intervals;
  in
    lib.foldl' (
      acc: cur:
        if acc == []
        then [cur]
        else let
          prev = lib.last acc;
          init = lib.init acc;
        in
          if cur.from <= prev.to + 1
          then
            init
            ++ [
              {
                inherit (prev) from;
                to = lib.max prev.to cur.to;
              }
            ]
          else acc ++ [cur]
    ) []
    sorted;

  formatInterval = r:
    if r.from == r.to
    then toString r.from
    else "${toString r.from}-${toString r.to}";

  isIpv6 = s: lib.hasInfix ":" s;
in {
  inherit isIpv6 mergeIntervals;

  isLoopback = s: builtins.elem s ["localhost" "127.0.0.1" "::1"];
  sanitizeId = name: builtins.replaceStrings ["-" "."] ["_" "_"] name;

  formatDport = proto: ports: ranges: let
    merged = mergeIntervals (
      map (p: {
        from = p;
        to = p;
      })
      ports
      ++ ranges
    );
  in
    if merged == []
    then null
    else if builtins.length merged == 1
    then "${proto} dport ${formatInterval (builtins.head merged)}"
    else "${proto} dport { ${lib.concatMapStringsSep ", " formatInterval merged} }";

  formatIifname = ifaces:
    if ifaces == []
    then null
    else if builtins.length ifaces == 1
    then ''iifname "${builtins.head ifaces}"''
    else ''iifname { ${lib.concatMapStringsSep ", " (i: ''"${i}"'') ifaces} }'';

  formatSrcCidr = cidr:
    if cidr == "0.0.0.0/0"
    then {
      expr = "meta nfproto ipv4";
      family = "ipv4";
    }
    else if cidr == "::/0"
    then {
      expr = "meta nfproto ipv6";
      family = "ipv6";
    }
    else if isIpv6 cidr
    then {
      expr = "ip6 saddr ${cidr}";
      family = "ipv6";
    }
    else {
      expr = "ip saddr ${cidr}";
      family = "ipv4";
    };

  formatDstCidr = cidr:
    if cidr == "0.0.0.0/0"
    then {
      expr = "meta nfproto ipv4";
      family = "ipv4";
      isWildcard = true;
    }
    else if cidr == "::/0"
    then {
      expr = "meta nfproto ipv6";
      family = "ipv6";
      isWildcard = true;
    }
    else if isIpv6 cidr
    then {
      expr = "ip6 daddr ${cidr}";
      family = "ipv6";
      isWildcard = false;
    }
    else {
      expr = "ip daddr ${cidr}";
      family = "ipv4";
      isWildcard = false;
    };
}
