/*
  feat/io/input-actions

Enables the Input Actions utility for binding keyboard,
mouse, touchpad, and touchscreen actions to system actions.

Note that the homeModule depends on the nixosModule.

Exposes:

- flake.nixosModules."feat/io/input-actions":
- flake.homeModules."feat/io/input-actions":
*/
{inputs, ...}: let
  moduleName = "feat/io/input-actions";
in {
  flake.nixosModules.${moduleName} = {pkgs, ...}: let
    system = pkgs.stdenv.hostPlatform.system;
    inputactions-ctl = inputs.inputactions-ctl.packages.${system}.default;
    inputactions-standalone = inputs.inputactions-standalone.packages.${system}.default;
  in {
    mod.meta.imported = [moduleName];
    hardware.uinput.enable = true;
    environment.systemPackages = [
      inputactions-ctl
      inputactions-standalone
    ];

    systemd.services = {
      inputactionsd = {
        description = "inputactionsd gesture daemon (root)";
        wantedBy = ["multi-user.target"];
        after = ["network.target"];
        serviceConfig = {
          ExecStart = "${inputactions-standalone}/bin/inputactionsd";
          Restart = "on-failure";
        };
      };
    };
  };
  flake.homeModules.${moduleName} = {pkgs, ...}: let
    system = pkgs.stdenv.hostPlatform.system;
    inputactions-standalone = inputs.inputactions-standalone.packages.${system}.default;
  in {
    mod.meta = {
      imported = [moduleName];
      contracts = {
        hosts = ["nixos"];
        pairedOn = ["nixos"];
      };
    };
    systemd.user.services = {
      inputactions-client = {
        Install = {
          WantedBy = ["graphical-session.target"];
        };
        Unit = {
          Description = "inputactions-client autostart";
          After = ["inputactionsd.service"];
          PartOf = ["graphical-session.target"];
        };
        Service = {
          ExecStart = "${inputactions-standalone}/bin/inputactions-client";
          Restart = "on-failure";
        };
      };
    };
  };
}
