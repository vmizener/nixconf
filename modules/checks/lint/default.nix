# Module & option contract checks evaluated by `nix flake check`.
{
  inputs,
  lib,
  self,
  ...
} @ flake: {
  perSystem = {
    options,
    pkgs,
    system,
    ...
  }: {
    checks."lint:modules" = let
      checks = import ./_lib/checks.nix {inherit lib;};
      nixdOpts = self.nixdOptions.${system};
      featNixos = lib.filterAttrs (k: _: lib.hasPrefix "feat/" k) self.nixosModules;
      featHm = lib.filterAttrs (k: _: lib.hasPrefix "feat/" k) self.homeModules;

      allNixosEval = inputs.nixpkgs.lib.nixosSystem {
        modules =
          [
            {
              system.stateVersion = "25.11";
              nixpkgs.hostPlatform = system;
            }
            self.nixosModules."common"
          ]
          ++ builtins.attrValues featNixos;
      };

      allHmEval = inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules =
          [
            {
              home.username = "options";
              home.homeDirectory = "/home/options";
              assertions = lib.mkForce [];
              warnings = lib.mkForce [];
            }
            self.homeModules."common"
          ]
          ++ builtins.attrValues featHm;
      };

      errors = builtins.deepSeq allHmEval.config.mod.meta.contracts (lib.concatLists [
        (checks.checkSiteNamespaces {inherit flake;})
        (checks.checkModuleExports {inherit flake nixdOpts options;})
        (checks.checkModOptionNamespaces {inherit nixdOpts;})
        (checks.checkModImported {inherit allHmEval allNixosEval self;})
        (checks.checkMetaContracts {inherit allHmEval self;})
        (checks.checkCrossFeatRefs {inherit allHmEval allNixosEval;})
        (checks.checkLibContracts {})
      ]);
    in
      if errors == []
      then pkgs.emptyFile
      else throw "Module drift detected:\n- ${lib.concatStringsSep "\n- " errors}";
  };
}
