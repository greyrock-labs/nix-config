# Step 6: dns-02 becomes a node

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "The DNS nodes", "The shared address".

**Needs the owner's go.** The request states: Technitium on dns-02 stops; its address `10.1.20.25` then answers from the new stack for everyone who has it as second
resolver; and later a test in which the owner pulls dns-03's and dns-02's power.

**Result:** two nodes announce `10.1.25.22`, and either can go without anyone noticing.

**Start only when** step 5 has been live for a day without a DNS alert, step 3's rows that block step 6 are good, and [step 2's task 8](step-2-dhcp-nodes.md) is done: no Kea on dns-02 any more.

## Task 1: the other ends of dns-02's keys

- [ ] Make `kv/hosts/dns-02/bind-cluster-tsig` and `kv/hosts/dns-02/bind-transfer-tsig` ([how](../dns-redesign-plan.md#making-a-tsig-key)).
- [ ] home-ops: the cluster's secondaries get the key `cluster-dns-02`, a transfer permission and a notify for `10.1.20.25` port 5301; the primary gets the same key as a file of its own, `10.1.20.25 5301 /keys/cluster-dns-02.conf` in `bind/primary/resources/copies`, and egress to port 5301 of dns-02. Merge. One secondary restarts
  at a time, and both have the zone.
- [ ] nix-config A: on dhcp-01 and dhcp-02 dns-02 joins `bind.internal.secondaries`. Both read its transfer key; their policies allow it since step 2. Merge.
  dhcp-02 takes it at once and dhcp-01 after 30 minutes; wait for both (`comin_deployment_info`). The serials are unchanged, dns-03 still transfers, and Kea did not
  restart on either (its uptime in `status-get`).

Both are harmless while dns-02 does not listen on 5301.

## Task 2: dns-02 switches

- [ ] Before: dns-01's Technitium is good (blackbox), dns-01's nightly Technitium backup is there. Nothing else waits to be merged.
- [ ] nix-config B, dns-02's host only: trait `dns` off, `dnsNode` on, `dnsNode = { address; announce = true; peers = [ "dns-03" ]; }`; the host's own
  `network.static.dns` goes, because the trait sets it. In dns-03's host: `peers = [ "dns-02" ]`, its reboot check. `dns-02.greyrock.io` (the console) leaves the DNSEndpoint; nothing else does.
- [ ] The technitium external-dns names `dns-02.greyrock.io` as its failover URL. It stays there unused; only an outage of dns-01 would show it. Say so in the pull request.
- [ ] Docs: `docs/servers/README.md`.
- [ ] The owner's go. Merge outside the evening. dns-02's DNS is away while it switches; clients have dns-01, or `10.1.25.22` from dns-03. Watch `comin_deployment_info`, not SSH.
- [ ] dns-02 answers everything of step 5's table at `10.1.20.25`; all zones' serials equal dns-03's, the DHCP nodes' and the cluster's;
  `scripts/compare-dns.py --old 10.1.20.23 --new 10.1.20.25` has only explained differences.
- [ ] A name Kea writes now is on dns-02 within seconds: a client's renewal, or a new lease.
- [ ] `dns_shared_address_announced` is 1 on both nodes. Without multipath each router now has a second, unused path.

**Rollback:** revert B. Technitium's state is still on dns-02's disk (`/var/lib/private/technitium-dns-server`), and it takes the zones from dns-01 again. dns-01's
console shows dns-02 as unreachable until then; do not remove it from the cluster there.

## Task 3: ECMP

Uses what step 3, task 7 recorded about versions, option and hardware.

- [ ] Owner's go for the exact commands: `multipath` on the BGP instance of office-gw and of office-crs309, for two paths now and three from step 8 (set 3 at once).
- [ ] Both routers show two active next hops for `10.1.25.22/32`. No other prefix changed: compare the route tables before and after, the cluster's addresses especially.
- [ ] From 20 different source ports or more, on VLAN 10 and VLAN 50: both nodes get queries (dnsdist's query counters). A single client on one node is fine; one node
  getting everything from every client is not.
- [ ] TCP: 100 connections with several questions each (`dig +tcp +keepopen`), none reset. A download over office-crs309 at full speed keeps its speed, so hardware
  routing still works; compare with the value before.
- [ ] **If it fails:** set multipath back, and prefer one node: an AS-path prepend or a lower local preference for dns-02 on the routers' import. Record it here;
  steps 7 and 8 go on the same way, and the design says so.

## Task 4: power

The owner pulls the plugs. A loop runs from VLAN 10, VLAN 50 and VLAN 20: one question every 200 ms, one second timeout, with the time of each failure.

- [ ] dns-02 loses power. Lost questions end within 10 seconds. DHCP does not notice.
- [ ] dns-02 back: it announces only after its checks pass, and no question fails when it does. Its zones are current.
- [ ] dns-03 loses power: the same. During it dns-02 answers all internal names, also one that Kea added a moment ago.
- [ ] dns-03 back: nothing to repair by hand; serials agree within 15 minutes.
- [ ] `sudo reboot` of each (a clean one): no question lost for more than 2 seconds.
- [ ] Alerts that will fire are told beforehand: `TargetDown`, `DnsNodeDown`, `DnsPartDown`.

## Task 5: what lost its reader

dns-02 served its console and `kea-sync` through Caddy with a certificate. Both are gone, so its `internalCaddy` is off and two credentials have no reader.

- [ ] When task 4 is good: `git grep` finds no reader; the owner deletes the token `caddy - dns-02` in deSEC; soft-delete `kv/hosts/dns-02/desec-caddy` and
  `kv/hosts/dns-02/google-trust-services-eab-caddy` (an EAB key cannot be revoked by itself; it is bound to that Caddy's account). The owner
  deletes Caddy's state on dns-02, `sudo rm -r /var/lib/caddy`: the private key of `*.greyrock.io` and the ACME account's key are in it. First check that the unit is gone. `caddy("dns-02", …)` leaves home-ops
  `docs/network/tools/desec_tokens.py`.
- [ ] An hour later: `openbao-agent-host` on dns-02 is quiet, no DNS alert. A revert of task 2 after this has Technitium without its console until both are made
  again; DNS itself does not need them.

## Record

- [ ] The multipath commands, or the fallback. Seconds lost in each test.
