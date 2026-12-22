{ ... }:
{
  # The system disk, declared for disko: the machine's only disk, a 1 TB WD_BLACK SN770, named by its stable by-id
  # path (read with `ls -l /dev/disk/by-id/` on the Fedora host, 2026-12-22). docs/migration/install.md has the checks
  # to run before this layout is applied.
  disko.devices.disk.system = {
    type = "disk";
    device = "/dev/disk/by-id/nvme-WD_BLACK_SN770_1TB_24101J810574";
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
          # One ext4 volume. Nothing on the host needs a backup but the Tailscale state, which is carried over by
          # hand; 64 GB of RAM and zram, so no swap partition.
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
}
