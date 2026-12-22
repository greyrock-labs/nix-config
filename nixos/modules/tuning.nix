{ config, lib, ... }:
{
  # The memory, writeback and shutdown tweaks of CachyOS's `cachyos-settings` package, which both machines ran before
  # NixOS (docs/migration/README.md). Desktops only; servers keep the NixOS defaults.
  config = lib.mkIf config.mySystem.traits.desktop {
    # zram may grow to the size of RAM; it is used only under memory pressure (zram-generator.conf).
    zramSwap.memoryPercent = 100;

    boot.kernel.sysctl = {
      # Swap is compressed RAM, so swapping idle pages out is cheaper than dropping file cache; CachyOS raises this
      # to 150 once zram is up (30-zram.rules).
      "vm.swappiness" = 150;
      # Read ahead from swap only helps a disk, not zram.
      "vm.page-cluster" = 0;
      # Keep directory and inode caches longer.
      "vm.vfs_cache_pressure" = 50;
      # Flush dirty pages sooner and in smaller batches, so a large download or install does not stall on writeback.
      "vm.dirty_ratio" = 10;
      "vm.dirty_background_ratio" = 3;
      # No NMI lockup detector waking every CPU.
      "kernel.nmi_watchdog" = 0;
    };

    # Huge pages are compacted in the background instead of stalling the allocating program (thp.conf).
    systemd.tmpfiles.rules = [ "w! /sys/kernel/mm/transparent_hugepage/defrag - - - - defer+madvise" ];

    # Unused hardware watchdog drivers (blacklist.conf).
    boot.blacklistedKernelModules = [
      "iTCO_wdt"
      "sp5100_tco"
      "wdat_wdt"
    ];

    # A stuck service delays shutdown by 10 seconds, not 90 (00-timeout.conf, system and user managers).
    systemd.settings.Manager.DefaultTimeoutStopSec = "10s";
    systemd.user.settings.Manager.DefaultTimeoutStopSec = "10s";
  };
}
