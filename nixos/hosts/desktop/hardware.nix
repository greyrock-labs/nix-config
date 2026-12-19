{ lib, ... }:
{
  # Facts about this machine: AMD Ryzen 7 9800X3D, NVMe system disk, Realtek r8169 network card, UEFI.
  # The filesystems come from ./disko.nix, so there is nothing to generate at install time.

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-amd" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;
  hardware.enableRedistributableFirmware = true;
}
