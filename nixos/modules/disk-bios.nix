{ config, lib, ... }:
let
  cfg = config.mySystem.disk.bios;
in
{
  # The system disk of a machine that boots from BIOS, not UEFI: the RackNerd VPSs (docs/servers/README.md, "VPS
  # checks"). GRUB on a GPT disk with a 1 MiB BIOS boot partition (EF02) for its core image, as three of the four VPSs
  # already boot from SeaBIOS; disko writes a new table, so a disk that has MBR today gets GPT too. disko's MBR type
  # (`table`) is legacy and warns. disko sets boot.loader.grub.devices to the disk that holds the EF02 partition.
  options.mySystem.disk.bios = {
    enable = lib.mkEnableOption "a BIOS-booted system disk: GRUB, a BIOS boot partition, swap and one ext4 volume";
    device = lib.mkOption {
      type = lib.types.str;
      default = "/dev/vda";
      description = "The system disk. The VPSs have one virtio disk, /dev/vda, and no by-id name with a serial.";
    };
    swapSize = lib.mkOption {
      type = lib.types.str;
      default = "4G";
      description = ''
        Size of the swap partition, beside zram. The 2 GiB VPSs evaluate the flake themselves (comin), so the
        partition is larger than the 1 GiB Fedora IoT has; adjust once the first VPS's evaluation is measured.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.loader.grub.enable = true;
    # comin adds a generation for every deployment (nixos/modules/comin.nix); keep GRUB's menu short.
    boot.loader.grub.configurationLimit = lib.mkDefault 10;

    disko.devices.disk.main = {
      type = "disk";
      inherit (cfg) device;
      content = {
        type = "gpt";
        partitions = {
          boot = {
            size = "1M";
            type = "EF02";
            priority = 1;
          };

          swap = {
            size = cfg.swapSize;
            priority = 2;
            content.type = "swap";
          };

          root = {
            size = "100%";
            priority = 3;
            # One ext4 volume; /boot is a directory on it, which GRUB reads. No snapshots, as on the desktops.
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
