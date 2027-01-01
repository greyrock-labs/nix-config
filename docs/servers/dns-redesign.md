# DNS without Technitium: design

Status: **approved by the owner on 2026-12-31**. resolver-01 and resolver-02 run Knot since that day ([step 1](dns-redesign-plan/step-1-vps-knot.md)). Nothing else is built. The own machines for Kea and for the OpenBao
unlocker were the owner's changes on the same day, after the approval. The approval covers the design; the owner's go is still needed where [Order](#order) says. Facts were read on 2026-12-31 from both repositories, NetBox, Kea's log on
dns-01 and dns-02, and the upstream documentation of the versions in `nixpkgs-stable`; what is only planned or untested says so. What runs today is
home-ops `docs/network/dns-dhcp.md` and `docs/network/upstream-dns.md`.

## Intent

The owner wants the DNS setup zariel runs ([their external-dns and BIND](https://github.com/zariel/home-ops/tree/main/k8s/apps/network)) in place of
Technitium, on bare NixOS machines instead of VMs, and the NetBox DNS sync gone.

Goals:

- Three independent home DNS nodes behind one address. Any one can fail, reboot or be reinstalled without clients losing DNS.
- No Technitium anywhere: not at home, not on the VPSs.
- `dns-sync` is gone. Kea registers names in DNS, with the hostnames `kea-sync` puts on the reservations.
- DNS configuration is in this repository. No settings live only in a server's state.
- What works today still works: blocking per network, rebinding protection, internal names under `greyrock.io` with public fallback, and a query
  history for the filtered and guest networks.

Not goals: a third DHCP server, replacing NetBox or `kea-sync`, DNS for the Work network (it
keeps 1.1.1.1 and 8.8.8.8), IPv6 service addresses, changes to public DNS at deSEC.

It has failed if a cluster outage or an internet outage takes down internal names, if the house loses DNS during the change, or if a name that
something depends on disappears unnoticed.

## Decisions

| Who | Decision |
|---|---|
| Owner, 2026-12-31 | No VMs |
| Owner, 2026-12-31 | The DNS nodes are three NUCs: dns-01, dns-02 and one more, a NUC i7, here called dns-03 |
| Owner, 2026-12-31 | Kea leaves the DNS nodes for two machines of its own, M720qs, here called dhcp-01 and dhcp-02. They run their own BIND for the DHCP names, as zariel's gateway does. The owner has one M720q and buys two, for these and util-01 |
| Owner, 2026-12-31 | Every new machine has a TPM 2.0 and an encrypted system disk that unlocks by it. The M900s have none, so they are not used |
| Owner, 2026-12-31 | The OpenBao unlocker and netboot leave dns-01 for a utility node, an M720q, here called util-01, so the three DNS nodes are exactly the same. It has little to do with DNS; it is in this plan because the owner wants it done along with it |
| Owner, 2026-12-31 | No Caddy on the DNS nodes, dhcp-01, dhcp-02 and util-01: nothing there has a web page. The VPSs keep it for their status pages |
| Owner, 2026-12-31 | The VPS resolvers run Knot Resolver and are the upstream of the home ones |
| Owner, 2026-12-31 | `dns-sync` goes. Kea does the DNS registration, with the hostnames from `kea-sync`'s reservations |
| Owner, 2026-12-31 | Devices with a hard-coded address get their names from a small static list |
| Owner, 2026-12-31 | The DNS nodes, the DHCP nodes and util-01 have hard-coded addresses |
| Owner, 2026-12-31 | The NAS takes its address from DHCP, with its reservation |
| Owner, 2026-12-31 | The router and all switches keep hard-coded addresses. The static list below is complete |
| Owner, 2026-12-31 | BIND runs in the cluster as zariel has it: a primary that external-dns writes to, and two secondaries |
| Owner, 2026-12-31 | Two external-dns for BIND, as zariel has: one for routes and services, one for DNSEndpoints |
| Owner, 2026-12-31 | Names are published only with a `dns-scope` label: `internal`, `external` or `shared` |
| Owner, 2026-12-31 | Nothing at home goes out to the internet and back in. `ingress-ext.greyrock.io` is envoy-external's own `10.1.25.41` at home, and the VPS only in public DNS. `cadshosting.com` is served at home too, after the move ([step 9, task 5](dns-redesign-plan/step-9-clean-up.md#task-5-cadshostingcom-at-home)) |
| Owner, 2026-12-31 | Query logs go to the central log store, as zariel's do |
| Agent | dhcp-01's BIND is the primary of the internal zones, dhcp-02's a secondary. The static list goes into the same zone, so there too |
| Agent, approved with the design | The other choices marked "my call" below |

## Approaches

**Where external-dns writes**

| Way | For | Against |
|---|---|---|
| **A primary and two secondaries in the cluster** (chosen by the owner) | The cluster owns its zone; the reference's layout | Three pods and a volume |
| To dhcp-01's BIND | One primary for everything | Cluster names depend on a home machine; not the reference's layout |

**How the nodes answer the cluster's names**

| Way | For | Against |
|---|---|---|
| **Each node keeps its own copy**, transferred from the cluster's secondaries (recommended) | Names under `greyrock.io` survive a cluster outage, as they do today. `bao.greyrock.io` and the NAS's names are among them | One more zone on each node |
| dnsdist asks the cluster's BIND, as zariel's does | No copy | With the cluster down, every `greyrock.io` name is gone, OpenBao's too |

**The shared address**

| Way | For | Against |
|---|---|---|
| **BGP with ECMP** (recommended) | All nodes serve; the reference's way; the NAS already announces an address over BGP | RouterOS has BGP multipath only [since 7.22](https://download.mikrotik.com/routeros/7.22/CHANGELOG); untested on these routers |
| BGP, one node preferred | Works without multipath | One node carries the load; a failover moves everyone |
| VRRP | No router change | One node at a time, and not used anywhere here |

The second is the fallback if the ECMP test fails. Only route preferences differ, so nothing else changes.

## Overview

```
client ─► 10.1.25.22 (BGP, ECMP) ─► dns-01 │ dns-02 │ dns-03      each node, on its own:

  dnsdist :53 ─┬─ internal.greyrock.io, private reverse zones ─────► BIND
               ├─ *.greyrock.io ─► BIND ─ no such name ─► recursion
               ├─ filtered and guest networks ─► Blocky ─► recursion
               └─ servers, containers, management (VLAN 20, 30, 99) ► recursion

  recursion = local Knot ─► resolver-01 / resolver-02 (Knot, from the root, over WireGuard)
              if that fails ─► Quad9, Cloudflare over TLS

internal names:  Kea (dhcp-01, dhcp-02), static list ─ TSIG updates ─► BIND primary on dhcp-01, secondary on dhcp-02 ─ transfer ─► dns-01, dns-02, dns-03

greyrock.io:     external-dns ─ TSIG updates ─► BIND primary in the cluster ─► 2 secondaries there ─ transfer ─► dns-01, dns-02, dns-03
```

| Host | Runs | Also keeps |
|---|---|---|
| dns-01 | dnsdist, Blocky, Knot, BIND (secondary of every zone), FRR | |
| dns-02, dns-03 | the same | |
| dhcp-01 | Kea primary, `kea-dhcp-ddns`, `kea-sync`, BIND primary of the internal zones | |
| dhcp-02 | Kea standby, `kea-dhcp-ddns`, `kea-sync`, BIND secondary of the internal zones | |
| util-01 | the OpenBao unlocker, netboot | |
| resolver-01, resolver-02 | Knot | Gatus, Caddy, CrowdSec |

The three DNS nodes are the same but for name, address and keys: any of them can be reinstalled from nothing and fetches its zones again.

`nixpkgs-stable` has modules for every part: `services.dnsdist` (2.1.3), `services.blocky` (0.38.0), `services.knot-resolver` (6.5.1), `services.bind`
(9.20), `services.kea.dhcp-ddns` (3.2.1) and `services.frr`.

## The DHCP nodes

Kea stays a hot-standby pair with automatic failover, as today, on two machines that serve no clients' DNS. Work on the DNS nodes no longer touches DHCP.

- **Addresses:** each has a hard-coded address of its own and takes over one of today's Kea addresses, `10.1.20.29` (dhcp-01) and `10.1.20.30` (dhcp-02). So the relays on
  the router and the switch, and Kea's peers, stay as they are.
- **The move** is one server at a time. The new machine gets the Kea address, starts without leases, and Kea's high availability copies them from the partner; the
  second moves once both are in `hot-standby` again. The peers' names in the configuration have to agree on both servers at every point of it.
- **`kea-sync`** runs on each with its own NetBox token, webhook and secret. Those of dns-01 and dns-02 are revoked and deleted after the move.
- **NetBox's webhook** goes straight to `kea-sync` on the host's own address, over HTTP and open to the cluster nodes only. It is signed, and it only starts a sync, which reads NetBox
  over HTTPS. The content of a change, a MAC and a name, crosses VLAN 20 in the clear; so do DHCP and DNS.
- **BIND** listens for the DNS nodes, the partner and Kea only; no client asks it.
- If dhcp-01 fails, dhcp-02 gives out addresses by itself, and every name stays: dhcp-02 and the DNS nodes answer from their copies for 4 weeks. Only names of new
  devices are missing until dhcp-01 is back, and come with the next renewal. Nothing has to be promoted by hand.
- The disks are encrypted and unlock by TPM, so both start without anybody after a power cut.

## The utility node

util-01 runs the OpenBao unlocker and netboot.

**Netboot** is one boot file over TFTP and has no state and no secret. It starts on util-01, then `next-server` for VLANs 10 and 20 in Kea changes to util-01's address, then it stops
on dns-01.

**The unlocker** is the one-node OpenBao with the transit key `nas-unseal`, through which the NAS's OpenBao unseals. It keeps today's rules: its API is open to the NAS
only, its keys are encrypted to its TPM, it starts by itself after a power cut, and it never reboots while the NAS's OpenBao is down or sealed.

- **It needs a TPM 2.0** for its keys. The owner's present M720q has one; the install reads it on this machine before anything else.
- **The transit key moves, it is not replaced.** The NAS's OpenBao and all its snapshots in B2 are sealed with it. The unlocker's data is copied from dns-01; the NAS's token is in
  it. The static key and the TLS key and certificate are new, made by the owner, with originals in the owner's 1Password as today.
- The NAS's token at the unlocker is renewed only at the one in use and lapses after 768 hours. So the NAS has to use util-01 within 32 days of the copy, or the data is
  copied again.
- **No OpenBao agent** on this machine: what unseals OpenBao must not need it. My call.
- **The move:** both unlockers run side by side until the NAS has unsealed through the new one. Only then does the NAS's `seal "transit"` stop pointing at dns-01. The NAS must not
  restart while that is unproven. dns-01's copy is deleted after a full reboot of the NAS has unsealed through util-01, and the old static and TLS keys go with it.

## The DNS nodes

### dnsdist

It listens on the shared address and the node's own, and on a loopback port that always goes to recursion, for Blocky. Rules, in order:

1. `internal.greyrock.io` and all private reverse zones go to BIND, for every client.
2. The name `greyrock.io` itself goes to recursion. BIND holds only an SOA and NS there, and would hide the public mail records.
3. Names below `greyrock.io` go to BIND. On NXDOMAIN with an empty answer section dnsdist asks recursion instead (`setRestartable()` and `restart()`). This replaces
   Technitium's Forwarder zone. NXDOMAIN with an alias in the answer, whose target is missing, stays as it is. A name that exists in BIND with another type stays empty and does not fall through.
4. The rest goes by client network, with the groups of today: 10.1.20.0/24, 10.1.30.0/24 and 10.1.99.0/24 to recursion, everything else to Blocky.

Recursion is a pool with Knot first and Quad9 and Cloudflare over TLS after it. A SERVFAIL from Knot is restarted on the second group, as Technitium
does today. A health check covers a Knot that does not answer at all; its name must not be one with a long TTL such as the default
`a.root-servers.net`, which the cache would keep answering.

dnsdist has no cache of its own. It passes the client address to Blocky with `useClientSubnet` and a /32 prefix, and to nothing else.

### Blocky

Networks and lists are those of home-ops `docs/network/dns-dhcp.md`, "Blocking", in Blocky's `clientGroupsBlock`; it takes the client address from
dnsdist (`ecs.useAsClient`, not forwarded). HaGeZi's lists are used in the format with `*.`, because Blocky's plain domains do not cover
subdomains. The guest group has only the adult list. Answers are NXDOMAIN with a 120-second TTL.

`rebindingProtection` is on, with today's allowed domains. As today, it does not cover the servers, container and management networks.

**Query log:** Blocky writes every query to the journal (`queryLog.type: console`), and Vector (`services.vector`) on the node sends them to the cluster's VictoriaLogs, with
client, name, answer, reason and node. So one search in Grafana covers all three nodes. Vector buffers on disk while the cluster is down. The nodes get an insert-only
way in, limited to their three addresses; the read side stays closed to them.

- They are kept 14 days, as all logs in VictoriaLogs are (owner, 2026-12-31). Technitium keeps 90.
- Queries that do not pass Blocky (servers, internal names) are not logged. My call.
- There is no web console any more; dashboards and the log are in Grafana.

### Knot Resolver

Forwards everything to `10.254.53.2` and `10.254.53.6`, validates DNSSEC and serves stale answers. Knot picks the faster upstream; Technitium
asked both at once. Its stale limit is one day by default, and today's is three. Knot tries the VPSs for two to four seconds before it gives an old answer, longer than
Blocky waits, so dnsdist's last choice is a second port of Knot that gives it at once.

### BIND

| Zones | Primary | Secondaries |
|---|---|---|
| `internal.greyrock.io`, `1.10.in-addr.arpa`, `255.255.10.in-addr.arpa` | dhcp-01 | dhcp-02, and from both all three DNS nodes |
| `greyrock.io` | the cluster ([below](#bind-in-the-cluster)) | two in the cluster, and from them all three DNS nodes |

Secondaries transfer on notify and keep answering without their primary (SOA expiry 4 weeks, my call). Other private reverse names are answered by empty
zones that the configuration declares: BIND drops its built-in ones under a global `forward only`.

On dhcp-01, each writer has its own TSIG key and an `update-policy` that limits it:

| Key for | May change |
|---|---|
| Kea on dhcp-01 and dhcp-02, one each | A and DHCID in `internal.greyrock.io`; PTR and DHCID in the reverse zones |
| the static list | `internal.greyrock.io` and the reverse zones, through BIND's local session key |
| dhcp-02 and the three DNS nodes | nothing; transfers only |

On the DNS nodes BIND allows recursion only to dnsdist on the same node and forwards it to dnsdist's recursion port, so that an alias to a public name gets a full answer, also from the fallback.

The secondaries are the backup of dhcp-01's zones, and `TechnitiumBackup` with its B2 bucket goes. **A reinstalled dhcp-01 must not start empty**: the secondaries
would either ignore it or copy the empty zones, and the names would be gone everywhere. If its zone files are missing, it first fetches the zones, with their
serials and DHCID records, from dhcp-02 or a DNS node, and does not start as primary when it cannot. Only the very first install starts empty, with an explicit
setting that is removed afterwards. If all copies are lost, the names come back from this repository and the next renewals.

### BIND in the cluster

Follows zariel's `bind/primary`, `bind/secondary` and `external-dns/bind`, in home-ops `kubernetes/apps/network/`:

- **Primary:** one pod with a volume that kopiur backs up hourly and restores by itself, `greyrock.io` as a zone that takes updates from the two external-dns keys only. Reached only inside the cluster.
- **Secondaries:** a StatefulSet of two, with a disruption budget and spread over nodes, notified by the primary with a key. Each has its own load-balancer address
  from Cilium's pool. Both addresses are announced by k8s-01, the only cluster node that speaks BGP.
- Each has a bind-exporter and a network policy.

Two things differ from zariel's, because the nodes keep a copy: the secondaries allow transfers to the three nodes, with a key per node, and notify them. The
nodes list both, so one can be down. Each node in turn lets the primary take `greyrock.io` back, with the same key.

If the primary's volume is lost, or the cluster is rebuilt, kopiur fills the new volume from the last snapshot. Before BIND starts, it takes the zone from a secondary or a DNS node
if one has a newer serial, because a snapshot can be an hour old. It does not start empty after the first install.

### The shared address

`10.1.25.22/32`, beside the NAS's `10.1.25.21` and outside Cilium's pool (`.30` to `.199`). The three nodes share AS 64517. My call; both go in NetBox first.

FRR announces it while a check on the node passes: BIND answers the SOA of `internal.greyrock.io`, and Blocky and Knot answer a name they hold
themselves. To begin announcing, the node must also have `greyrock.io`; losing that zone later does not withdraw it. **The check never depends on the internet or a VPS**: otherwise an outage there would withdraw all three nodes and take internal names with it.
Three failures withdraw, and three successes announce again. BGP timers are 3 and 9 seconds, so a node that loses power is gone in under 10 seconds.
FRR follows the address (`importCheck` in `nixos/modules/bgp.nix`; the NAS announces its own without that).

DHCP hands out the shared address first and dns-03's own address second, so clients still have DNS if BGP breaks.

### Starting after a power cut

OpenBao runs on the NAS, `bao.greyrock.io` is an internal name, and the NAS will get its address from Kea. So **the DNS nodes and the DHCP nodes must each start with nothing
else running**. With today's modules they would not:

- A unit that reads a secret waits for its file in `/run/secrets`, which is empty after a boot until OpenBao answers. BIND would wait for its TSIG keys,
  OpenBao's name for BIND.
- Kea starts after `kea-sync`, which waits up to 5 minutes for its NetBox token and then stays down.

Therefore:

- The TSIG keys are kept on the node's disk (`path` in `mySystem.openbaoAgent.secrets`, root and the service only), so a reboot uses the last ones. The
  agent still replaces them when they change. All these machines have encrypted system disks.
- Kea starts from the configuration on its disk and no longer waits for `kea-sync`; only a first install does. `kea-sync` waits for its secrets without
  a limit (`waitForServer`).
- The DNS and DHCP nodes have `bao.greyrock.io` in `/etc/hosts`, as the VPSs do.
- Blocky keeps its lists on disk and starts without downloading them.

## Names

### From Kea

- `kea-sync` adds `hostname` to each reservation from NetBox's `dns_name`. **It does not today**: it sends only the MAC, the address and a description.
- Kea sends updates through `kea-dhcp-ddns` on the same host, to dhcp-01's BIND.
- `ddns-update-on-renew` is on, and Kea's lease cache is off (`cache-threshold` 0), because a renewal from the cache sends no update. An update lost while dhcp-01 was down is made again at the next renewal. A lost removal is
  not: the old name stays until it is used again or removed by hand. The alert on failed updates covers it once it has a source ([step 2, task 7](dns-redesign-plan/step-2-dhcp-nodes.md#task-7-kea-writes-names)), and the command goes in the runbook. My call.
- Devices without a reservation register the name they send, on VLANs 10, 20, 50, 60 and 99. Guest, Work and VLAN 1 register nothing. My call.
- Conflict handling stays at `check-with-dhcid`: a device cannot take over a static name or another device's.

None of the 152 names in NetBox's `internal.greyrock.io` is used twice or has an IPv6 address, so one A record per lease loses nothing.

Three things differ from today:

1. **A name exists only while its lease does.** With today's 8-hour leases, a desktop asleep overnight would lose its name, also for waking it by
   name. Reserved devices therefore get 7-day leases (a class on `KNOWN`) and still renew every 4 hours. Addresses are reserved, so nothing runs out.
2. **A changed name in NetBox** reaches DNS at the device's next renewal, within 4 hours, not within seconds.
3. **Replaced hardware** with the same name but a new MAC is refused until the old lease is deleted (`lease4-del` with `update-ddns`). This goes in
   the runbook.

### Static list

These devices have a hard-coded address and never ask Kea. Reviewed on 2026-12-31: every address NetBox names in `internal.greyrock.io` was compared with
the leases in both Keas' logs for 24 hours (three lease times), and each one without a lease was checked where the last column says.

| Kind | Names | Count | Hard-coded according to |
|---|---|---|---|
| DNS nodes | `dns-01`, `dns-02`, and `dns-03` to come | 3 | `network.static` here; `ip a` on the first two shows no dynamic address |
| DHCP nodes | `dhcp-01`, `dhcp-02`, both to come | 2 | `network.static` here |
| Utility node | `util-01`, to come | 1 | `network.static` here |
| Pods with a fixed address | `bambuddy`, `scrypted-internal`, `scrypted-video` | 3 | their HelmReleases in home-ops |
| Router and switches | `office-gw`, `office-crs309`, `gameroom-crs309`, `garage-crs309`, `office-c08zp`, `office-c08pf`, `gameroom-c08zp`, `gameroom-c08pf`, `garage-c08zp`, `garage-c08pf` | 10 | `netbox-inbound`, which reads the static addresses from the running configurations hourly; its last run had no errors |
| Ruckus Unleashed | `unleashed` (floats to the master), `unleashed-master` (the R750) | 2 | home-ops `docs/network/wifi-baseline.md`, and no lease; not read on the controller |
| VPS tunnel addresses | `resolver-01`, `resolver-02`, `public-edge`, `fluxer` | 4 | `wgHome.address` here |
| Not a device | `k8s` (the API's address), `wpad` (sinkhole), `dns-probe` (monitoring) | 3 | |

28 names. Everything else uses DHCP and gets its name from Kea, including the eight other APs, the Talos nodes, the KVMs, the NTP servers, the cameras and
tailscale-exit-01; all of these took a lease in that day. `living-room-tv` and `withings-thermometer` did not, and did not answer a ping: they are off, and
come back with their next lease. dns-01 and dns-02 each took a lease while being installed and have been static since. The `.vps.greyrock.io` names in
NetBox are public and stay at deSEC.

The NAS is hard-coded today (`10.1.20.12`, `network.static`) and moves to DHCP, so it is not in the list. Its reservation is already in NetBox. `mySystem.network.dhcpInterface`
needs to learn the MTU of 9000 and the second address `10.1.25.21/32`, which stays configured here. It is a pull request of its own, and has to be live before
step 4, or `nas.internal.greyrock.io` has no source. From then on the NAS needs a running Kea to come up after a power cut:
[Starting after a power cut](#starting-after-a-power-cut).

NetBox tags `dns-01`, `dns-02`, both Kea addresses, `bambuddy` and `scrypted-internal` as `dhcp-reservation` although they never ask for a lease.
The tag comes off when the list goes live, so that it means what it says; their addresses are outside the pools or, for VLAN 10's `.6`, the pool
(`.6` to `.254`) must first start at `.7`.

The list is one Nix file, addresses from `nixos/addresses.nix` where they are there already. BIND owns the file of a zone that takes updates, so NixOS
cannot write it. A service on dhcp-01 applies the list with `nsupdate` at start and on every change, with PTRs, and removes names it added before that
are gone from the list.

### From the cluster and this repository

The Technitium external-dns is replaced by two, both with the built-in `rfc2136` provider, writing to the cluster's BIND by its Service name with TSIG, reading the
records by zone transfer, `policy: sync`:

| Instance | Sources | Owner id |
|---|---|---|
| `externaldns-bind` | `gateway-httproute`, `service` | `main` |
| `externaldns-bind-crd` | `crd` (DNSEndpoints) | `main-crd` |

Different owner ids keep one from deleting the other's records. Both take only what is labelled `dns-scope in (internal,shared)`, and the
deSEC one `dns-scope in (external,shared)`: `internal` is home only, `external` public only, `shared` both, and a name without the label is published nowhere (owner, 2026-12-31). The second one manages A, AAAA,
CNAME and TXT; external-dns 0.24 has no HTTPS. `mySystem.dnsRecords` and that file stay as they
are. `externaldns-desec` is not touched.

## VPS resolvers

Knot replaces Technitium in `nixos/modules/resolver.nix`: recursion from the root, DNSSEC validation, QNAME minimization, no client subnet, no query log,
listening on the tunnel address only. dns-03 joins the allowed clients there, in the tunnels' `AllowedIPs`, and in the router's rules. The
Technitium console sites go; the Gatus sites stay, and Gatus also checks dns-03 and the shared address. resolver-02 goes first, resolver-01 after it.

This part does not depend on the home nodes: today's Technitium can use Knot upstreams, so it is step 1.

## Router and cluster

- Both routers accept the shared address from the three nodes, with multipath.
- The redirect for clients with a hard-coded resolver goes to the shared address. Today it goes to dns-01 only, so those clients have no DNS while
  dns-01 is down.
- The address list `dns` and the rule `dns to dns servers` get the shared address and dns-03.
- The Talos nodes, and through them CoreDNS, use the shared address and dns-03.

## Monitoring

On a DNS node Vector collects the metrics of dnsdist, Blocky, Knot and BIND on loopback and serves them on one read-only port, because Blocky's and Knot's own ports can also change
settings. On the DHCP nodes the exporters of Kea and BIND, which can only be read, listen themselves.

Prometheus scrapes dnsdist, Blocky, Knot and BIND on every DNS node, Kea and BIND on the DHCP nodes, and the cluster's three BINDs. Alerts: a part is down; a node does not announce the address; a zone's serial differs between
its servers for 15 minutes; dnsdist is using the public fallback; `kea-dhcp-ddns` fails updates; a blocklist is older than 48 hours; a
node sends no query logs. Five dashboards: DNS overview, the performance of each layer, queries, BIND, and DHCP. The blackbox probes
ask each node and the shared address for an internal, a `greyrock.io` and a public name.

## Secrets

Each is new, has one consumer and is recorded in the pull request that uses it.

| Secret | Path | Used by |
|---|---|---|
| TSIG key, Kea | `kv/hosts/<host>/kea-ddns-tsig`, one per host | Kea on dhcp-01 and dhcp-02 |
| NetBox token and webhook secret | `kv/hosts/<host>/kea-sync`, one per host | `kea-sync` on dhcp-01 and dhcp-02 |
| TSIG key, transfer | `kv/hosts/<host>/bind-transfer-tsig`, one per host | BIND on dhcp-02 and on each DNS node, from dhcp-01 and dhcp-02 |
| TSIG key, external-dns | `kv/cluster/bind-external-dns` | `externaldns-bind`, to the cluster's primary |
| TSIG key, external-dns for DNSEndpoints | `kv/cluster/bind-external-dns-crd` | `externaldns-bind-crd`, to the cluster's primary |
| TSIG key, cluster transfer and notify | `kv/cluster/bind-transfer` | the cluster's primary and secondaries |
| TSIG key, `greyrock.io` transfer | `kv/hosts/<host>/bind-cluster-tsig`, one per host | BIND on each DNS node, from the cluster's secondaries |

Whoever checks a key reads it too: dhcp-01 the Kea key of dhcp-02 and all transfer keys, dhcp-02 the transfer keys of the DNS nodes, the cluster the nodes' `bind-cluster-tsig`. The
policies have to allow exactly those paths. dns-03, dhcp-01 and dhcp-02 each need an AppRole.

These lose their reader and are revoked and soft-deleted in the step that removes it: `kv/shared/technitium`, `kv/cluster/technitium-external-dns`,
`kv/hosts/dns-01/` `technitium-dns-sync`, `netbox-dns-sync`, `technitium-backup`, `technitium-backups-age` and
`backblaze-b2-technitium-backups`, `kea-sync` under `kv/hosts/dns-01/` and `kv/hosts/dns-02/`, and `kv/hosts/resolver-01/technitium` and `kv/hosts/resolver-02/technitium`. NetBox's webhook for `dns-sync` goes too.
The Caddy credentials of dns-02 and dns-01 lose their reader in steps 6 and 8.
Three of them, `kv/shared/technitium`, `technitium-backups-age` and `backblaze-b2-technitium-backups`, are needed to restore Technitium, so they stay until step 9,
30 days after step 8.

## Order

Each step is live before the next starts, except that 1 and 2 can run side by side. The owner's go is needed before Kea moves in step 2, and before each of steps 5 to 9.

1. **VPSs to Knot**, resolver-02 first.
2. **The DHCP nodes.** Install dhcp-01 and dhcp-02 with BIND, and apply the static list. Move Kea to them, one server at a time. Then Kea registers names, a few
   devices first. `dns-sync` carries on writing to Technitium, so clients notice nothing.
3. **dns-03 and BIND in the cluster**, the whole new stack, serving nobody. The two new external-dns write to the cluster's BIND **beside the old one**, which carries on.
   The NAS moves to DHCP.
   So the zones start empty, are filled by what will fill them for good, and stay current through every later step. Nothing is imported, which Kea and
   external-dns would refuse to take over.
4. **Compare** after a day of renewals: ask dns-03 and Technitium for every name of both zones and a day's queries. Every difference is explained.
5. **Shared address** from dns-03 alone. Test it from every VLAN, then move one VLAN to it by DHCP.
6. **dns-02**: Technitium out, the new stack in. Test ECMP and pulling power with two nodes.
7. **Everyone**: DHCP on all networks, the redirect and the Talos nodes go to the shared address, and so do the NixOS hosts
   with fixed resolvers. Wait a day, until nothing asks dns-01's Technitium any more.
8. **dns-01**: Technitium out, the new stack in. `dns-sync`, the Technitium external-dns and the backup stop.
9. **Clean-up**: secrets, the B2 bucket, Technitium's state, alerts and documentation. And `cadshosting.com` at home, a second zone beside `greyrock.io`.

**The utility node** is a side step, U: at any time before step 8, but never while the NAS's change to DHCP (step 3) or a change to dns-01 is under way. The owner's go is needed
before the NAS uses it.

Until step 8 dns-01's Technitium stays complete, and going back means pointing DHCP and the redirect at it again. After it, going back is a revert and a
restore of the last Technitium backup, so that is deleted only 30 days after step 8.

## To prove on the way

| What | If it fails |
|---|---|
| NXDOMAIN from BIND restarts on recursion, and SERVFAIL from Knot on the fallback, within a client's 2-second timeout | Knot takes over the split between BIND and public names |
| Aliases from `greyrock.io` to `internal.greyrock.io` and to public names get full answers | external-dns writes addresses instead |
| Multipath on office-gw and on office-crs309 with hardware routing, for UDP and TCP. Step 3 checks versions (7.25.2 and 7.25.1 in NetBox, both above 7.22) and syntax; only step 6 has two nodes to prove it with | One node is preferred |
| The 7-day lease for reserved devices, and names surviving a failover between the two Keas | Longer leases for every client on those VLANs |
| All nodes start with OpenBao, NetBox, the cluster and the internet unreachable: internal names, DHCP, and the NAS getting its address | Fix before step 5 |
| Reserved hostnames, which Kea also sends to the client, do not rename a machine. The Talos nodes set their own name (`HostnameConfig`), so they should not be affected; check one worker first | Send them to DNS only, or make the machine ignore them; before Kea gets the hostnames |
| Kea's move: the new server gets every lease from its partner, and no client loses its address | Revert: the old server takes its address back and copies the leases the same way |
| dhcp-01 reinstalled: it takes its zones back from a secondary, and no name disappears | Fix before Kea writes names |
| With the cluster stopped, all nodes still answer `greyrock.io` names; with the primary's volume emptied, no name disappears | Fix before step 5 |
| The NAS's OpenBao unseals through util-01, and an old snapshot still opens (step U) | The NAS goes on using dns-01's unlocker, which still runs |
| `kea-dhcp-ddns` against BIND with these policies: add, renew, expire, conflict | Adjust the policy |

A VM test in `nixos/tests/` covers everything except the router: rules, fallback, zone transfer, Kea to BIND, withdrawal of the address, and a start without OpenBao.

## Left to the builder

Module layout and option names, ports on loopback, the exact health-check names, dashboards, and how the static list is written, as long as the behavior above
holds.
