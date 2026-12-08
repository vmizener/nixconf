# Standalone Home-Manager VM options, guest tweaks, and `vm:{run,reset}-<host>` apps for `feat/vm`.
{
  inputs,
  lib,
  self,
  ...
}: let
  moduleName = "feat/vm";
  defaultHmImages = lib.importTOML ../images.toml;
  qemu = import ../_lib/qemu.nix {inherit lib;};
  runners = import ../_lib/runners.nix {inherit lib;};
in {
  flake.homeModules."common/options" = {pkgs, ...}: let
    platformSystem = pkgs.stdenv.hostPlatform.system;
  in {
    options.mod.${moduleName} = {
      hostName = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "VM hostname override (defaults to the <host> suffix of <user>@<host>)";
      };
      autologin = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Automatically log in the Home-Manager user on VM consoles";
      };
      guestPackages = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Extra guest distro packages installed on first boot";
      };
      image = lib.mkOption {
        type = lib.types.nullOr (lib.types.either lib.types.path (lib.types.submodule {
          options = {
            url = lib.mkOption {
              type = lib.types.str;
              description = "URL of a cloud-init-enabled qcow2 guest image";
            };
            hash = lib.mkOption {
              type = lib.types.str;
              description = "SRI hash of the qcow2 guest image";
            };
          };
        }));
        default = defaultHmImages.${platformSystem} or null;
        defaultText = lib.literalExpression "defaultHmImages.\${pkgs.stdenv.hostPlatform.system} or null";
        description = "Base cloud-init qcow2 image (path or {url, hash}) for standalone Home-Manager VMs";
      };
    };
  };

  flake.homeModules.${moduleName} = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.mod.${moduleName};
  in {
    config = lib.mkMerge [
      {
        mod.meta.contracts = {
          platforms = ["linux"];
          hosts = ["home"];
        };
        assertions = [
          {
            assertion = cfg.image != null;
            message = "${moduleName}: no default standalone VM image for '${pkgs.stdenv.hostPlatform.system}'; set mod.\"${moduleName}\".image explicitly";
          }
        ];
      }
      (lib.mkIf config.mod.meta.isVm {
        # Mesa's virgl disk cache hashes uninitialized padding in `union virgl_caps`,
        # missing on every boot and leaving stale/corrupted cache state across restarts.
        home.sessionVariables.MESA_SHADER_CACHE_DISABLE = lib.mkIf (cfg.graphics && cfg.gl) (lib.mkDefault "true");
        systemd.user.sessionVariables.MESA_SHADER_CACHE_DISABLE = lib.mkIf (cfg.graphics && cfg.gl) (lib.mkDefault "true");
      })
    ];
  };

  perSystem = {
    pkgs,
    system,
    ...
  }: let
    nixglBin = runners.nixglBinFor (inputs.nixgl.packages.${system} or {});
    nixconfSrc = "${inputs.nixconf}";

    hmTargets = runners.selectTargets {
      inherit moduleName system;
      configs = self.homeConfigurations;
      getSystem = hmConf: hmConf.pkgs.stdenv.hostPlatform.system;
    };

    mkHmVmPackages = confKey: rawHmConf: let
      hostName = runners.inferHostName {
        inherit confKey moduleName;
        hmConf = rawHmConf;
      };
      hmConf = runners.withVmOverrides {
        inherit nixconfSrc;
        flakeSrc = self;
        hmConf = rawHmConf;
      };
    in {
      inherit hostName;
      packages = {
        "vm:run-${hostName}" = let
          hmCfg = hmConf.config;
          cfg = hmCfg.mod.${moduleName};
          useUserChroot = hmCfg.mod.meta.has "feat/system/nix-user-chroot";
          shellHandler = hmCfg.mod."common/handlers".get.shell;
          baseImage = runners.resolveBaseImage {
            inherit moduleName pkgs;
            inherit (cfg) image;
            activationPkg = hmCfg.home.activationPackage;
          };
          runtimeDir = import ../_builders/hm-runtime.nix {
            inherit hmCfg hostName lib moduleName nixconfSrc pkgs;
            flakeSrc = self;
          };
          seedIso = import ../_builders/seed-iso.nix {
            inherit hostName lib pkgs system;
            inherit (cfg) autologin;
            username = hmCfg.home.username;
            fallbackProfileFile =
              if !useUserChroot && shellHandler == null
              then
                pkgs.replaceVars ../scripts/guest-profile.sh {
                  USER_NAME = hmCfg.home.username;
                  PROFILE_DIR = hmCfg.home.profileDirectory;
                }
              else null;
          };
          qemuStaticArgs = qemu.mkHmStaticArgs {inherit cfg pkgs runtimeDir seedIso system;};
          displayArgs = qemu.mkDisplayArgs {
            inherit cfg;
            serialStdio = true;
          };
        in
          runners.mkRunPkg {
            inherit cfg hostName nixglBin pkgs;
            baseImage = "${baseImage}";
            diskSize = "${toString cfg.diskSize}M";
            displayArgsFile = "${pkgs.writeText "hm-vm-display-args-${hostName}" (lib.concatLines displayArgs)}";
            mode = "hm";
            name = "vm-run-${hostName}";
            qemuArgsFile = "${pkgs.writeText "hm-vm-args-${hostName}" (lib.concatLines qemuStaticArgs)}";
            qemuBin = "${pkgs.qemu_kvm}/bin/qemu-kvm";
            qemuImgBin = "${pkgs.qemu_kvm}/bin/qemu-img";
          };
        "vm:reset-${hostName}" = runners.mkResetPkg {
          inherit hostName pkgs;
          inherit (hmConf.config.mod.${moduleName}) storageDir;
          name = "vm-reset-${hostName}";
        };
      };
    };

    builtHmVms = lib.mapAttrsToList mkHmVmPackages hmTargets;
    duplicateHosts =
      map (v: v.hostName) builtHmVms
      |> builtins.groupBy (h: h)
      |> lib.filterAttrs (_: g: builtins.length g > 1)
      |> builtins.attrNames;
  in {
    apps =
      if duplicateHosts != []
      then throw "${moduleName}: duplicate standalone Home-Manager VM hostName(s): ${lib.concatStringsSep ", " duplicateHosts}"
      else
        lib.foldl' (acc: v: acc // v.packages) {} builtHmVms
        |> lib.mapAttrs runners.mkVmApp;
  };
}
