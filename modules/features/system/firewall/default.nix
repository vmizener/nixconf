/*
  feat/system/firewall

Enables kernel `nftables` host firewalling and registers the `nftables`
provider with `common/firewall` for zone-scoped ingress, packet forwarding,
and systemd `NFTSet` per-service egress sandboxing.

Exposes:

- flake.nixosModules."common/options" (options.mod."feat/system/firewall")
- flake.nixosModules."feat/system/firewall"
*/
{lib, ...}: let
  moduleName = "feat/system/firewall";
  sandboxTable = "service-sandbox";
  rules = import ./_lib/rules.nix {inherit lib;};
in {
  flake.nixosModules."common/options" = {...}: {
    options.mod.${moduleName} = {
      allowPing = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to respond to inbound ICMP echo requests (`networking.firewall.allowPing`).";
      };
      logRefusedConnections = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to log refused inbound connections (`networking.firewall.logRefusedConnections`).";
      };
      logRejectedEgress = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to emit rate-limited kernel logs (`nft-egress-<name>:`) before rejecting outbound traffic in `egress` sandboxes.";
      };
    };
  };

  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
    fwCfg = config.mod."common/firewall";
    egress = rules.compileEgress {
      inherit fwCfg;
      inherit (cfg) logRejectedEgress;
    };
  in {
    mod = {
      meta.imported = [moduleName];
      "common/firewall".providers.nftables = {};
    };

    networking = lib.mkIf (!config.boot.isContainer) {
      nftables = let
        sandboxRulesFile = pkgs.replaceVars ./service-sandbox.nft egress.sandboxTemplateVars;
      in {
        enable = lib.mkDefault true;
        tables = lib.mkIf egress.hasEgress {
          ${sandboxTable} = {
            family = "inet";
            content = ''
              include "${sandboxRulesFile}"
            '';
          };
        };
      };

      firewall = let
        ingress = rules.compileIngress fwCfg;
        extraForwardRules = rules.compileForward fwCfg;
      in {
        enable = lib.mkDefault true;
        allowPing = lib.mkDefault cfg.allowPing;
        logRefusedConnections = lib.mkDefault cfg.logRefusedConnections;
        allowedTCPPorts = ingress.publicPorts.tcp;
        allowedUDPPorts = ingress.publicPorts.udp;
        allowedTCPPortRanges = ingress.publicPorts.tcpRanges;
        allowedUDPPortRanges = ingress.publicPorts.udpRanges;
        extraInputRules = lib.mkIf (ingress.extraInputRules != "") ingress.extraInputRules;
        filterForward = lib.mkIf fwCfg.forward.enable (lib.mkDefault true);
        extraForwardRules = lib.mkIf (extraForwardRules != "") extraForwardRules;
      };
    };

    systemd.services = lib.mkIf (!config.boot.isContainer && egress.hasEgress) (
      lib.foldl' (
        acc: entry:
          acc
          // lib.genAttrs (map (lib.removeSuffix ".service") entry.systemdUnits) (_: {
            after = ["nftables.service"];
            wants = ["nftables.service"];
            restartTriggers = [config.systemd.services.nftables.serviceConfig.ExecStart];
            serviceConfig.NFTSet = ["user:inet:${sandboxTable}:${entry.setName}"];
          })
      ) {}
      egress.entries
    );
  };
}
