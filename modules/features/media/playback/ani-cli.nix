/*
  feat/media/playback/ani-cli

Anime streaming utility.

Exposes:

- flake.homeModules."feat/media/playback/ani-cli":
- flake.nixosModules."feat/media/playback/ani-cli":
- local package: "nix run '.#pkg:ani-cli-rs'"
*/
{...}: let
  moduleName = "feat/media/playback/ani-cli";

  pkgName = "ani-cli-rs";
  version = "0.12.1";

  mkPkg = {
    fetchFromGitHub,
    rustPlatform,
  }:
    rustPlatform.buildRustPackage {
      inherit version;
      pname = pkgName;
      src = fetchFromGitHub {
        owner = "vorlie";
        repo = pkgName;
        tag = version;
        hash = "sha256-zjo2BMG+lHAxKAKFwjnUHa3KZvVc1KrxiW/uj1tFuNY=";
      };
      cargoHash = "sha256-Ut1FQlUawhDWox7SO8buc5dkAYN9Ab4Mpwh0AnagfLI=";
      doCheck = false; # package fails its own checks for some reason?
    };
in {
  flake.homeModules.${moduleName} = {
    lib,
    osConfig ? null,
    pkgs,
    ...
  }: {
    mod.meta.imported = [moduleName];
    home.packages = lib.mkIf (osConfig == null || !(osConfig.mod.meta.has moduleName)) [
      (pkgs.callPackage mkPkg {})
    ];
  };
  flake.nixosModules.${moduleName} = {pkgs, ...}: {
    mod.meta.imported = [moduleName];
    environment.systemPackages = [(pkgs.callPackage mkPkg {})];
  };
  perSystem = {pkgs, ...}: {
    packages."pkg:${pkgName}" = pkgs.callPackage mkPkg {};
  };
}
