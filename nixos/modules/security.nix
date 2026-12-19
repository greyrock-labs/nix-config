{ config, lib, ... }:
let
  cfg = config.mySystem;
  keys = cfg.security.sshAgentAuth.authorizedKeys;
in
{
  options.mySystem.security.sshAgentAuth.authorizedKeys = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = ''
      Public keys that may approve sudo through the SSH agent (the 1Password agent). Empty leaves sudo on
      the password (and the fingerprint, where that trait is set).
    '';
  };

  config = lib.mkMerge [
    # sudo approved by the SSH agent; the password still works when the agent cannot sign. The key file is
    # root-owned (it lives in the Nix store), so the user cannot add keys to it.
    (lib.mkIf (keys != [ ]) {
      security.pam.sshAgentAuth = {
        enable = true;
        authorizedKeysFiles = [ "/etc/ssh/agent-auth-keys" ];
      };
      security.pam.services.sudo.sshAgentAuth = true;
      environment.etc."ssh/agent-auth-keys".text = lib.concatStringsSep "\n" keys + "\n";
    })

    # A fingerprint is accepted first for sudo and for polkit prompts (such as the 1Password unlock); the KDE
    # lock screen already has fingerprint support and the login screen keeps its password.
    (lib.mkIf cfg.traits.fingerprint {
      services.fprintd.enable = true;
      security.pam.services.sudo.fprintAuth = true;
      security.pam.services.polkit-1.fprintAuth = true;
    })
  ];
}
