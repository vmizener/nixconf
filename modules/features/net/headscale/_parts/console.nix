# Headscale Console static web app options and same-origin sub-route wiring for `feat/net/headscale`.
{
  lib,
  self,
  ...
} @ flake: let
  moduleName = "feat/net/headscale";
  reservedPaths = [
    "/apple"
    "/bootstrap-dns"
    "/derp"
    "/health"
    "/key"
    "/machine"
    "/metrics"
    "/noise"
    "/oidc"
    "/register"
    "/swagger"
    "/ts2021"
    "/verify"
    "/windows"
  ];
in {
  flake.nixosModules."common/options" = {
    config,
    pkgs,
    ...
  }: let
    selfCfg = config.mod.${moduleName};
  in {
    options.mod.${moduleName}.console = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Serve Headscale Console (browser-based SSH/VNC/RDP Tailscale WASM client) under a same-origin sub-path on Headscale's virtual host";
      };
      package = lib.mkOption {
        type = lib.types.package;
        default = self.packages.${pkgs.stdenv.hostPlatform.system}."pkg:headscale-console";
        defaultText = lib.literalExpression ''self.packages.''${pkgs.stdenv.hostPlatform.system}."pkg:headscale-console"'';
        description = "Headscale Console static assets package (providing `share/headscale-console`)";
      };
      pathPrefix = lib.mkOption {
        type = lib.types.str;
        default = "/console";
        description = "Same-origin path prefix under Headscale's virtual host where Headscale Console is served";
      };
      access = lib.mkOption {
        type = lib.types.enum ["lan" "public"];
        default = selfCfg.access;
        defaultText = lib.literalExpression ''config.mod."feat/net/headscale".access'';
        description = "Client reachability policy for the Headscale Console sub-route (inherits Headscale's `access` by default)";
      };
      auth = lib.mkOption {
        type = lib.types.enum ["sso" "none"];
        default =
          if config.mod."common/site/net".forwardAuth.enable
          then "sso"
          else "none";
        defaultText = lib.literalExpression ''if config.mod."common/site/net".forwardAuth.enable then "sso" else "none"'';
        description = "Proxy authentication policy enforced on the Headscale Console sub-route";
      };
      logLevel = lib.mkOption {
        type = lib.types.enum ["OFF" "ERROR" "WARN" "INFO" "DEBUG" "TRACE"];
        default = "INFO";
        description = "Browser console log verbosity written to `config.json`";
      };
      tags = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        example = ["tag:console"];
        description = "Optional Tailscale ACL tags advertised by Headscale Console in `config.json`";
      };
      extraConfig = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = {};
        description = "Additional fields merged into Headscale Console's `config.json` (e.g. `defaults`)";
      };
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    netCfg = config.mod."common/site/net";
    flakeNet = flake.config.site.net;
    currentHost = config.networking.hostName;
    serverDomain =
      if cfg.domain != null
      then flakeNet.lib.qualifyKeyFor cfg.domain cfg.subdomain
      else null;
    canRegister = flakeNet.lib.canAutoRegisterService {
      inherit currentHost;
      inherit (cfg) domain;
      fqdn = serverDomain;
      hasLocalProxy = netCfg.proxy.available;
    };
    configJson = (pkgs.formats.json {}).generate "headscale-console-config.json" (
      {
        inherit (cfg.console) logLevel tags;
        controlUrl = "https://${toString serverDomain}";
      }
      // cfg.console.extraConfig
    );
    consoleWebroot = pkgs.runCommand "headscale-console-webroot" {} ''
      mkdir -p "$out"
      cp -r --no-preserve=mode ${cfg.console.package}/share/headscale-console/. "$out/"
      cp ${configJson} "$out/config.json"
    '';
  in {
    config = lib.mkIf cfg.console.enable {
      assertions = [
        {
          assertion = builtins.match "^/[A-Za-z0-9._-]+$" cfg.console.pathPrefix != null;
          message = "mod.\"${moduleName}\".console.pathPrefix ('${cfg.console.pathPrefix}') must be a single leading-slash path segment (e.g. '/console').";
        }
        {
          assertion = !(builtins.elem cfg.console.pathPrefix reservedPaths);
          message = "mod.\"${moduleName}\".console.pathPrefix ('${cfg.console.pathPrefix}') collides with a reserved Headscale protocol endpoint.";
        }
        {
          assertion = canRegister;
          message = "mod.\"${moduleName}\".console requires Headscale to be auto-registered on a local reverse proxy (e.g. `feat/net/caddy`).";
        }
      ];

      mod."common/site/net".services = lib.optionalAttrs canRegister {
        headscale.routes.${cfg.console.pathPrefix} = {
          root = consoleWebroot;
          inherit (cfg.console) access auth;
          portal = {
            show = true;
            title = "Headscale Console";
            description = "Browser SSH, VNC & RDP";
            category = "Networking";
            icon = "sh:headscale";
            healthPath = "/health";
          };
        };
      };
    };
  };
}
