# The network an address belongs to: "10.1.30.1/24" gives "10.1.30.0/24". For prefix lengths 24 to 32.
{ lib }:
cidr:
let
  parts = lib.splitString "/" cidr;
  length = lib.toInt (lib.last parts);
  octets = lib.splitString "." (lib.head parts);
  size = lib.foldl' (n: _: n * 2) 1 (lib.range 1 (32 - length));
  last = lib.toInt (lib.last octets);
in
assert length >= 24 && length <= 32;
"${lib.concatStringsSep "." (lib.init octets)}.${
  toString (last - lib.mod last size)
}/${toString length}"
