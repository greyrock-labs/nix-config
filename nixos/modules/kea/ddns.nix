# What Kea's configuration (kea-base.json) gets when Kea registers names (docs/servers/dns-redesign.md, "From Kea").
{ lib }:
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
in
lib.recursiveUpdate base {
  Dhcp4 = {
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

    # A reserved device keeps its name while it is off for up to a week. Not in the "additional" list: a class in there is
    # evaluated after the lease is given, and its lifetime has no effect.
    client-classes = base.Dhcp4.client-classes ++ [
      {
        name = "reserved";
        test = "member('KNOWN')";
        valid-lifetime = 604800;
      }
    ];

    subnet4 = map (
      s:
      s
      // lib.optionalAttrs (lib.elem s.id named) {
        ddns-send-updates = true;
        # Here only: it also changes the name sent to the client. A device that sends a whole name in another domain
        # gets no record.
        ddns-qualifying-suffix = "internal.greyrock.io";
        renew-timer = 14400;
      }
      # .6 is bambuddy's, which never asks for a lease.
      // lib.optionalAttrs (s.id == 10) { pools = [ { pool = "10.1.10.7 - 10.1.10.254"; } ]; }
    ) base.Dhcp4.subnet4;
  };
}
