{ lib, modulesPath, ... }:
{
  # Facts about this machine, read on the Fedora host on 2026-12-22 (hostnamectl, lsmod, ip, /proc/meminfo, lsblk): a
  # KVM guest (QEMU i440FX + PIIX, SeaBIOS, no /sys/firmware/efi), 2 vCPUs, 1953 MiB, one 35 GiB virtio disk /dev/vda,
  # one virtio network interface (ens3). The disk comes from nixos/modules/disk-bios.nix.
  imports = [ (modulesPath + "/profiles/qemu-guest.nix") ];

  boot.initrd.availableKernelModules = [
    "ata_piix"
    "uhci_hcd"
    "virtio_pci"
    "virtio_blk"
    "sr_mod"
  ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
