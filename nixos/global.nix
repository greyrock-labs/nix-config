{ config, ... }:
{
  # Baseline for every machine. Features live in ./modules and are switched on per host.

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    trusted-users = [
      "root"
      "@wheel"
    ];
    warn-dirty = false;

    # The binary cache (docs/cache.md). If it is unreachable Nix gives up on it after the connect
    # timeout, and `fallback` builds locally when a download from it fails midway.
    extra-substituters = [ "https://niks3.greyrock.io" ];
    extra-trusted-public-keys = [ "nix-cache-1:m/5YtOVRteRxabEaud00zjL6Te1XC3NoQI1Gl0Ke1iI=" ];
    fallback = true;
  };

  nixpkgs.config.allowUnfree = true;

  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  # Servers use systemd-networkd (nixos/modules/server.nix).
  networking.networkmanager.enable = config.mySystem.traits.desktop;

  # Compressed swap in RAM, as on the CachyOS install; no swap partition.
  zramSwap.enable = true;
}
