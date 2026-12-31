{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.dns;
  root = pkgs.callPackage ../../../pkgs/netbootxyz-snponly/package.nix { };
in
{
  # netboot.xyz for PXE clients (dns-01 only): Kea's VLAN 10 and 20 subnets send them to next-server, this host's first
  # address, for `netboot.xyz-snponly.efi` (../kea/kea-base.json), which then loads its menus from boot.netboot.xyz. Only that
  # file is served, over TFTP (docs/servers/README.md, "Decisions"); home-ops docker/dns-01/08-netbootxyz ran the whole
  # netboot.xyz image (menus, web UI) for it. As there, dnsmasq serves TFTP only (no DNS, no DHCP) and answers every
  # transfer from port 69 (`tftp-single-port`), so a client on VLAN 10 needs nothing but its request to port 69 to pass
  # office-gw; atftpd and tftp-hpa answer from a new port per transfer.
  options.mySystem.traits.netboot = lib.mkEnableOption "netboot.xyz's UEFI boot file over TFTP for PXE clients";

  config = lib.mkIf config.mySystem.traits.netboot {
    assertions = [
      {
        assertion = config.mySystem.traits.dns;
        message = "mySystem.traits.netboot needs mySystem.traits.dns (Kea names this host as next-server).";
      }
    ];

    networking.firewall.allowedUDPPorts = [ 69 ];

    systemd.services.netboot-tftp = {
      description = "netboot.xyz boot file over TFTP (dnsmasq, TFTP only)";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      serviceConfig = {
        ExecStart = lib.escapeShellArgs [
          "${pkgs.dnsmasq}/bin/dnsmasq"
          "--keep-in-foreground"
          "--conf-file=/dev/null"
          "--port=0"
          "--pid-file"
          "--listen-address=${cfg.address}"
          "--bind-interfaces"
          "--enable-tftp"
          "--tftp-root=${root}"
          "--tftp-single-port"
          "--log-facility=-"
        ];
        DynamicUser = true;
        AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
        CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
        Restart = "always";
        RestartSec = 5;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };
  };
}
