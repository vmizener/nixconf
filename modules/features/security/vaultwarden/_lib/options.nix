# Shared domain/subdomain option declarations for `feat/security/vaultwarden`.
{lib}: {
  mkDomainOptions = {
    flakeNet,
    moduleName,
    selfCfg,
  }: {
    domainTag = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "dev";
      description = "Select the unique domain in `site.net.domains` carrying this tag.";
    };
    domain = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default =
        if selfCfg.domainTag != null
        then flakeNet.lib.resolveTag selfCfg.domainTag
        else null;
      defaultText = lib.literalExpression ''
        if config.mod."${moduleName}".domainTag != null
        then site.net.lib.resolveTag config.mod."${moduleName}".domainTag
        else null
      '';
      description = "Target domain key in `site.net.domains` hosting Vaultwarden (`<subdomain>.<domain>`).";
    };
    subdomain = lib.mkOption {
      type = lib.types.str;
      default = "vault";
      description = "Subdomain label under `domain` where Vaultwarden is served.";
    };
  };
}
