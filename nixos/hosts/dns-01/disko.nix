{ ... }:
{
  # The system disk, declared for disko: the machine's only disk, an 800 GB Intel SATA SSD, named by its stable by-id
  # path (read with `ls -l /dev/disk/by-id/` on the Fedora host, 2026-12-22). Its Fedora layout (BIOS boot, ESP, xfs)
  # is replaced.
  disko.devices.disk.system = {
    type = "disk";
    device = "/dev/disk/by-id/ata-INTEL_SSDSC2BB800G4_PHWL4343005F800RGN";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };

        root = {
          size = "100%";
          # One ext4 volume. The state to keep (Technitium, Kea's leases) is carried over by
          # hand; 64 GB of RAM and zram, so no swap partition.
          # LUKS2, encrypted in place (docs/migration/disk-encryption.md). The TPM unlocks it while the Secure Boot state is
          # the enrolled one; otherwise the boot asks for the recovery passphrase.
          content = {
            type = "luks";
            name = "cryptroot";
            settings = {
              allowDiscards = true;
              crypttabExtraOpts = [ "tpm2-device=auto" ];
            };
            content = {
              type = "filesystem";
              format = "ext4";
              extraArgs = [
                "-L"
                "nixos"
              ];
              mountpoint = "/";
              mountOptions = [ "noatime" ];
            };
          };
        };
      };
    };
  };
}
