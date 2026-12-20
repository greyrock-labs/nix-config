{
  config,
  lib,
  pkgs,
  ...
}:
let
  files = ./files;
  # Machines that run the 1Password desktop app use its SSH agent (the old dotfiles tested for the binary).
  onePassword = config.myHome.onePassword;
in
{
  options.myHome.onePassword = lib.mkEnableOption "the 1Password SSH agent socket in the shell environment";

  config = {
    # The tools the shell and terminal files below call. Everything else the dotfiles used to start from mise
    # (kubectl-switch, fjo, rcp and the other `github:` and `npm:` tools) stays with mise; see docs/migration/home.md.
    home.packages = with pkgs; [
      atuin
      bat
      eza
      ghostty
      hwatch
      k9s
      krew
      kubecolor
      neovim
      rtk
      starship
      yamllint
    ];

    programs.fish = {
      enable = true;
      shellInit = builtins.readFile (files + "/fish/config.fish");
      plugins = [
        {
          name = "done";
          inherit (pkgs.fishPlugins.done) src;
        }
        {
          name = "autopair";
          inherit (pkgs.fishPlugins.autopair) src;
        }
        {
          name = "puffer";
          inherit (pkgs.fishPlugins.puffer) src;
        }
      ];
    };

    # The old fisher plugin kidonng/zoxide.fish wrapped `zoxide init`; home-manager does the same.
    programs.zoxide.enable = true;

    xdg.configFile = {
      # conf.d/ and functions/ are the files from the dotfiles, byte for byte, except where a chezmoi template computed
      # a value (generated below). Recursive, so the generated files sit beside them. config.fish is written by
      # home-manager (plugins, session variables); the dotfiles' own config.fish is its `shellInit` above.
      "fish/distro-defaults.fish".source = files + "/fish/distro-defaults.fish";
      "fish/conf.d" = {
        source = files + "/fish/conf.d";
        recursive = true;
      };
      "fish/functions" = {
        source = files + "/fish/functions";
        recursive = true;
      };

      # Templates in the dotfiles
      "fish/conf.d/00-env.fish".text = ''
        set -gx XDG_CONFIG_HOME $HOME/.config
        set -gx XDG_DATA_HOME $HOME/.local/share

        set -gx LANG "en_US.utf-8"

        set -gx VISUAL vim
        set -gx EDITOR vim
        set -gx KUBE_EDITOR vim

        ${lib.optionalString onePassword "set -gx SSH_AUTH_SOCK \"$HOME/.1password/agent.sock\"\n"}fish_add_path --global --prepend $HOME/.local/bin
      '';
      "fish/conf.d/eza.fish".text = ''
        if type -q eza
          alias ls="${lib.getExe pkgs.eza} --group --icons always"
          alias ll="${lib.getExe pkgs.eza} --group --icons always -l"
          alias la="${lib.getExe pkgs.eza} --group --icons always -a"
          alias lt="${lib.getExe pkgs.eza} --group --icons always --tree"
          alias lla="${lib.getExe pkgs.eza} --group --icons always -la"
        end
      '';

      "atuin/config.toml".source = files + "/atuin/config.toml";
      "starship.toml".source = files + "/starship.toml";
      "bat" = {
        source = files + "/bat";
        recursive = true;
      };
      "curl/.curlrc".source = files + "/curl/curlrc";
      "ghostty" = {
        source = files + "/ghostty";
        recursive = true;
      };
      "k9s" = {
        source = files + "/k9s";
        recursive = true;
      };
      "krewfile/krewfile".source = files + "/krewfile/krewfile";
      "nvim" = {
        source = files + "/nvim";
        recursive = true;
      };
      "rtk/config.toml".source = files + "/rtk/config.toml";
      "yamllint/config".source = files + "/yamllint/config";
    };
  };
}
