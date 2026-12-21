{ lib, ... }:
{
  # Facts about this machine: Intel NUC 12 Pro (NUC12WSKi7), Core i7-1260P with Iris Xe graphics, one NVMe system
  # disk, Intel I225-V wired and AX211 wireless network, Thunderbolt, UEFI.
  # The filesystems come from ./disko.nix, so there is nothing to generate at install time.

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "thunderbolt"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-intel" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault true;
  hardware.enableRedistributableFirmware = true;
}
