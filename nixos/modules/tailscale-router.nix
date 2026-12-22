{ config, lib, ... }:
let
  cfg = config.mySystem.tailscaleRouter;
in
{
  # A Tailscale subnet router and exit node (trait `tailscaleRouter`), as home-ops ran it in a container on
  # tailscale-exit-01 (docker/tailscale-exit-01/02-tailscale). The node is never logged in from here: its identity
  # (name, tailnet address, approved routes and exit node) is the state file /var/lib/tailscale/tailscaled.state,
  # carried over from the old host (docs/servers/README.md, "State to carry over"). No auth key, so no secret.
  options.mySystem.tailscaleRouter.routes = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Prefixes advertised to the tailnet as subnet routes, beside the exit node.";
  };

  options.mySystem.traits.tailscaleRouter = lib.mkEnableOption "a Tailscale subnet router and exit node";

  config = lib.mkIf config.mySystem.traits.tailscaleRouter {
    services.tailscale = {
      enable = true;
      # The WireGuard transport, UDP 41641, as firewalld opened it.
      openFirewall = true;
      # IPv4 and IPv6 forwarding (net.ipv4.conf.all.forwarding, net.ipv6.conf.all.forwarding).
      useRoutingFeatures = "server";
      # Applied by tailscaled-set.service after every start of tailscaled, so the preferences in the carried-over state
      # are brought to these. The container's TS_* settings, one for one: source NAT of the subnet routes, no stateful
      # filtering, netfilter on, no Tailscale DNS on the host, no Tailscale SSH. 0.0.0.0/0 and ::/0 in the container's
      # TS_ROUTES are what --advertise-exit-node sets. tailscaled cannot update itself on NixOS, so auto update is off.
      extraSetFlags = [
        "--advertise-exit-node"
        "--advertise-routes=${lib.concatStringsSep "," cfg.routes}"
        "--snat-subnet-routes=true"
        "--stateful-filtering=false"
        "--netfilter-mode=on"
        "--accept-dns=false"
        "--ssh=false"
        "--hostname=${config.networking.hostName}"
        "--auto-update=false"
      ];
    };
  };
}
