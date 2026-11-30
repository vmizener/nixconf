# NixOS XFCE desktop manager, X11 server, and built-in `common/handlers` registration for `feat/desktop/manager/xfce`.
{...}: let
  moduleName = "feat/desktop/manager/xfce";
in {
  flake.nixosModules.${moduleName} = {
    config,
    pkgs,
    utils,
    ...
  }: let
    hasPkg = pkg:
      utils.disablePackageByName pkg config.environment.xfce.excludePackages;
    hasParole = hasPkg pkgs.parole;
  in {
    mod = {
      meta.imported = [moduleName];
      "common/handlers".add = {
        terminal.xfce4-terminal = {
          enable = hasPkg pkgs.xfce4-terminal;
          priority = 200;
          label = "Xfce Terminal";
          desktop = "xfce4-terminal.desktop";
          cmd = ["xfce4-terminal"];
        };
        fileManager.thunar = {
          enable = config.programs.thunar.enable;
          priority = 200;
          label = "Thunar";
          desktop = "thunar.desktop";
          cmd = ["thunar"];
        };
        editor.mousepad = {
          enable = hasPkg pkgs.mousepad;
          priority = 200;
          label = "Mousepad";
          desktop = "org.xfce.mousepad.desktop";
          cmd = ["mousepad"];
        };
        imageViewer.ristretto = {
          enable = hasPkg pkgs.ristretto;
          priority = 200;
          label = "Ristretto";
          desktop = "org.xfce.ristretto.desktop";
          cmd = ["ristretto"];
        };
        audioPlayer.parole = {
          enable = hasParole;
          priority = 200;
          label = "Parole";
          desktop = "org.xfce.Parole.desktop";
          cmd = ["parole"];
        };
        videoPlayer.parole = {
          enable = hasParole;
          priority = 200;
          label = "Parole";
          desktop = "org.xfce.Parole.desktop";
          cmd = ["parole"];
        };
      };
    };
    services.xserver = {
      enable = true;
      desktopManager = {
        xfce.enable = true;
        xterm.enable = false;
      };
      displayManager.startx.enable = true;
    };
  };
}
