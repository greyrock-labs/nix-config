{
  config,
  lib,
  ...
}:
let
  cfg = config.mySystem;
  keys = cfg.security.sshAgentAuth.authorizedKeys;
in
{
  options.mySystem.security.sshAgentAuth = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = cfg.traits.onePassword && cfg.user.name == cfg.admin.name;
      defaultText = lib.literalMD "on where 1Password is and the primary user is the administrator";
      description = ''
        Approve sudo through the SSH agent, which is the 1Password agent, so it is on wherever 1Password is and the administrator uses it. The keys
        are read from the root-owned file /etc/ssh/agent-auth-keys. Leave `authorizedKeys` empty and install that
        file once by hand (docs/migration/install.md) to keep the public key out of this repository.
      '';
    };
    authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Public keys written to /etc/ssh/agent-auth-keys by the configuration. Setting any enables the agent
        approval. Empty leaves the file alone, so a root-installed one stays.
      '';
    };
  };

  config = lib.mkMerge [
    # Passwordless sudo on the desktops for wheel: the primary user and the administrator (servers: server.nix). sudo
    # then skips PAM authentication, so the agent rule for sudo below only matters with this off.
    (lib.mkIf cfg.traits.desktop {
      security.sudo.wheelNeedsPassword = false;
    })

    # sudo approved by the SSH agent; the password still works when the agent cannot sign. The
    # key file must stay root-owned: a file the user could write would let any process of the user add a key and
    # approve sudo.
    (lib.mkIf (cfg.security.sshAgentAuth.enable || keys != [ ]) {
      security.pam.sshAgentAuth = {
        enable = true;
        authorizedKeysFiles = [ "/etc/ssh/agent-auth-keys" ];
      };
      security.pam.services.sudo.sshAgentAuth = true;
    })
    (lib.mkIf (keys != [ ]) {
      environment.etc."ssh/agent-auth-keys".text = lib.concatStringsSep "\n" keys + "\n";
    })
  ];
}
