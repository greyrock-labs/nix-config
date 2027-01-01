# Kea's configuration on the router, without the reservations: the networks and options of the pair on dns-01 and dns-02
# (../kea/kea-base.json), for one server without a partner (docs/servers/dns-redesign.md, "DHCP on the gateway").
{
  lib,
  interfaces, # the router's interface for each network it is in, by the network's id; the others come through a relay
  relayInterface,
  ddns, # whether it registers names
  matchbox, # the address of Matchbox and TFTP, or null for dns-01's netboot.xyz
}:
base:
let
  # Not VLAN 1, guest and work.
  named = [
    10
    20
    50
    60
    99
  ];
  booted = [
    10
    20
  ];
  dhcp = base.Dhcp4;
  isIpxe = "(option[77].hex == 'iPXE' or option[77].hex == 0x0469505845)";
  isVendor =
    name:
    "substring(option[vendor-class-identifier].text, 0, ${toString (lib.stringLength name)}) == '${name}'";
  # Only for the networks that name them below.
  bootClasses = map (c: c // { only-in-additional-list = true; }) [
    {
      name = "boot-ipxe";
      test = isIpxe;
      boot-file-name = "http://${matchbox}/boot.ipxe";
    }
    {
      # Option 93: x86-64 with UEFI, as 7 or 9.
      name = "boot-pxe";
      test = "${isVendor "PXEClient"} and not ${isIpxe} and (option[93].hex == 0x0007 or option[93].hex == 0x0009)";
      next-server = matchbox;
      boot-file-name = "ipxe.efi";
    }
    {
      name = "boot-http";
      test = "${isVendor "HTTPClient"} and not ${isIpxe}";
      boot-file-name = "http://${matchbox}/assets/ipxe.efi";
      option-data = [
        {
          name = "vendor-class-identifier";
          data = "HTTPClient";
          always-send = true;
        }
      ];
    }
  ];
in
{
  Dhcp4 =
    removeAttrs dhcp [ "interfaces-config" ]
    // {
      interfaces-config = {
        interfaces = lib.attrValues interfaces ++ [ relayInterface ];
        # A million times, for 58 days, because Kea has no "without end": an interface can get its address, or its link, long after Kea started.
        service-sockets-max-retries = 1000000;
        service-sockets-retry-wait-time = 5000;
        service-sockets-require-all = false;
      };
      hooks-libraries = lib.filter (h: h.library != "libdhcp_ha.so") dhcp.hooks-libraries ++ [
        # An address that still answers is not given to someone else, as after the loss of the leases.
        {
          library = "libdhcp_ping_check.so";
          parameters = {
            enable-ping-check = true;
            min-ping-requests = 1;
            reply-timeout = 100;
            ping-cltt-secs = 60;
          };
        }
      ];
      host-reservation-identifiers = [ "hw-address" ];
      # A machine that boots another system sends another client id, and is the same machine.
      match-client-id = false;

      client-classes =
        lib.filter (c: matchbox == null || c.name != "HTTPClient") dhcp.client-classes
        ++ lib.optionals (matchbox != null) bootClasses
        # A reserved device keeps its name while it is off for up to a week. Not in the "additional" list: a class in there is
        # evaluated after the lease is given, and its lifetime has no effect.
        ++ lib.optional ddns {
          name = "reserved";
          test = "member('KNOWN')";
          valid-lifetime = 604800;
        };

      subnet4 = map (
        s:
        removeAttrs s (
          lib.optionals (matchbox != null) [
            "next-server"
            "boot-file-name"
          ]
        )
        // lib.optionalAttrs (interfaces ? ${toString s.id}) { interface = interfaces.${toString s.id}; }
        // lib.optionalAttrs (matchbox != null && lib.elem s.id booted) {
          evaluate-additional-classes = map (c: c.name) bootClasses;
        }
        // lib.optionalAttrs (ddns && lib.elem s.id named) {
          ddns-send-updates = true;
          # Here only: it also changes the name sent to the client. A device that sends a whole name in another domain
          # gets no record.
          ddns-qualifying-suffix = "internal.greyrock.io";
          renew-timer = 14400;
        }
        # .6 is bambuddy's, which never asks for a lease.
        // lib.optionalAttrs (s.id == 10) { pools = [ { pool = "10.1.10.7 - 10.1.10.254"; } ]; }
      ) dhcp.subnet4;
    }
    // lib.optionalAttrs ddns {
      dhcp-ddns.enable-updates = true;
      ddns-send-updates = false;
      # A lost update is made up for at the next renewal. Not with Kea's lease cache, on by default since 3.0: a renewal in the
      # first quarter of a lease then sends none, and that is 42 hours of a reserved device's week.
      ddns-update-on-renew = true;
      cache-threshold = 0.0;
      # A client cannot take a static name or another client's.
      ddns-conflict-resolution-mode = "check-with-dhcid";
      ddns-override-client-update = true;
      ddns-override-no-update = true;
      ddns-replace-client-name = "never";
      # Without it a third of the lease, more than two days.
      ddns-ttl = 300;
    };
}
