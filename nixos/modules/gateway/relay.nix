# Until Kea moves to the router (step 4 of docs/servers/dns-redesign-plan.md) it relays DHCP to dns-01 and dns-02, for the
# networks the RB5009 relays.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../../addresses.nix;
  networks = import ./networks.nix;
  keas = [
    addresses.dns-01.kea
    addresses.dns-02.kea
  ];
  relayed = {
    ${networks.trunk} = networks.untagged;
  }
  // lib.getAttrs [ "vlan50" "vlan60" "vlan99" "vlan4000" "vlan4001" ] networks.vlans;
  bare = v: lib.head (lib.splitString "/" v.address);
in
{
  options.mySystem.gateway.dhcpRelay = lib.mkEnableOption "relaying DHCP to dns-01 and dns-02";

  config = lib.mkIf (config.mySystem.traits.gateway && config.mySystem.gateway.dhcpRelay) {
    assertions = [
      {
        assertion = !(config.mySystem.traits.dhcpNode or false);
        message = "The router either relays DHCP or answers it: turn mySystem.gateway.dhcpRelay off.";
      }
    ];
    mySystem.firewall = lib.genAttrs [ "allow" "connect" ] (_: [
      {
        protocols = [ "udp" ];
        port = 67;
        addresses = keas;
        interface = networks.transit.interface;
      }
    ]);
    systemd.services.gateway-dhcp-relay = {
      description = "DHCP relay to dns-01 and dns-02";
      wantedBy = [ "multi-user.target" ];
      after = [ "systemd-networkd.service" ];
      startLimitIntervalSec = 0;
      serviceConfig = import ./sandbox.nix // {
        ExecStart = lib.escapeShellArgs (
          [
            (lib.getExe pkgs.dnsmasq)
            "--keep-in-foreground"
            "--conf-file=/dev/null"
            "--port=0"
            "--pid-file"
            "--log-facility=-"
          ]
          ++ lib.concatMap (v: map (kea: "--dhcp-relay=${bare v},${kea}") keas) (lib.attrValues relayed)
        );
        Restart = "always";
        RestartSec = "2s";
        CapabilityBoundingSet = [
          "CAP_NET_ADMIN"
          "CAP_NET_BIND_SERVICE"
          "CAP_NET_RAW"
          "CAP_SETGID"
          "CAP_SETUID"
        ];
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
          "AF_PACKET"
        ];
      };
    };
  };
}
