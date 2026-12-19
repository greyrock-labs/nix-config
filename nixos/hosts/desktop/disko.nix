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
          content = {
            type = "btrfs";
            extraArgs = [
              "-L"
              "nixos"
            ];
            # Same shape and options as the CachyOS install: one btrfs volume, zstd level 1.
            subvolumes =
              let
                options = [
                  "compress=zstd:1"
                  "noatime"
                ];
              in
              {
                "@" = {
                  mountpoint = "/";
                  mountOptions = options;
                };
                "@home" = {
                  mountpoint = "/home";
                  mountOptions = options;
                };
                "@nix" = {
                  mountpoint = "/nix";
                  mountOptions = options;
                };
                "@log" = {
                  mountpoint = "/var/log";
                  mountOptions = options;
                };
              };
          };
        };
      };
    };
  };
}
