{ config, lib, ... }:
let
  cfg = config.mySystem;
in
{
  config = lib.mkIf cfg.traits.onePassword {
    programs._1password.enable = true;
    programs._1password-gui = {
      enable = true;
      # Lets the app unlock with the system login and talk to the browser extension
      polkitPolicyOwners = [ cfg.user.name ];
    };
  };
}
