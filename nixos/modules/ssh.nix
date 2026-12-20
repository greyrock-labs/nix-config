{ config, lib, ... }:
let
  cfg = config.mySystem;
in
{
  config = lib.mkIf cfg.traits.sshServer {
    # Key-only SSH logins for the primary user. The key is the owner's personal one, the same file home-ops
    # authorizes on its hosts (ansible/todd.pub); a public key is safe to publish. The firewall opens port 22.
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
        AllowUsers = [ cfg.user.name ];
      };
    };
    users.users.${cfg.user.name}.openssh.authorizedKeys.keyFiles = [ ../keys/todd.pub ];
  };
}
