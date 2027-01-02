# The router's rules: from the RB5009 to the gateway

What `office-gw` (the RB5009) has, and where each part goes on [the gateway](gateway.md). Read on 2027-01-02 with `/export` and the rules' counters, over SSH as the agent. For step 3 of
[the plan](dns-redesign-plan/step-03-router.md), task 2; the owner looked through it on 2027-01-02 and changed one thing: the trusted networks do not reach Work. `nixos/modules/gateway/policy.nix` is this table as rules, and the VM test `gateway` asks from a device in every network, through two of the four tunnels, and not for the log prefixes.

The RB5009 forwards every IPv4 packet that no rule forbids. The gateway drops what no rule names, so what was silently allowed is written out here. The first packet of a connection is meant; answers always pass.

## Who may reach what

"Trusted" is VLANs 10, 20, 30, 50 and 99, the interface list `LAN` of today. VLANs 10 and 20 talk to each other through `office-crs309` and never come by here. The cluster's addresses, `10.1.25.0/24`, are behind VLAN 20 and only answer. What the cluster opens itself comes from its nodes' addresses in VLAN 20 and has VLAN 20's rights, the internet too, except China's and Russia's IPv4 ranges.

| From | To | IPv4 | IPv6 |
|---|---|---|---|
| Trusted | Trusted, cameras, VLAN 1, the four tunnels | Everything | Everything, where the other side has IPv6 |
| Trusted | Internet | Everything, but no DNS over TLS (853), which VLANs 20 and 30 may use | Everything |
| Trusted | Guest, Work | Nothing | Nothing |
| Cameras (60) | DNS servers (53), time servers (123) | Yes | None there |
| Cameras | Anything else | Nothing; what would go through the router logged as `cam-block` | |
| Guest (4000) | Internet | Everything but 853 | Everything |
| Guest | DNS servers (53), time servers (123) | Yes | |
| Guest | `10.1.25.42`, TCP 443: the voucher page | Yes | |
| Guest | `10.1.25.41`, TCP 80 and 443: the public names | Yes, until step 9 | |
| Guest | Anything else | Nothing; towards the trusted networks and the cameras logged as `guest-lan` and `guest-cam` | Nothing |
| Work (4001) | Internet | Everything | None there |
| Work | DNS servers (53), time servers (123) | Yes | |
| Work | Anything else | Nothing | |
| VLAN 1 | The Unleashed masters, `10.1.99.15` and `.16`; DNS and time servers | Yes | None there |
| VLAN 1 | Anything else, the internet too | Nothing | |
| public-edge | `10.1.25.41`, TCP 8080 and 8443: the public sites | Yes | |
| Each of the four VPSs | `10.1.25.21` (OpenBao) and `10.1.25.42` (niks3), TCP 443; DNS and time servers | Yes | |
| Each of the four VPSs | Anything else | Nothing | |
| Internet | Anything in the house | Nothing: no port is forwarded | Ping and the other ICMPv6 messages |

- "DNS servers" are `10.1.20.23` and `.25` now, and the shared address `10.1.25.22` from step 9. "Time servers" are `10.1.20.16` to `.19`.
- While the router relays DHCP (step 3), cameras, guests, Work and VLAN 1 cannot renew a lease with Kea directly. They do it by broadcast, a little later.
- The VPSs' way to `10.1.25.21` goes with OpenBao, in step 12.

### DNS that is redirected

Port 53 to any other server goes to dns-01 (step 9: to the shared address).

| From | Redirected |
|---|---|
| VLANs 10, 50, 99, cameras, guest | Yes. VLAN 10's questions leave with the gateway's own address, or the answer would go past it |
| VLANs 20, 30, Work, Home Assistant (`10.1.10.3`) | No |
| VLAN 1 | No: it reaches the DNS servers only |

## Who may reach the router itself

| From | Now | On the gateway |
|---|---|---|
| Trusted | Every port: SSH, Winbox (8291), the web page (443) from 10, 20, 30 and 99, MAC-Winbox | SSH from VLANs 10, 20 and 99. There is no web page |
| `rescue0` | Does not exist | SSH |
| Cameras, guest, Work, VLAN 1 | DHCP (67) | DHCP |
| The VPSs' public addresses | WireGuard, one port each: 51822, 51831, 51832, 51833 | The same |
| Anyone, the internet too | Ping | Ping, at a limited rate |
| k8s-01, the NAS | BGP (179) | BGP. `office-crs309` too, with the new session |
| The cluster's nodes | | The exporters: 9100, 9633, 4243; from step 4 also 9119 and 9547 |
| ns-01 to ns-03 | | BIND (5301), from step 4 |
| VLANs 10 and 20 | | TFTP (69) and Matchbox (80), from step 4 |

