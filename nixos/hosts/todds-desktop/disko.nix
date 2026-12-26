{ ... }:
{
  # The system disk, declared for disko. The disk is named by its stable by-id path: the machine has a second
  # NVMe disk (Windows) and the nvme0n1/nvme1n1 names can swap between boots, so a /dev/nvmeXn1 path must never
  # be used here. docs/migration/install.md has the checks to run before this layout is applied.
  disko.devices.disk.system = {
    type = "disk";
    device = "/dev/disk/by-id/nvme-Samsung_SSD_990_PRO_2TB_S7KHNJ0L109592Y";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "4G";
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
          # One ext4 volume. No snapshots: Nix generations cover the system, and a backup (not a snapshot on the same
          # disk) is the plan for /home (decisions.md).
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
