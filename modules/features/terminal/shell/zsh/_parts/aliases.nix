# Conditional shell aliases and tool environment variables for `feat/terminal/shell/zsh`.
{...}: let
  moduleName = "feat/terminal/shell/zsh";
in {
  flake.homeModules.${moduleName} = {
    config,
    lib,
    osConfig ? null,
    ...
  }: let
    installed =
      config.home.packages
      ++ lib.optionals (osConfig != null) osConfig.environment.systemPackages;
    installedNames = lib.genAttrs (map lib.getName installed) (_: true);
    hasPkg = want: installedNames ? ${want};
  in {
    programs.zsh = {
      sessionVariables = lib.mkMerge [
        (lib.mkIf (!hasPkg "eza") {
          LSCOLORS = "gxBxhxDxfxhxhxhxhxcxcx";
        })
        (lib.mkIf (hasPkg "ov") {
          PAGER = "ov";
        })
      ];

      shellAliases = lib.mkMerge [
        {
          cdf = "cd -P ${config.mod.meta.flakePath}";
          cdfi = "cd -P ${config.mod.meta.nixconfPath}";
        }
        (lib.mkIf (hasPkg "bat") {
          cat = "bat --wrap=never";
        })
        (lib.mkIf (hasPkg "comma") {
          nl = "nix-locate";
          ",," = ", -as";
        })
        (
          if hasPkg "eza"
          then {
            ls = "eza --icons=always --sort=type";
            la = "eza --icons=always --sort=type -a";
            ll = "eza --icons=always --sort=type -al --git --header";
            lt = "eza --icons=always --sort=type -T";
            lT = "eza --icons=always --sort=type -lT --git --header";
            lc = "eza --icons=always --code";
          }
          else {
            ls = "ls -Fh";
            la = "ls -Fha";
            ll = "ls -Fhal";
            lt = "tree";
            lT = "tree -CpDh | sed -e 's/\\(.*\\)\\[\\([^]]*\\)\\]/\\2 \\1/'";
          }
        )
        (lib.mkIf (hasPkg "git") {
          cdr = "cd $(git rev-parse --show-toplevel)";
        })
        (lib.mkIf (hasPkg "neovim") {
          vi = "nvim";
        })
        (lib.mkIf (hasPkg "nh") {
          nf = "nh search";
        })
        (lib.mkIf (hasPkg "tmux") {
          tl = "tmux list-sessions";
          td = "tmux detach";
          ts = "tmux new -s";
          tt = "tmux attach -t";
          tR = "tmux attach";
        })
      ];
    };
  };
}
