{ lib, ... }:
{
  # Facts about this machine, read on the Fedora host on 2026-12-22: Supermicro A2SDi-4C-HLN4F, Atom C3558 (4 cores),
  # 64 GB, one NVMe system disk (WD_BLACK SN770 1TB), four Intel X553 10GbE ports (ixgbe, eno1 to eno4; only eno1 is
  # cabled), ASPEED BMC (kvm-tailscale-exit-01, 10.1.20.21), UEFI. The filesystems come from ./disko.nix.

  boot.initrd.availableKernelModules = [
    "nvme"
    "ahci"
    "xhci_pci"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-intel" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault true;
  hardware.enableRedistributableFirmware = true;
}
