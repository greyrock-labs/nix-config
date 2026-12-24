{ ... }:
{
  # The system disk, declared for disko: the NVMe SSD TrueNAS booted from, named by its stable by-id
  # path (read on TrueNAS, 2026-12-24). Its TrueNAS layout (BIOS boot, ESP, boot-pool) was replaced. Only this disk is
  # listed: disko never touches the pools' disks.
  disko.devices.disk.system = {
    type = "disk";
    device = "/dev/disk/by-id/nvme-SAMSUNG_MZ1LB1T9HALS-00007_S436NA0N765111";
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
          # One ext4 volume. What has to survive an install is on the pools; 64 GB of RAM and
          # zram, so no swap partition.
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
