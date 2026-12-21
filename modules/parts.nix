{
  inputs,
  lib,
  ...
}: {
  imports = [
    inputs.git-hooks-nix.flakeModule
    inputs.treefmt-nix.flakeModule
  ];

  options.flake = {
    # Automatically merge homeModules, similar to nixosModules
    homeModules = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.deferredModule;
      default = {};
      description = "Home-manager modules";
    };

    # Automatically merge homeConfigurations, similar to nixosConfigurations
    homeConfigurations = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.raw;
      default = {};
      description = "Home-manager configurations";
    };

    # Automatically merge nixOnDroidModules, similar to homeModules
    nixOnDroidModules = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.deferredModule;
      default = {};
      description = "Nix-on-Droid modules";
    };

    # Automatically merge nixOnDroidConfigurations, similar to homeConfigurations
    nixOnDroidConfigurations = lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.raw;
      default = {};
      description = "Nix-on-Droid configurations";
    };
  };

  config = {
    # Enable debug options
    debug = true;

    # Declare supported systems
    systems = [
      "x86_64-linux"
      "aarch64-linux"
    ];

    # Expose schemas output from flake-schemas
    # (this doesn't work; pending https://github.com/NixOS/nix/pull/8892)
    flake.schemas = inputs.flake-schemas.schemas;

    # Define standard formatter & pre-commit hooks
    perSystem = {system, ...}: {
      _module.args.pkgs = lib.mkDefault inputs.nixpkgs.legacyPackages.${system};

      treefmt = {
        projectRootFile = "flake.nix";
        programs = {
          alejandra.enable = true;
          black.enable = true;
          shfmt.enable = true;
          stylua = {
            enable = true;
            settings = {
              indent_type = "Spaces";
              indent_width = 2;
            };
          };
        };
      };

      pre-commit = {
        check.enable = true;
        settings.hooks = {
          nixf-diagnose.enable = true;
          shellcheck = {
            enable = true;
            exclude_types = ["zsh"];
          };
          treefmt.enable = true; # Format check
        };
      };
    };
  };
}
