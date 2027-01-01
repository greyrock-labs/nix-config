# The zones of the house's own names. The primary is BIND on the router; Kea and static-records.py write into it.
let
  range = first: last: builtins.genList (n: toString (first + n)) (last - first + 1);
in
{
  internal = "internal.greyrock.io";
  # The reverse zones: the VLANs, and the switch's loopback address.
  reverse = [
    "1.10.in-addr.arpa"
    "255.255.10.in-addr.arpa"
  ];
  # Every private address (RFC 1918). The DNS nodes answer these themselves, so that none is asked for outside; the zones
  # above lie in the first one and win over it.
  privateReverse = [
    "10.in-addr.arpa"
    "168.192.in-addr.arpa"
  ]
  ++ map (n: "${n}.172.in-addr.arpa") (range 16 31);
}
