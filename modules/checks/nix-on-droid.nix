{
  lib,
  self,
  ...
}: {
  # Evaluate nixOnDroidConfigurations matching each system in `nix flake check`
  perSystem = {system, ...}: {
    checks =
      self.nixOnDroidConfigurations
      |> lib.filterAttrs (
        _: nodConf:
          nodConf.pkgs.stdenv.hostPlatform.system == system
      )
      |> lib.mapAttrs' (
        name: nodConf:
          # `nodConf.activationPackage` references nix-on-droid's hardcoded prebuilt proot store path
          # (requiring `--impure`), so check the embedded Home-Manager activationPackage purely.
          lib.nameValuePair "nod:${name}" nodConf.config.home-manager.config.home.activationPackage
      );
  };
}
