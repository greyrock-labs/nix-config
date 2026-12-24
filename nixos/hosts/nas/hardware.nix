{ lib, ... }:
{
  # Facts about this machine, read on TrueNAS on 2026-12-24: ASRock Rack X570D4U-2L2T with a BMC, Ryzen 5 5600G (12 threads),
  # 64 GB, one NVMe SSD for the system, the pools' disks on a Broadcom SAS9305-24i (mpt3sas) and the board's AHCI ports, two
  # X550 10 GbE ports (ixgbe) and two I210 ports (igb), UEFI. The system disk is in ./disko.nix; the pools are never
  # partitioned or formatted from here.

  boot.initrd.availableKernelModules = [
    "nvme"
    "ahci"
    "mpt3sas"
    "xhci_pci"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.kernelModules = [
    "kvm-amd"
    # The disks' temperatures in hwmon: CoolerControl drives the chassis fans from them.
    "drivetemp"
  ];

  # The id TrueNAS imported the pools with, so they import here without -f.
  networking.hostId = "4baf7f2e";

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;
  hardware.enableRedistributableFirmware = true;
}
