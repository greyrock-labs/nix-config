{ ... }:
{
  # The system disk, declared for disko, as on todds-desktop. The id is a placeholder that names no disk, so disko stops
  # instead of wiping one: put the disk's own by-id path here before the install, never a /dev/nvmeXn1 path (the names can
  # swap between boots). docs/migration/install.md has the checks to run before this layout is applied.
  disko.devices.disk.system = {
    type = "disk";
    device = "/dev/disk/by-id/PLACEHOLDER-andys-desktop-system-disk";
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
          # LUKS2 from the install on: disko asks for the recovery passphrase. The boot asks for it too until the TPM is
          # enrolled, which comes after Secure Boot (docs/migration/disk-encryption.md#andys-desktop).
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
