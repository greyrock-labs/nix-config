# The names in internal.greyrock.io of everything that has a hard-coded address and so never asks Kea for a lease: the
# complete list, reviewed in docs/servers/dns-redesign.md ("Static list"). All other names come from Kea. The addresses
# that nixos/addresses.nix lacks are NetBox's. BIND on the router gets them from static-records.nix, with their PTRs.
{ addresses }:
{
  # The servers of today, until steps 11 and 12 of docs/servers/dns-redesign-plan.md.
  dns-01 = addresses.dns-01.address;
  dns-02 = addresses.dns-02.address;

  ns-01 = addresses.ns-01.address;
  ns-02 = addresses.ns-02.address;
  ns-03 = addresses.ns-03.address;

  # Pods with an address of their own (their HelmReleases in home-ops).
  bambuddy = "10.1.10.6";
  scrypted-internal = "10.1.10.2";
  scrypted-video = "10.1.60.3";

  # The router and the switches.
  gateway = "10.1.99.1";
  office-crs309 = "10.255.255.10";
  gameroom-crs309 = "10.1.99.20";
  garage-crs309 = "10.1.99.30";
  office-c08zp = "10.1.99.11";
  office-c08pf = "10.1.99.12";
  gameroom-c08zp = "10.1.99.21";
  gameroom-c08pf = "10.1.99.22";
  garage-c08zp = "10.1.99.31";
  garage-c08pf = "10.1.99.32";

  # Ruckus Unleashed: the management address, which is on whichever access point is the master, and the dedicated master.
  unleashed = "10.1.99.2";
  unleashed-master = "10.1.99.15";

  # The VPSs, at their tunnel addresses.
  resolver-01 = "10.254.53.2";
  resolver-02 = "10.254.53.6";
  public-edge = "10.254.45.2";
  fluxer = "10.254.46.2";

  # No device: the cluster's API, the sinkhole for proxy discovery, and the name that monitoring asks for.
  k8s = "10.1.25.50";
  wpad = "127.0.0.1";
  dns-probe = "192.0.2.1";
}
