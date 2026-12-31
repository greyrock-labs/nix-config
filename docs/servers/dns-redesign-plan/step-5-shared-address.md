# Step 5: the shared address, from dns-03 alone

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "The shared address", "Router and cluster". Read also home-ops `docs/network/router-baseline.md` ("DNS", "BGP").

**Needs the owner's go**, for the router and for moving a VLAN. The request states: the commands for both routers, VLAN 50 moves, and that its clients then depend on dns-03 alone, with dns-03's own address
second (the same machine).

**Result:** `10.1.25.22` is announced by dns-03, answers in every VLAN, and VLAN 50 (IoT) uses it.

VLAN 50 is the one to move: it is filtered, relayed by office-gw, and has clients that ignore DHCP's resolvers. A fault there is noticed and stops nobody's work.

**Start only when**

- [ ] Step 4's gate is met, and no row of step 3's [results](step-3-new-stack.md#results) that blocks step 5 is open.
- [ ] The routers' versions are known. Multipath is not needed yet. If it needs an upgrade, the owner has decided whether that comes before step 6.

## Task 1: both routers accept it

- [ ] Read what is there: `/routing/bgp/connection/print detail`, `/routing/bgp/instance/print detail`, `/routing/filter/rule/print` on office-gw and office-crs309. The NAS's connection on each is the pattern.
- [ ] Write the change from that: a connection to dns-03, AS 64517, copying the NAS's (office-gw from `10.255.0.1` with multihop; office-crs309 from `10.1.20.1`), and `10.1.25.22/32` where the import filters name
  prefixes. Accept only that /32 from AS 64517.
- [ ] Address list `dns` on office-gw gets `10.1.25.22`. So the rule `dns to dns servers` lets every VLAN reach it, and the redirects leave it alone.
- [ ] Owner's go for exactly these commands. Apply; the sessions stay down until dns-03 announces. All other sessions stay established and the count of routes is unchanged.
- [ ] Record in home-ops: `docs/network/router-baseline.md`, `docs/network/tools/gen_office_gw.py`, `gen_crs309.py`; NetBox (the AS, the sessions if it models them).

## Task 2: dns-03 announces

- [ ] nix-config A: `dnsNode.announce = true` on dns-03. Merge; wait for `comin_deployment_info`.
- [ ] `dns_shared_address_announced` is 1. Both routers have `10.1.25.22/32` by BGP with dns-03 as next hop.
- [ ] nix-config B: the shared address reaches the VPSs' Gatus: `addresses.dnsShared` in the tunnels' `AllowedIPs` and an endpoint "shared address, public name" beside the nodes'. Merge. Both status pages show it green.
- [ ] home-ops: blackbox targets for `10.1.25.22` in the three `dns_node_*` jobs, and the alert `DnsSharedAddressDown` (critical, 2m): nothing answers there.

## Task 3: ask from every VLAN

From a device in each. UDP and TCP: `dig @10.1.25.22 <name>` and `+tcp`. On a phone, any DNS lookup app.

- [ ] | From | `nas.internal.greyrock.io` | `bao.greyrock.io` | `cloudflare.com` | a name on Pro++ | a name on the NSFW list |
  |---|---|---|---|---|---|
  | 10, 50, 60 | address | address | address | NXDOMAIN | not tested by the lists of this group |
  | 20, 30, 99 | address | address | address | address | address |
  | guest | address | address | address | address | NXDOMAIN |
  | a Tailscale client through tailscale-exit-01 | address | address | address | as its source address's group | |

- [ ] From the VLAN 10 workstation, 1,000 questions over UDP and 100 over TCP: none lost, every answer from `10.1.25.22` and not from dns-03's own address.
- [ ] `traceroute` from VLAN 10 goes through office-crs309, and from VLAN 50 through office-gw.
- [ ] The withdrawal: the owner stops `blocky` on dns-03 (`sudo systemctl stop blocky`). The route is gone from both routers within 15 seconds; after the start it is back within 15. Alerts that fire:
  `DnsPartDown`, `DnsSharedAddressNotAnnounced`, `DnsSharedAddressDown` if it lasts.

## Task 4: VLAN 50

- [ ] nix-config C: in `kea-base.json`, subnet 50: `"domain-name-servers": "10.1.25.22, <dns-03>"`. Merge while both Keas are in `hot-standby`; they take it with `config-set`, dhcp-02 first
  and dhcp-01 half an hour later.
- [ ] Renewals bring it, within four hours. Do not restart devices for it.
- [ ] After five hours: the IoT devices ask dns-03 (VictoriaLogs: clients in `10.1.50.0/24`, the number of them against the number of leases). The rest have a resolver of their own and still go to dns-01 through the
  redirect; that is right until step 7.
- [ ] Home Assistant shows no more unavailable devices than before; the owner says the house is as usual.
- [ ] A day passes with no DNS alert, no restart of a part, and no `DnsPublicFallback`.

## Rollback

VLAN 50 back to `10.1.20.23, 10.1.20.25` (revert C), then wait for the renewals or have the owner restart the urgent devices. Until then the clients that still ask `10.1.25.22` need it, so do not withdraw it first.
Faster for all at once: a redirect on office-gw from `10.1.25.22` to `10.1.20.23` for VLAN 50. Prepare that command with the go.

## Record

- [ ] The router commands as applied, and the exact redirect of the rollback.
- [ ] Seconds until withdrawal and until return.
