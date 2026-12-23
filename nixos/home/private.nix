{
  config,
  lib,
  pkgs,
  osConfig,
  ...
}:
let
  files = ./files;

  # Everything that holds a name, an address, a key or a secret is written from OpenBao by this command and is not
  # in the repository. See docs/migration/home.md.
  secretsSync = pkgs.writeShellApplication {
    name = "home-secrets-sync";
    runtimeInputs = with pkgs; [
      openbao
      jq
      coreutils
    ];
    text = ''
      claude_sync_template=${files + "/private/claude-sync-config.yaml.in"}
      # Names this machine's own OpenBao paths (kv/workstation/garage-s3-claude-sync-<host_id>).
      host_id=${osConfig.networking.hostName}
    ''
    + builtins.readFile (files + "/private/home-secrets-sync.sh");
  };
in
{
  home.packages = [ secretsSync ];

  # The OpenBao server for every `bao` command in the owner's shells. `bao-login` sets it only for itself, so without
  # this a plain `bao kv get` afterwards tries 127.0.0.1:8200. Not a secret.
  home.sessionVariables.BAO_ADDR = "https://bao.greyrock.io:443";

  xdg.configFile = {
    "git/ignore".source = files + "/git/ignore";
    "gh/config.yml".source = files + "/gh/config.yml";
    "mise/config.toml".source = files + "/mise/config.toml";

    # The public part of the git config; the name, address and signing key come from ~/.config/git/private.
    "git/config".text = ''
      [commit]
      	gpgsign = true
      [core]
      	autocrlf = input
      	excludesfile = ${config.home.homeDirectory}/.config/git/ignore
      [fetch]
      	prune = true
      [gpg]
        format = ssh
      [gpg "ssh"]
      	allowedSignersFile = "${config.home.homeDirectory}/.ssh/allowed_signers"
      [init]
      	defaultBranch = main
      [merge]
        ff = only
      [pull]
      	rebase = true
      [push]
        autoSetupRemote = true
      [rebase]
      	autoStash = true
      [status]
        submoduleSummary = false
      [tag]
      	forceSignAnnotated = true
      	gpgSign = true
      [url "ssh://git@github.com/"]
        pushInsteadOf = https://github.com/
      [include]
      	path = ${config.home.homeDirectory}/.config/git/private
    '';
  };

  home.file = {
    ".claude/hooks/ssh-identity-guard.sh" = {
      source = files + "/claude/ssh-identity-guard.sh";
      executable = true;
    };
    # Read by ssh-identity-guard.sh (python3 comes from nixos/modules/packages.nix).
    ".claude/hooks/shell-skeleton.py".source = files + "/claude/shell-skeleton.py";
    ".local/bin/claude-tank-setup" = {
      source = files + "/bin/claude-tank-setup";
      executable = true;
    };
  }
  // lib.optionalAttrs config.myHome.onePassword {
    ".config/1Password/ssh/agent.toml".source = files + "/1password/agent.toml";
    # The chezmoi template rendered a leading blank line; kept so the parity check is exact.
    ".ssh/config.d/1password_agent".text = "\n" + ''
      Host *
      	IdentityAgent "~/.1password/agent.sock"
    '';
  };
}
