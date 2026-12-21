{ lib, ... }:
{
  # Options shared by every module. Feature modules add their own `mySystem.<area>.enable`.
  options.mySystem = {
    user.name = lib.mkOption {
      type = lib.types.str;
      default = "todd";
      description = "The primary user of the machine.";
    };

    # What differs between machines. Modules test a trait, never the hostname.
    traits = {
      gaming = lib.mkEnableOption "the gaming stack and the FFXIV window rules";
      fingerprint = lib.mkEnableOption "fingerprint login for sudo and polkit";
      coolercontrol = lib.mkEnableOption "fan control (it87 driver and CoolerControl)";
      openrgb = lib.mkEnableOption "OpenRGB lighting control";
      onePassword = lib.mkEnableOption "the 1Password desktop app and its SSH agent";
      comin = lib.mkEnableOption "comin: pulling main of the repository and switching to it (never reboots)";
      sshServer = lib.mkEnableOption "key-only SSH logins for the primary user";
      wakeOnLan = lib.mkEnableOption "waking from a magic packet on the wired network";
      homeBackup = lib.mkEnableOption "a daily restic backup of /home to this machine's own bucket on the NAS";
      firefoxAutostart = lib.mkEnableOption "starting Firefox at login";
    };
  };
}
