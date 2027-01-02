{ lib, ... }:
{
  # The house's router (docs/servers/gateway.md): links, firewall, routes and IPv6. What it reaches and lets through is in
  # docs/servers/gateway-rules.md. DHCP and names are the module `dhcp-node`, which the host turns on itself.
  imports = [
    ./network.nix
    ./tunnels.nix
    ./firewall.nix
    ./bgp.nix
    ./ipv6.nix
    ./relay.nix
    ./safeguards.nix
    ./blocked.nix
    ./shaping.nix
    ./services.nix
  ];

  options.mySystem.traits.gateway = lib.mkEnableOption "being the house's router and firewall";
}
