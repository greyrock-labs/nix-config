{
  config,
  lib,
  pkgs,
  ...
}:
{
  # What the CachyOS packages and units provided, as NixOS options (the target column of docs/migration/packages.md).
  # Hardware and system services of the desktops; servers have their own baseline (nixos/modules/server.nix).
  config = lib.mkIf config.mySystem.traits.desktop {
    hardware.bluetooth.enable = true;
    hardware.enableRedistributableFirmware = true;
    hardware.usb-modeswitch.enable = true;
    services.hardware.bolt.enable = true;

    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };

    services.avahi = {
      enable = true;
      nssmdns4 = true;
    };
    # CUPS; network printers are found through Avahi and print driverless over IPP, so no drivers are listed
    services.printing.enable = true;
    # Network scanners, driverless over eSCL; sane-airscan replaces SANE's own escl backend, which would list them twice
    hardware.sane = {
      enable = true;
      extraBackends = [ pkgs.sane-airscan ];
      disabledDefaultBackends = [ "escl" ];
    };
    networking.modemmanager.enable = true;
    services.geoclue2.enable = true;
    services.fwupd.enable = true;
    services.power-profiles-daemon.enable = true;
    services.upower.enable = true;
    services.locate = {
      enable = true;
      package = pkgs.plocate;
    };
    services.fstrim.enable = true;
    systemd.oomd.enable = true;

    # ufw on CachyOS; the NixOS firewall does the same job
    networking.firewall.enable = true;
    networking.networkmanager.plugins = [ pkgs.networkmanager-openvpn ];
    environment.systemPackages = [ pkgs.xl2tpd ];

    virtualisation.podman = {
      enable = true;
      dockerCompat = true;
    };

    programs.kdeconnect.enable = true;
  };
}
