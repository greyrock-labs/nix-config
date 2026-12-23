{ lib, ... }:
{
  # The same machine as todds-desktop but for the graphics card, an RTX 4090 (owner, 2026-12-23): AMD CPU, NVMe system disk,
  # UEFI. Not read from the machine yet; compare with `nixos-generate-config --show-hardware-config` at the install.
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
