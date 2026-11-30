# Pure ACME DNS-01 domain and credential resolution for `feat/net/caddy`.
{lib}: let
  providerSecretSpecs = {
    porkbun = {
      PORKBUN_API_KEY_FILE = "api_key";
      PORKBUN_SECRET_API_KEY_FILE = "secret_key";
    };
  };
in {
  managedDomains = flakeNet:
    flakeNet.domains
    |> lib.filterAttrs (_: dCfg: dCfg.tls == "acme")
    |> builtins.attrNames;

  resolveDomain = {
    acmeCfg,
    domain,
    flakeNet,
    sopsSecrets,
  }: let
    ovr = acmeCfg.domains.${domain} or {};
    domainAccount = (flakeNet.domains.${domain} or {}).dnsAccount or null;
    dnsAccount =
      if (ovr.dnsAccount or null) != null
      then ovr.dnsAccount
      else if domainAccount != null
      then domainAccount
      else acmeCfg.dnsAccount;
    dnsProvider =
      if flakeNet.dns ? ${dnsAccount}
      then flakeNet.dns.${dnsAccount}.provider
      else null;
    environmentFile =
      if (ovr.environmentFile or null) != null
      then ovr.environmentFile
      else acmeCfg.environmentFile;
    explicitCreds =
      if (ovr.credentialFiles or {}) != {}
      then ovr.credentialFiles
      else acmeCfg.credentialFiles;
    spec =
      if dnsProvider != null && environmentFile == null && explicitCreds == {}
      then providerSecretSpecs.${dnsProvider} or null
      else null;
  in {
    inherit dnsAccount dnsProvider environmentFile;
    sopsSecretKeys =
      if spec != null
      then map (field: "net/dns/${dnsAccount}/${field}") (builtins.attrValues spec)
      else [];
    credentialFiles =
      if explicitCreds != {}
      then explicitCreds
      else if spec != null
      then builtins.mapAttrs (_: field: sopsSecrets."net/dns/${dnsAccount}/${field}".path) spec
      else {};
  };
}
