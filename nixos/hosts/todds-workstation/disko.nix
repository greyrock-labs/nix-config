{ ... }:
{
  # The system disk, declared for disko: the machine's only disk, a 1 TB WD_BLACK SN770, named by its stable by-id
  # path as on every host. docs/migration/install.md has the checks to run before this layout is applied.
  disko.devices.disk.system = {
    type = "disk";
    device = "/dev/disk/by-id/nvme-WD_BLACK_SN770_1TB_22472N801099";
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
          # One ext4 volume, as on the desktop: Nix generations cover the system, the restic backup covers /home.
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
