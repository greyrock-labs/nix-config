{ config, lib, ... }:
let
  cfg = config.mySystem;
  keys = cfg.security.sshAgentAuth.authorizedKeys;
in
{
  options.mySystem.security.sshAgentAuth = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = cfg.traits.onePassword;
      defaultText = lib.literalExpression "config.mySystem.traits.onePassword";
      description = ''
        Approve sudo through the SSH agent, which is the 1Password agent, so it is on wherever 1Password is. The keys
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
    # sudo approved by the SSH agent; the fingerprint and the password still work when the agent cannot sign. The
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

    # A fingerprint is accepted first for sudo and for polkit prompts (such as the 1Password unlock); the KDE
    # lock screen already has fingerprint support. fprintd turns it on for every PAM service by default, so `login`
    # (which the Plasma login screen and the console use) opts out: a fingerprint match there ends authentication
    # before pam_kwallet5 sees the password, and KDE Wallet stays locked for the session.
    (lib.mkIf cfg.traits.fingerprint {
      services.fprintd.enable = true;
      security.pam.services.sudo.fprintAuth = true;
      security.pam.services.polkit-1.fprintAuth = true;
      security.pam.services.login.fprintAuth = false;
    })
  ];
}
