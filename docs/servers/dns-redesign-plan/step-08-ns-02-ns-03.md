# Step 8: ns-02 and ns-03 join

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "The DNS nodes", "The shared address".

**Needs the owner's go** for task 2, which makes them answer clients, for the switch's commands, and for the test in which the owner pulls power. dns-01 and dns-02 are not touched: Technitium goes on serving
everyone but the owner's workstation.

**Now:** ns-01 alone answers at `10.1.25.22`, for the owner's workstation. Everyone else uses Technitium.

**After it:** three nodes announce `10.1.25.22`, and any of them can go without anyone noticing.

**Start only when** step 7 has been live for a day without a DNS alert, and step 5's rows that block step 8 are good. Task 1 serves nobody, so the machines may be installed any time after step 5, task 2; its boxes for home-ops and for the comparison wait for step 5, task 3 and for step 6.

## Task 1: the install of both

As [step 5, task 2](step-05-ns-01.md#task-2-ns-01) for ns-01, for each of them: the machine read, its keys, its host directory, the install by the owner, Secure Boot, the TPM.
Only name, address, MAC, disk, `comin.deployDelay` and the reboot night differ: compare the files.

- [ ] For each an age key and a transfer key, in sops for itself and the gateway ([how](../dns-redesign-plan.md#making-a-tsig-key)).
- [ ] home-ops: scrape targets, and the `dns_node_*` probes get the two added; the log route has them since step 5. The cluster's BIND needs nothing: it answers all three nodes already.
- [ ] nix-config A: both hosts, without `announce`; on the gateway both join BIND's secondaries, the address list `dns`, the rules for BIND's port 5301 in both directions, and the rule to the VPSs' resolvers, as ns-01 in step 5, task 2; on the VPSs both join `mySystem.resolver.dnsClients`. On the gateway BIND restarts and Kea does not (its uptime in `status-get`).
- [ ] `comin.deployDelay`: ns-02 none, ns-03 1800, ns-01 2700. `autoReboot.schedule`: ns-02 `*-*-01/2 05:30:00`, ns-03 `*-*-02/2 06:30:00`, ns-01 `*-*-02/2 05:30:00`.
- [ ] The owner installs them one after the other. Each passes step 5, task 2's "After it" with its own address, without `newZones`, which is gone since then, and gets its Gatus endpoint and Secure Boot as ns-01 did in D.
- [ ] Each answers everything of step 7's table at its own address, and the questions are in that node's own counters: without the address list the gateway would send them to dns-01, which answers as well. Its Knot reaches both VPSs, and dnsdist does not use the public fallback; its zones' serials equal ns-01's and the gateway's; `scripts/compare-dns.py --old 10.1.20.23 --new <node> --names FILE`, with the list made anew as in [step 6, task 2](step-06-compare.md#task-2-the-names), has only explained differences.
- [ ] A name Kea writes now is on all three within seconds.

## Task 2: they announce

- [ ] `office-crs309` accepts the shared address from both, as from ns-01 in step 7, task 1, by command. The gateway needs nothing: it has the address from the switch.
- [ ] nix-config B: `announce = true` on both, and `peers` on all three: the other two.
- [ ] The owner's go. Merge. `dns_shared_address_announced` is 1 on all three. Without multipath the switch has unused paths.

## Task 3: ECMP

Uses what step 5, task 4 recorded about versions, option and hardware.

- [ ] Multipath for three paths: on office-crs309 `multipath` on the BGP instance, the owner's go for the exact command.
- [ ] The switch shows three active next hops for `10.1.25.22/32`. From now on `10.1.25.45` has three as well, which the switch has learned since [step 3, task 4](step-03-router.md#task-4-the-clusters-bind-at-one-address-from-every-cluster-node): the `dig` loop from there runs again. No other prefix changed: compare the route tables before and after.
- [ ] From 20 different source ports or more, on VLAN 10 and VLAN 60: all nodes get queries (dnsdist's query counters). A single client on one node is fine; one node
  getting everything from every client is not.
- [ ] TCP: 100 connections with several questions each (`dig +tcp +keepopen`), none reset. A download over office-crs309 at full speed keeps its speed, so hardware
  routing still works; compare with the value before.
- [ ] **If it fails:** set multipath back, and prefer one node by the switch's import preference. Record it here; steps 9 and 10 go on the same way, and the design's "The shared address" is changed to say so.

## Task 4: power

The owner pulls the plugs. A loop runs from VLAN 10, VLAN 60 and VLAN 20: one question every 200 ms, one second timeout, with the time of each failure.

- [ ] Each node in turn loses power. Lost questions end within 10 seconds. DHCP does not notice. The others answer all internal names, also one that Kea added a moment ago.
- [ ] Each comes back: it announces only after its checks pass, no question fails when it does, and its serials agree within 15 minutes with nothing repaired by hand.
- [ ] Two at once: the third carries the house.
- [ ] `sudo reboot` of each (a clean one): no question lost for more than 2 seconds.
- [ ] Alerts that will fire are told beforehand: `TargetDown`, `DnsNodeDown`, `DnsPartDown`.

## Record

- [ ] ns-02 and ns-03: address, model, interface, MAC, disk, TPM.
- [ ] The multipath settings, or the fallback. Seconds lost in each test.
