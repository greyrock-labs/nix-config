{ config, lib, ... }:
{
  config = lib.mkIf config.mySystem.traits.autoUpgrade {
    # Applies main of the repository on Forgejo: every merged pull request reaches the machine within the hour,
    # mostly as downloads, because CI builds the configuration and pushes it to the cache (nixos/global.nix). It
    # builds what flake.lock on main pins and never updates inputs itself; those arrive through Renovate's pull
    # requests. `systemctl start nixos-upgrade` applies at once; `journalctl -u nixos-upgrade` shows the last run.
    system.autoUpgrade = {
      enable = true;
      # The flake names each configuration after its host (flake.nix, mkHost).
      flake = "git+https://git.greyrock.io/greyrock-labs/nix-config#${config.networking.hostName}";
      operation = "switch";
      # Never reboots: a new kernel or initrd waits for the owner's next reboot.
      allowReboot = false;
      # --upgrade only matters for channels; with a flake the lock file decides.
      upgrade = false;
      dates = "hourly";
      randomizedDelaySec = "5min";
      # A run missed while the machine was off happens at the next boot.
      persistent = true;
    };
  };
}
