{
  config,
  lib,
  pkgs,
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
    # then skips PAM authentication, so the agent and fingerprint rules for sudo below only matter with this off.
    (lib.mkIf cfg.traits.desktop {
      security.sudo.wheelNeedsPassword = false;
    })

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
    #
    # Over SSH nobody is at the reader, so sudo skips the fingerprint when it runs in a remote logind session: the
    # check exits 0 for such a session and `success=1` jumps over pam_fprintd, leaving the agent and the password.
    # Local terminals run under the user manager, not in a session scope, and keep the fingerprint.
    (lib.mkIf cfg.traits.fingerprint {
      services.fprintd.enable = true;
      security.pam.services.sudo.fprintAuth = true;
      security.pam.services.sudo.rules.auth.fprintd-skip-remote = {
        order = config.security.pam.services.sudo.rules.auth.fprintd.order - 10;
        control = "[success=1 default=ignore]";
        modulePath = "${config.security.pam.package}/lib/security/pam_exec.so";
        args = [
          "quiet"
          "${pkgs.writeShellScript "pam-session-is-remote" ''
            # pam_exec runs this as a child of sudo; find sudo's logind session from its cgroup.
            [[ $(< /proc/$PPID/cgroup) =~ /session-([^/]+)\.scope ]] || exit 1
            [[ $(${config.systemd.package}/bin/loginctl show-session "''${BASH_REMATCH[1]}" -p Remote --value) == yes ]]
          ''}"
        ];
      };
      security.pam.services.polkit-1.fprintAuth = true;
      security.pam.services.login.fprintAuth = false;
    })
  ];
}
