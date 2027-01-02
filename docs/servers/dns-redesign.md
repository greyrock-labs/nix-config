# DNS without Technitium: design

How DNS and DHCP work at home once the [plan](dns-redesign-plan.md) is done. The owner approved it on 2026-12-31 and changed it on 2027-01-01. It follows
[zariel's setup](https://github.com/zariel/home-ops/tree/main/k8s/apps/network). How to get there, and what runs until then, is in the plan and its steps, not here.

## At a glance

| Machine | Job |
|---|---|
| ns-01, ns-02, ns-03 | Answer every client. Three equal machines; any one can be off |
| [gateway](gateway.md) | The router. Also DHCP (Kea), and the BIND that holds the names of the house |
| The cluster | Its own BIND, which holds the names of the cluster's apps |
| resolver-01, resolver-02 | The two VPSs that look up everything on the internet |

Two addresses answer DNS, and they have different jobs:

| Address | What is behind it | Who asks it |
|---|---|---|
| `10.1.25.22`, the **shared address** | ns-01, ns-02 and ns-03 | Every client but those on Work, which use public servers. It is the only DNS server of this house that DHCP hands out |
| `10.1.25.45`, the **cluster's BIND** | Three BIND pods in the cluster | The three DNS nodes, and monitoring. Never a client |

Three kinds of names:

| Names | Held by | Written by |
|---|---|---|
| `internal.greyrock.io`: devices, and services that are not in the cluster | BIND on the gateway; each DNS node has a copy | Kea and the static list |
| `greyrock.io` and `cadshosting.com`: the cluster's apps, `s3.greyrock.io`, and the VPSs' public names | BIND in the cluster; no DNS node has a copy | external-dns |
| Everything else | The internet | |

Outside the cluster only what is used away from home has a `greyrock.io` name: `s3.greyrock.io`, which has no second one, and the VPSs' `status-public-edge.greyrock.io` and `<host>.vps.greyrock.io`. `home-wan.greyrock.io` exists only in public DNS, and the gateway writes it.

What happens when something is down:

| Down | Effect |
|---|---|
| One DNS node | None; the other two answer |
| The gateway | No DHCP and no internet. VLANs 10 and 20, which the switch routes, still get names of the house, for 4 weeks |
| The cluster | Names under `greyrock.io` and `cadshosting.com` fail until it is back, `s3` too. All others work |
| The internet, or both VPSs | Names at home work. Without the VPSs, Quad9 and Cloudflare are asked; without the internet, answers up to a day old are given |

## The DNS nodes

Each of the three has the same programs and works on its own:

| Program | Job |
|---|---|
| dnsdist | Takes every question and decides who answers it |
| Blocky | Blocks ads and malware for the networks that want it |
| Knot Resolver | Looks up names on the internet, by way of the VPSs, and remembers the answers |
| BIND | Has a copy of the names of the house |
| FRR | Announces the shared address to the switch |

### dnsdist

The first rule that fits decides:

| | Question | Answer |
|---|---|---|
| A | `mask.icloud.com`, `mask-h2.icloud.com` | No such name, for everyone. It turns off iCloud Private Relay |
| B | `resolver.arpa` | No data, for everyone, so no client finds a way around the blocking |
| C | A guest (192.168.23.0/24) asks for `voucher.greyrock.io` | The cluster's BIND. The guest Wi-Fi needs it |
| D | A guest asks for a name of the house or a private address | No such name |
| E | A guest asks anything else | Blocky, then the internet. So our public names have their public address for guests |
| F | A name of the house, or a private address | BIND on the same node |
| G | `greyrock.io` or `cadshosting.com` itself | The internet, where its mail records are |
| H | A name below those two | The cluster's BIND. If it has no such name, the internet |
| I | Anything else, from servers, containers or management (VLANs 20, 30, 99) | The internet, unfiltered |
| J | Anything else | Blocky, then the internet |

"The internet" means, in this order: Knot, which asks the VPSs; Quad9 and Cloudflare over TLS; Knot's old answers.

- In rule H, "no such name" means NXDOMAIN without an alias in the answer. An alias whose target is missing stays as it is. A cluster BIND that does not answer gives SERVFAIL, and nothing else is asked.
- dnsdist has no cache. It tells Blocky the client's address, and ignores one that a client sends itself.

### Blocky

- Which network gets which lists: home-ops `docs/network/dns-dhcp.md`, "Blocking". Guests have the adult list only. A blocked name answers NXDOMAIN for 120 seconds.
- Names on the internet that point to a private address are refused, except for the unfiltered networks.
- It waits 6 seconds for an answer, and dnsdist 7 for Blocky. Blocky needs zariel's patch for that, because it gives up after 2 whatever it is told. An update of Blocky fails the build until someone has checked the patch.
- It has no cache; Knot has the only one.
- **Query log:** every question that passes Blocky goes to VictoriaLogs in the cluster with client, name and result, and is kept 14 days. Servers' questions, names of the house and the node's own checks and probes are not logged. The rest of each node's log goes there too, and waits on the node's disk while the cluster is down.

### Knot Resolver

It asks both VPSs and prefers the faster. It checks DNSSEC, and keeps old answers for a day. A second port gives an old answer at once, because trying the VPSs first takes longer than many clients wait.

### BIND

- It has copies of `internal.greyrock.io` and the reverse zones, fetched from the gateway when something changes. They last 4 weeks without the gateway.
- Other private reverse names are empty zones, so those questions never leave the house.
- It looks up the target of an alias that points to the internet, so the client gets a full answer.

### The shared address

All three nodes announce `10.1.25.22` over BGP to the switch `office-crs309`, which spreads the clients over them (ECMP).

- **A node announces it only while its own check passes.** The check asks as a client does: a name from BIND has its address, a name that must be blocked is blocked, and Knot has an answer.
- **The check needs nothing outside the node:** not the internet, a VPS, the gateway or the cluster. Otherwise one outage there would take all three nodes away.
- Three failed checks take the node out, three good ones bring it back. A node that loses power is out within 10 seconds.
- DHCP hands out no second DNS server. Clients do not wait for the first to fail; they ask whichever they like, so a dead one means delays.

## The gateway

### DHCP on the gateway

There is one Kea, as in zariel's setup. A second would help only while the router is down.

- The gateway hears its own VLANs directly. `office-crs309` passes on requests from VLANs 10 and 20.
- A machine keeps its address when it starts another system (`match-client-id` off), and Kea checks that an address is free before it gives it out.

### The BIND for the names of the house

- It is the only one where `internal.greyrock.io` and the reverse zones are changed. Kea may change only what belongs to leases; the DNS nodes may only copy. No client asks it.
- **After a reinstall it must not start empty**, or the nodes would copy the emptiness. It first fetches the names from a DNS node, and does not start if it cannot. If every copy is lost, the names come back from this repository and as devices renew.

## Names

### Reservations

A device that needs a fixed address or name has an entry in `secrets/gateway/reservations`: network, name, MAC and address, and a DNS server of its own where it needs one. The NAS is one of them. A new entry is a pull request, live at 04:00 or when the owner confirms it on the gateway.

- **The whole file is encrypted** with sops, as `binary`, because the repository is public and sops would leave the names in a YAML file readable. CI refuses any other form. Pull requests and commits do not name the device.
- The gateway, the owner and the agent can open it. The agent's key for it opens nothing else ([secrets plan](secrets-plan.md#the-age-keys)).
- It is changed only with `scripts/reservations.py`, which refuses doubles, an address outside its network and a name of the static list.
- The gateway has Kea check the result first. If it is bad, the last good one stays in use and an alert says so.

### From Kea

| Device | Name on VLANs 10, 20, 50, 60 and 99 | Name on guest, Work and VLAN 1 |
|---|---|---|
| With a reservation | The reservation's | None |
| Without | The one the device sends | None |

- A name lasts as long as the lease. Reserved devices get 7 days, so a desktop that sleeps overnight keeps its name.
- Devices on those five VLANs renew every 4 hours. A changed name is live by then.
- No device can take a static name or another device's. So when hardware is replaced under the same name, the old lease has to be deleted first; the command is in the runbook.
- An update that fails is made again at the next renewal. A removal that fails is not; an alert reports failed updates.

### Static list

`nixos/dns-static.nix` has the names of what never asks Kea for an address. There are 30:

| Kind | Names | Count |
|---|---|---|
| DNS nodes | `ns-01`, `ns-02`, `ns-03` | 3 |
| Router and switches | `gateway`, `office-crs309`, `gameroom-crs309`, `garage-crs309`, `office-c08zp`, `office-c08pf`, `gameroom-c08zp`, `gameroom-c08pf`, `garage-c08zp`, `garage-c08pf` | 10 |
| Ruckus Unleashed | `unleashed` (whichever access point is the master), `unleashed-master` (the R750) | 2 |
| Pods with an address of their own | `bambuddy`, `scrypted-internal`, `scrypted-video` | 3 |
| VPSs, at their tunnel addresses | `resolver-01`, `resolver-02`, `public-edge`, `fluxer` | 4 |
| Services on the NAS and the VPSs | `rustfs`, `registry`, `coolercontrol`, `status-resolver-01`, `status-resolver-02` | 5 |
| Not a device | `k8s` (the cluster's API), `wpad` (sinkhole), `dns-probe` (monitoring) | 3 |

A service on the gateway writes the list into BIND at start and on every change, and removes what is gone from it.

### BIND in the cluster

As zariel's: three pods, one primary and two secondaries, spread over the nodes. All three answer at `10.1.25.45`, and all three cluster nodes announce that address, so any one of them can be off.

- Only the two external-dns can change it.
- The primary's volume is backed up every hour. After a restore it takes the zone from a secondary if that one is newer. It never starts empty.
- The backup is on `s3.greyrock.io`, a name this BIND holds. So CoreDNS has that address itself, or a rebuilt cluster could not restore.

Two external-dns write to it: `externaldns-bind` for routes and services, `externaldns-bind-crd` for DNSEndpoints. A third, `externaldns-desec`, writes public DNS. The label `dns-scope` decides where a name goes:

| `dns-scope` | At home | Public |
|---|---|---|
| `internal` | yes | no |
| `external` | no | yes |
| `shared` | yes | yes |
| none | no | no |

Nothing at home goes out to the internet and back in: a `shared` name has its address at home there. Guests are the exception (rule E), and so is what runs on a VPS: the app Fluxer, `status-public-edge` and the `vps` names.

## VPS resolvers

Knot looks names up from the root servers, checks DNSSEC and keeps no query log. It listens on the tunnel only. It may not send a question to a private address, so no name on the internet can point it into the house.

## Router and cluster

- `office-crs309` takes the shared address from the three nodes and passes it on to the gateway.
- Clients with a DNS server of their own set are redirected to the shared address. Four are left alone: Work, which uses 1.1.1.1 and 8.8.8.8; the servers on VLAN 20; VLAN 30, for containers; and Home Assistant, which asks outside servers itself when it renews its certificate. Only VLAN 10's redirected questions come from the gateway's address; a guest's keep their own, so rules C to E hold for them.
- The cluster's nodes use the shared address. CoreDNS asks the cluster's BIND directly for `greyrock.io`, over TCP, and the shared address for the rest. For the name `greyrock.io` itself pods so get no public records, such as its MX. So apps find each other with every DNS node off.

## Starting after a power cut

The NAS gets its address from Kea, and the cluster needs the NAS and DNS. So the gateway and the DNS nodes each start with nothing else running. Their secrets, Kea's last good configuration, BIND's copies and Blocky's lists are all on their own disks.

## Monitoring

- **Dashboards:** DNS overview, performance of each layer, queries, BIND, DHCP.
- **Alerts:** a part is down; a node does not announce the address, or nobody listens; copies differ for 15 minutes, or run out within two weeks; the public fallback is in use; Kea's updates fail; a blocklist is older than 48 hours; a node sends no query log.
- **Tests from outside:** each node and the shared address are asked for a name of the house, one of the cluster and a public one, and `10.1.25.45` over UDP and TCP.
- **Tests by each node, once a minute:** a name that must be blocked for a filtered client, and one that must not.

Prometheus reads the four parts of a DNS node on one read-only port, because the ports of Blocky and Knot can also change settings. The node's own checks come from its node exporter.

## Secrets

Each has one consumer. Which secrets end with the old setup is in the [plan](dns-redesign-plan.md#secrets-that-end).

| Secret | Kept in | Used by |
|---|---|---|
| Kea's key for BIND | sops, `secrets/gateway/kea-ddns-tsig.yaml` | Kea and BIND on the gateway |
| Each DNS node's key for copying | sops, `secrets/<host>/bind-transfer-tsig.yaml` | That node, and BIND on the gateway |
| The reservations | sops, `secrets/gateway/reservations` | Kea |
| The agent's key for the reservations | [The age keys](secrets-plan.md#the-age-keys) | The agent |
| One key for each external-dns | 1Password, vault Kubernetes | That external-dns, and the cluster's primary |
| The cluster's key for copying | 1Password, vault Kubernetes | The cluster's three BINDs |

## Settled, not to be reopened

The owner decided these, or approved them with the design:

- One Kea and no second DHCP server. No spare router.
- No cached copy of the cluster's names on the DNS nodes: when the cluster is down, its apps are down too.
- No second DNS server in DHCP, although a fault in BGP then means no DNS.
- Different from zariel's: Quad9 and Cloudflare as the fallback, a key for each service, encrypted disks, our blocklists, encrypted reservations.
- Out of scope: DNS for the Work network, IPv6 addresses for these services, moving public DNS away from deSEC.
