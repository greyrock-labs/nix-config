# Step 5: dns-02 becomes a node

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "The nodes", "The shared address".

**Needs the owner's go.** The request states: Technitium on dns-02 stops; its address `10.1.20.25` then answers from the new stack for everyone who has it as second resolver; Kea on it keeps running; and later a
test in which the owner pulls dns-03's and dns-02's power.

**Result:** two nodes announce `10.1.25.22`, and either can go without anyone noticing.

**Start only when** step 4 has been live for a day without a DNS alert, and step 2's rows that block step 5 are good.

## Task 1: the other ends of dns-02's keys

- [ ] Make `kv/hosts/dns-02/bind-cluster-tsig` and `kv/hosts/dns-02/bind-transfer-tsig` ([how](../dns-redesign-plan.md#making-a-tsig-key)).
- [ ] home-ops: the cluster's secondaries get the key `cluster-dns-02`, a transfer permission and a notify for `10.1.20.25` port 5301. Merge. One secondary restarts at a time, and both have the zone.
- [ ] nix-config A: on dns-03 `primary.secondaries = [ "dns-02" ]`. Merge. dns-03's serials are unchanged, and it still announces.

Both are harmless while dns-02 does not listen on 5301.

## Task 2: dns-02 switches

- [ ] Before: dns-01's Technitium and Kea are good (blackbox, `ha-heartbeat` `hot-standby`), dns-01's nightly Technitium backup is there. Nothing else waits to be merged.
- [ ] nix-config B, dns-02's host only: trait `dns` off, `dnsNode` on, `dnsNode = { address; announce = true; }`; `network.static.dns` = `127.0.0.1`, then dns-03 and dns-01. In dns-03's host: dns-02 in the reboot check.
  Trait `kea` stays. `dns-02.greyrock.io` (the console) leaves the DNSEndpoint; nothing else does.
- [ ] The technitium external-dns names `dns-02.greyrock.io` as its failover URL. It stays there unused; only an outage of dns-01 would show it. Say so in the pull request.
- [ ] Docs: `docs/servers/README.md`.
- [ ] The owner's go. Merge outside the evening. dns-02's DNS is away while it switches; clients have dns-01, or `10.1.25.22` from dns-03. Watch `comin_deployment_info`, not SSH.
- [ ] dns-02 answers everything of step 4's table at `10.1.20.25`; all zones' serials equal dns-03's and the cluster's; `scripts/compare-dns.py --old 10.1.20.23 --new 10.1.20.25` has only explained differences.
- [ ] Kea: `hot-standby` on both, names still arrive.
- [ ] `dns_shared_address_announced` is 1 on both nodes. Without multipath each router now has a second, unused path.

**Rollback:** revert B. Technitium's state is still on dns-02's disk (`/var/lib/private/technitium-dns-server`), and it takes the zones from dns-01 again. dns-01's console shows dns-02 as unreachable until then; do not
remove it from the cluster there.

## Task 3: ECMP

Uses what step 2, task 9 recorded about versions, option and hardware.

- [ ] Owner's go for the exact commands: `multipath` on the BGP instance of office-gw and of office-crs309, for two paths now and three from step 7 (set 3 at once).
- [ ] Both routers show two active next hops for `10.1.25.22/32`. No other prefix changed: compare the route tables before and after, the cluster's addresses especially.
- [ ] From 20 different source ports or more, on VLAN 10 and VLAN 50: both nodes get queries (dnsdist's query counters). A single client on one node is fine; one node getting everything from every client is not.
- [ ] TCP: 100 connections with several questions each (`dig +tcp +keepopen`), none reset. A download over office-crs309 at full speed keeps its speed, so hardware routing still works; compare with the value before.
- [ ] **If it fails:** set multipath back, and prefer one node: an AS-path prepend or a lower local preference for dns-02 on the routers' import. Record it here; steps 6 and 7 go on the same way, and the design says so.

## Task 4: power

The owner pulls the plugs. A loop runs from VLAN 10, VLAN 50 and VLAN 20: one question every 200 ms, one second timeout, with the time of each failure.

- [ ] dns-02 loses power. Lost questions end within 10 seconds. DHCP goes on from dns-01.
- [ ] dns-02 back: it announces only after its checks pass, and no question fails when it does. Its zones are current.
- [ ] dns-03 loses power: the same. During it dns-02 answers all internal names, a Kea renewal goes through, and its lost update is made at the next renewal.
- [ ] dns-03 back: nothing to repair by hand; serials agree within 15 minutes.
- [ ] `sudo reboot` of each (a clean one): no question lost for more than 2 seconds.
- [ ] Alerts that will fire are told beforehand: `TargetDown`, `DnsNodeDown`, `DnsPartDown`, `KeaDdnsFailing`.

## Record

- [ ] The multipath commands, or the fallback. Seconds lost in each test.
