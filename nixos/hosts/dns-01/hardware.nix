{ lib, ... }:
{
  # Facts about this machine, read on the Fedora host on 2026-12-22 (hostnamectl, lsblk, /sys/bus/pci/devices, free,
  # nproc, ip -br link): Intel NUC13ANHi5 (Core i5-1340P, 16 threads), 64 GB, one SATA SSD (INTEL SSDSC2BB800G4, 800 GB) on
  # AHCI, one Intel I226-V 2.5GbE port (igc, enp85s0), Thunderbolt, UEFI with Secure Boot off.
  # Its JetKVM moved to the Home Assistant machine on 2027-01-02.
  # The filesystems come from ./disko.nix.

  boot.initrd.availableKernelModules = [
    "ahci"
    "xhci_pci"
    "thunderbolt"
    "usbhid"
    "usb_storage"
    "uas"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-intel" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault true;
  hardware.enableRedistributableFirmware = true;
}
