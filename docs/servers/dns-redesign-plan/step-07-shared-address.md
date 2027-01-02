# Step 7: the shared address, from ns-01 alone

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "The shared address", "Router and cluster". Read also [gateway.md](../gateway.md) ("BGP").

**Needs the owner's go**, for the router and for moving their workstation. The request states: the commands for `office-crs309`, the gateway's pull request, that todds-workstation moves, and that it then depends on ns-01 alone.

**Now:** ns-01 and Technitium give the same answers, and every difference is explained. Nobody uses ns-01.

**After it:** `10.1.25.22` is announced by ns-01, answers in every VLAN, and todds-workstation uses it.

The workstation is the one to move (owner, 2027-01-01): it is filtered, in daily use, and its owner notices a fault at once. VLAN 50 would show nothing, it has one device.

**Start only when**

- [ ] Step 6's gate is met, and no row of step 5's [results](step-05-ns-01.md#results) that blocks step 7 is open.
- [ ] The version of `office-crs309` is known. Multipath is not needed yet. If it needs an upgrade, the owner has decided whether that comes before step 8.

## Task 1: the switch accepts it and passes it on

- [ ] Read what is there: `/routing/bgp/connection/print detail`, `/routing/bgp/instance/print detail`, `/routing/filter/rule/print` on office-crs309. The NAS's connection is the pattern.
- [ ] Write the change from that: a connection to ns-01, AS 64517, from `10.1.20.1`, that accepts `10.1.25.22/32` and nothing else, and the same address in what the switch announces to the gateway. ns-01's only session is this one, as at zariel's. On the gateway, in one pull request: that address is accepted from the switch, and the address list below.
- [ ] Address list `dns` on the gateway gets `10.1.25.22`. So the rule `dns to dns servers` lets every VLAN reach it, and the redirects leave it alone.
- [ ] Owner's go for exactly these commands. Apply; the sessions stay down until ns-01 announces. All other sessions stay established and the count of routes is unchanged.
- [ ] Record: [gateway.md](../gateway.md), and home-ops `docs/network/office-l3.md` and `docs/network/tools/gen_crs309.py`.

## Task 2: ns-01 announces

- [ ] nix-config A: `dnsNode.announce = true` on ns-01. Merge; wait for `comin_deployment_info`.
- [ ] `dns_shared_address_announced` is 1. `office-crs309` has `10.1.25.22/32` by BGP with ns-01 as next hop, and the gateway has it from the switch.
- [ ] nix-config B: the shared address reaches the VPSs' Gatus: `addresses.dnsShared` in the tunnels' `AllowedIPs` and an endpoint "shared address, public name" beside the nodes'. Merge. Both status pages show it green.
- [ ] home-ops: blackbox targets for `10.1.25.22` in the three `dns_node_*` jobs, and the alert `DnsSharedAddressDown` (critical, 2m): nothing answers there.

## Task 3: ask from every VLAN

From a device in each. UDP and TCP: `dig @10.1.25.22 <name>` and `+tcp`. On a phone, any DNS lookup app.

- [ ] | From | `nas.internal.greyrock.io` | `bao.greyrock.io` | `cloudflare.com` | a name on Pro++ | a name on the NSFW list |
  |---|---|---|---|---|---|
  | 10, 60 | address | address | address | NXDOMAIN | not tested by the lists of this group |
  | 20, 30, 99 | address | address | address | address | address |
  | guest | NXDOMAIN | no address | address | address | NXDOMAIN |
  | guest, `voucher.greyrock.io` | `10.1.25.42` | | | | |
  | a Tailscale client through tailscale-exit-01 | address | address | address | as its source address's group | |

- [ ] VLAN 1 has only the access points and VLAN 50 only the inverter, so a laptop asks from a port of each, UDP and TCP: VLAN 1's clients may reach few addresses, and the router's rule has to name this one before step 9. From Work the shared address does not answer, and 1.1.1.1 does.
- [ ] From the VLAN 10 workstation, 1,000 questions over UDP and 100 over TCP: none lost, every answer from `10.1.25.22` and not from ns-01's own address.
- [ ] `traceroute` from VLAN 10 goes through office-crs309, and from VLAN 60 through the gateway.
- [ ] The withdrawal: the owner stops `blocky` on ns-01 (`sudo systemctl stop blocky`). The route is gone from both routers within 15 seconds; after the start it is back within 15. Alerts that fire:
  `DnsPartDown`, `DnsSharedAddressNotAnnounced`, `DnsSharedAddressDown` if it lasts.

## Task 4: the workstation

- [ ] nix-config C: in the encrypted reservations the entry of todds-workstation gets `10.1.25.22` as its own DNS server (`scripts/reservations.py change todds-workstation --dns 10.1.25.22`, with the agent's key on tmpfs in `SOPS_AGE_KEY_FILE`). Merge, and the owner confirms it on the gateway.
- [ ] After its next renewal the workstation has that one server and asks ns-01 (VictoriaLogs: its address).
- [ ] A day of ordinary use: browsing, the cluster's apps, the hosts by name, a VPN if one is used. The owner says whether anything was different.
- [ ] That day passes with no DNS alert, no restart of a part, and no `DnsPublicFallback`.

## Record

- [ ] The router commands as applied.
- [ ] Seconds until withdrawal and until return.
