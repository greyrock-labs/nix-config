{ config, lib, ... }:
let
  cfg = config.mySystem;
in
{
  config = lib.mkIf cfg.traits.sshServer {
    # Key-only SSH logins for the primary user, with two keys: the owner's personal one and the key of his agent account
    # tank, the same files home-ops authorizes on its hosts (ansible/todd.pub, ansible/tank.pub). Public keys are safe
    # to publish. The firewall opens port 22.
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
        AllowUsers = [ cfg.user.name ];
      };
    };
    users.users.${cfg.user.name}.openssh.authorizedKeys.keyFiles = [
      ../keys/todd.pub
      ../keys/tank.pub
    ];
  };
}