## What the router itself opens

The RB5009 has no rule for this. The gateway drops here too, so this is the whole list.

| To | Port | For |
|---|---|---|
| The provider | UDP 67; 547 on IPv6 | Its address and the /56 |
| `1.1.1.1` | UDP and TCP 53 | Its own names |
| The time servers | UDP 123 | The clock |
| Internet | TCP 443 | Updates, the source of this repository, the blocked ranges, `ddclient` to deSEC |
| `10.1.25.42` | TCP 443 | The binary cache niks3 |
| The cluster's log address | The log store's port, and netconsole's | Logs, and the kernel's last words |
| The four VPSs | UDP, WireGuard | The tunnels |
| k8s-01, the NAS, `office-crs309` | TCP 179 | BGP |
| dns-01's and dns-02's Kea (`10.1.20.29`, `.30`) | UDP 67 | The DHCP relay, in step 3 only |
| ns-01 to ns-03 | UDP and TCP 5301 | BIND, from step 4 |
| Its own networks | Ping; DHCP answers; router advertisements | Kea asks whether an address is free |

## What is different on purpose

| On the RB5009 | On the gateway | Why |
|---|---|---|
| Guests may ping devices of the house over IPv6, because ICMPv6 is accepted above their drops | They may not | Guests get nothing at home |
| The internet may ping devices of the house over IPv6 | The error messages that IPv6 needs, and ping at a limited rate | RFC 4890 |
| The trusted networks reach Work | They do not, as with guest | The owner's decision of 2027-01-02 |
| Every trusted device reaches every port of the router | The list above | Input drops what no rule names |
| Any source reaches the DNS and time servers, also one on the provider's side | Only the networks in the table | The rule names no interface |
| | The Spamhaus list; China's and Russia's IPv4 ranges between the internet and the cluster; a source address that does not belong to its interface | [The firewall](gateway.md#the-firewall) |

## Rules that are not carried over

| Rule | Why not |
|---|---|
| IPsec policies, CAPsMAN's loopback | Nothing uses them: no packet has met them |
| `fasttrack` | RouterOS' shortcut past its own firewall. The gateway's speed is measured on the bench |
| IPv6 UDP traceroute to the router | No packet has met it |
| `drop all from WAN not DSTNATed` | Nothing is forwarded from the internet, and the gateway drops by itself |
| `bad_ipv6`, hop limit 1 | The gateway accepts only source addresses that belong to the interface; the kernel does not forward a packet with hop limit 1 |
| The TFTP helper | Off already |

## Everything else on it

| On the RB5009 | On the gateway |
|---|---|
| VLANs 30, 50, 60, 99, 4000, 4001 and the transit 4090, tagged; VLAN 1 untagged. MTU 9000 on all but 30 and 99 | The same, on the trunk |
| `10.1.x.1/24` on VLANs 1, 30, 50, 60 and 99; `192.168.23.1/24` guest; `192.168.24.1/24` Work; `10.255.0.1/30` transit | The same |
| Seven ports for VLAN 99 (`ether2` to `ether8`), for the bench | Gone. `rescue0` is for repairs |
| Tunnels: `10.254.45.1/24` public-edge, `10.254.53.1/30` resolver-01, `10.254.53.5/30` resolver-02, `10.254.46.1/30` fluxer; MTU 1420 | The same, with the same keys |
| Routes to VLANs 10 and 20 and to `10.255.255.10` by way of `10.255.0.2`, fixed | Learned from `office-crs309` over BGP; fixed ones until that session stands |
| BGP with k8s-01 and the NAS, no filter | The same sessions, with filters |
| Six DHCP relays to both Keas | The relay, in step 3; Kea itself from step 4 |
| The provider's address over DHCP with a hostname and a client id; its time servers used, its DNS servers not | The same client id. No DNS or time server from it |
| The /56 over DHCPv6, one address for itself, a default route from the lease | The same DUID and IAID |
| Guest: the public /64 number `ff` and `fdc0:ffee:215:ff::1/64`; the transit: `fdc0:ffee:215:fe::1/64`, not advertised | The same |
| `office-crs309` gets the /59 numbered `00` to `1f` from the script `sync-office-pd` | [IPv6](gateway.md#ipv6) |
| `sfp-sfpplus1`, TCP's segment size not touched | The segment size follows the path's |
| The name at MikroTik's cloud | `ddclient` |
| Its own DNS: Quad9 | `1.1.1.1` |
| Logs to `10.1.25.44` over syslog | Vector |
| Netinstall for the switches, on VLAN 99 | Gone |
| Users `cert-updater` and `netbox-inbound` | Gone, with what logs in as them (home-ops, prepared in step 3) |
