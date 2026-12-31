# The zones of the house's own names. The primary is BIND on dhcp-01; Kea and static-records.py write into it.
{
  internal = "internal.greyrock.io";
  # The reverse zones: the VLANs, and the switch's loopback address.
  reverse = [
    "1.10.in-addr.arpa"
    "255.255.10.in-addr.arpa"
  ];
}
