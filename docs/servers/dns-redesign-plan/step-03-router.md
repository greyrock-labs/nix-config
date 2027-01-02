# Step 3: the router

Part of the [plan](../dns-redesign-plan.md). What exists already is in its ["Where we are"](../dns-redesign-plan.md#where-we-are) and in the [record](built.md).

**Now:** the RB5009 (`office-gw`, RouterOS) routes. Home Assistant has left the machine that becomes the router. The TPM module is ordered; the SFP+ card and the small switch are there.

**After it:** the NixOS router [`gateway`](../gateway.md) routes in place of the RB5009. DHCP still comes from dns-01 and dns-02, and DNS from Technitium.

**From the owner:** Home Assistant's move, the install, and a go for the swap and for each command on `office-crs309`.

**Start when** step 1 is done. Tasks 1 and 2 can run beside step 2. Task 4 follows the swap and needs step 2, task 2; step 4 does not wait for it, step 5 does.

## Task 1: Home Assistant moves to the spare NUC

The owner does this, backup and restore included (owner, 2027-01-01), and it needs no steps here. It stays Home Assistant OS on the bare machine, so its disk is not encrypted: an exception to the rule for new machines.

- [x] The reservation of `10.1.10.3`, still in NetBox at that time, has the NUC's MAC. The router's rules name that address, so none changes. 2027-01-02: changed in NetBox, the old leases deleted on dns-01 and dns-02; Home Assistant has the address and answers at `https://home.internal.greyrock.io`.
- [x] The owner says that it runs on the NUC and that the old box is free for step 3, task 2. 2027-01-02: the owner moved the disk and the network cable to the NUC. dns-01's JetKVM went with it and is `kvm-home-assistant`, still `10.1.20.24`. The owner wants nothing done on the old box before the TPM module is in it.

## Task 2: Build and test the router

- [ ] On the old box: BIOS, TPM, card, disk and MACs are read. The device gets the name `gateway`.
- [ ] (Made on 2027-01-02: [the router's rules](../gateway-rules.md), from `/export` and the counters. The owner looked through who may reach what on 2027-01-02.) `office-gw`'s whole configuration read and turned into a table: each rule, route, tunnel, list and service, and where it goes. From it the list of who may reach what, which the owner reads once. The list also has **what the gateway itself opens**, since output drops too: DNS, time, updates and the binary cache, `ddclient`, the relay of step 3, task 3, the logs, netconsole, and BIND to the DNS nodes. Both are kept in this page's pull request; secrets are not.
- [x] How `office-crs309` gets its /59, **the hardest open point**: the RB5009 does it with a script, and zariel has nothing to copy, because their IPv6 is off. Designed and tested in the VM before the swap, with the route to it and a prefix that changes. The way chosen is written into [IPv6](../gateway.md#ipv6). 2027-01-02, VM `gateway`: a client with the switch's DUID, IAID and hint gets it, and a device behind it reaches the internet; 95 seconds after the provider changed the prefix it has the new one. RouterOS itself is not tested.
- [ ] (2027-01-02: the client id is `01` and the MAC, the DUID is type 3 with the MAC, both as the module makes them. Left: the IAID, which the configuration does not show.) Read on `office-gw`: the DHCP client id, the DUID and the IAID it uses towards Spectrum.
- [ ] (Built on 2027-01-02, and the test passes. A hung machine that reboots and the count of failed boots are in the test `boot-fallback`. Not in one yet: the services that only a live line shows: netconsole, `ddclient`, `deployAt`.) `nixos/modules/gateway/` and the VM test `gateway`, named in `flake.nix`, `scripts/flake-vm-tests.sh`, `docs/ci.md` and `AGENTS.md`, or CI never boots it: a WAN with DHCP and prefix delegation, one client per VLAN, `office-crs309`'s part, a VPS, the cluster's BGP. It tests what each network may and **may not** reach, among it that a guest opens the voucher page's ingress on port 443 alone, and not the NAS,
  the redirect of DNS, a start with nothing else running, a broken change that undoes itself, and that no rule is missing from the table. As in zariel's tests: a rule set that does not load leaves the guard in place; a restart of networkd keeps the lease. Ours to write: `rescue0` is reachable then; a network without rules reaches nothing; the WAN's other side goes silent
  **with the link up**, and the default route is taken back; a changed VLAN that cuts the house off is undone; a start with the trunk unplugged, which then comes; a changed FRR configuration takes effect; a router advertisement names no DNS server.
- [x] Before the firewall: the modules `bgp` and `monitoring` open their ports with iptables (`networking.firewall.extraCommands`), which the gateway's nftables table does not see. They move to `mySystem.firewall` (`nixos/modules/firewall.nix`), which `bind`, `dhcp-node` and `matchbox` use since step 2, and the gateway's table is made from its two lists. Every server has one of them: the iptables rules each host gets are the same before and after, compared in the evaluated configuration. 2027-01-02: `networking.firewall.extraCommands` of all 11 hosts compared with `main`: ten are identical, the NAS has the same 21 rules in another order.
- [x] In the VM test, the proof from step 2 that BIND takes its zones back from a DNS node after a reinstall, now with this firewall. 2027-01-02, VM `gateway`: the router starts without a zone, waits, has the old names once the DNS node answers, and a new name is on the node within 30 seconds. Nobody else gets an answer at that port.
- [ ] (Built on 2027-01-02: `nixos/installer.nix`, and the VM test `installer` installs a small host with an encrypted disk from it without a network. Left: the image for the real host, which `flake.nix` gets with the host `gateway`.) An installer that needs no network (zariel's `gateway-installer`), so that the machine can be built again while the internet is away.
- [ ] Its age key and its secrets in sops, its token at deSEC, and `root`'s console password in the owner's 1Password, its hash handed over at the install. [step 1](step-01-sops.md) is done before.
- [ ] The install, by the owner, on the i210 with the temporary address `10.1.20.27`. It is only for the time behind the RB5009, and so is what goes with it: the default route and `10.1.10.0/24` by way of `10.1.20.1`, in place of the routes over the trunk, which would answer into a dead port. All of it changes back in one.
  It gets a disk passphrase of its own, `gateway - Disk Recovery Key`, generated by the owner in their 1Password and recorded in the table of [disk-encryption.md](../../migration/disk-encryption.md#what-it-gives). Without it a change of firmware or a dead TPM locks the disk for good.
- [ ] After the first boot: the Secure Boot keys, which the installer made because the host has `boot.secureBoot.enable` from the start, are enrolled, then the TPM ([secure-boot.md](../../migration/secure-boot.md)). `bootctl status` says Secure Boot is on, and a reboot needs no passphrase.
- [ ] On the bench, between two machines: NAT at 2.5G both ways through the small switch, one connection and many, with the firewall loaded; WireGuard; the CPU meanwhile. At least the speed of the RB5009 today,
  or the owner decides.
- [x] home-ops, prepared but not merged. 2027-01-02: branch [`router-after-swap`](https://github.com/greyrock-labs/home-ops/compare/main...router-after-swap), without a pull request until the swap; `flate test` passes and the BMC script's self-test too. `router-cert-updater-mikrotik` goes; the router leaves `netbox-inbound`, the documents and the logs' page; the BMC's new name, `kvm-office-gateway`, is on `main` since greyrock-labs/home-ops#146 (2027-01-02). Prometheus gets the gateway's `node-exporter`, `smartctl-exporter` and `comin` by the address `10.255.0.1`, labelled `gateway.internal.greyrock.io` with the port, and the alert `GatewayChangeUndone`. The gateway's firewall lets k8s-01 reach the three ports.
  With the merge `kv/cluster/mikrotik-cert-updater` has no reader; [step 4, task 3](step-04-dhcp.md#task-3-the-rb5009-retires) cleans it up. `kv/cluster/mikrotik-netbox-inbound` stays for the switches.
- [x] home-ops, merged: the way in for logs of [step 5, task 3](step-05-ns-01.md#task-3-query-logs-and-monitoring), with the gateway's address first, so its log is there from the first minute, and a receiver for netconsole. 2027-01-02: greyrock-labs/home-ops#144. `logs-insert.greyrock.io` answers a machine that is not on the list with 403, and the syslog of the other devices still arrives. A raw kernel line was stored by a VictoriaLogs started with the same arguments; the real port 6666 takes only `10.255.0.1`.

### For the builder

What [the router's page](../gateway.md) asks for, with where to copy it from and what stands in the way now. Facts were read on 2027-01-01 on `office-gw`, in home-ops `docs/network/` and in zariel's repositories.

- **zariel's files**, in `infra/systems/gateway` of zariel/nix-ops: `firewall.nix`, `frr.conf`, `hardening.nix`, `qos.nix` (download is limited through an `ifb` device), `rescue-link.nix`, `critical-units.nix`, `critical-slice.nix`, `lifecycle-lint.nix`, `spamhaus.nix`, `services.nix` (netconsole), `gateway-installer`.
- **The RB5009's rules are not copied.** It has 48 filter and 11 NAT rules and the IPv6 ones, and for some networks it allows what no rule forbids, the other way round. Each becomes a line in the list of who may reach what, or gets a reason why not.
- `guest: public names` (`10.1.25.41`) is carried over only until [step 9](step-09-everyone.md): until then Technitium answers guests with that address. `guest: voucher portal` stays.
- **BGP with `office-crs309` is new.** Now it and the RB5009 have static routes to each other, and both have sessions with the cluster and the NAS only.
- **IPv6:** the /56 belongs to the RB5009's DUID, made from `ether1`'s MAC. Its script `sync-office-pd` arranges the switch's /59 every minute.
- Router advertisements: `EmitDNS = false` on every network.
- A WAN without a link for three seconds changes nothing. The upload limit is measured on the bench and again after the swap.
- **The way back after a bad change:** networkd does not take back every change to links, hence the reboot into the previous system. The check asks the VPSs no name, because their resolvers refuse the gateway, which is right. It has to work before updates at 04:00 are turned on.
- **Updates at 04:00:** our comin module knows only a delay. So it is comin's manual confirmation, with a timer for `comin confirmation accept`.
- Counting failed boots: `mySystem.boot.fallback`, with systemd-boot. Limine has nothing for it.
- `root`'s console password: its hash is a file on the encrypted disk, written at the install.
- **`home-wan.greyrock.io`** is an alias of the RB5009's MikroTik cloud name now, written by external-dns from home-ops `kubernetes/apps/network/external-dns/desec/public-edge-dnsendpoint.yaml`. An alias and an address cannot stand at one name, so that entry and its TXT record go first, in task 3. The tunnels keep running meanwhile: a VPS looks the name up every five minutes and keeps the address it has. The AAAA goes too; the VPSs never use it (`wg-home.nix`). `ddclient` writes to `update.dedyn.io`; deSEC's documentation was read on 2027-01-01, and this is not tried yet. The gateway's token at deSEC gets two write policies, `home-wan` A and `home-wan` AAAA, beside the default one that denies. With A alone every update is refused (403), because `ddclient` cannot send `myipv6=preserve` (deSEC's `test_dyndns_permission`, read on 2027-01-01).
- Log prefixes are in the message, no longer in `app_name`, so home-ops `docs/network/syslog.md` changes.
- The TPM header `JTPM1` has 20 pins with one left out; the module is an AOM-TPM-9665V or a clone. Nothing is encrypted before it is seen working. The BMC is `kvm-office-gateway`.

## Task 3: The swap, routing only

**Needs the owner's go.** The request states: the internet, guest, cameras and the public sites are away for a few minutes; VLANs 10 and 20 keep each other and the NAS.

- [ ] Before the name changes hands: what `wg-home-endpoint` on the VPSs and CrowdSec's whitelist (here and in the cluster) do while `home-wan.greyrock.io` does not resolve. The tunnels have to stay, and the house must not be banned.
- [ ] home-ops: the entry `home-wan` goes. At deSEC the alias and its TXT record are gone. Then `ddclient` is started, not before.
- [ ] The day before the swap: `home-wan.greyrock.io` is an address at deSEC, written with the gateway's own token from behind the RB5009, where the public address is the same, and all four VPSs still have their tunnel.
  This comes before the swap and not with it, so that a fault in it is not mistaken for one of the swap.
- [ ] The RB5009's four WireGuard private keys are in `secrets/gateway/`, encrypted for the gateway and the owner, recorded, and compared by public key. Never printed. They stay for good (owner, 2027-01-01), so no VPS changes.
- [ ] DHCP still comes from dns-01 and dns-02, so the gateway relays to `10.1.20.29` and `.30` for its VLANs (dnsmasq, for this step only).
- [ ] The temporary address and its routes leave the i210 **before** the trunk is connected, for good: the pull request that takes them out of the configuration is merged and fetched before, and the owner confirms it on the console now. With the address the gateway would reach VLAN 20 by that port and not through `office-crs309`. The cable stays, for the BMC. By command alone, a restart would bring it back. The undo is not armed until its own box below, or it would take this back while the cables are out.
- [ ] The RB5009 off. The modem's cable goes to the small switch, which was connected to the gateway before, and the trunk to the gateway.
- [ ] Checks, from a list written in step 3, task 2: WAN address and /56 unchanged; each VLAN's client gets a lease, a name and the internet; each thing a VLAN may not reach stays out; four tunnels; BGP with the cluster and the NAS; the public sites from outside; IPv6 on VLANs 10, 20 and guest; the speed.
- [ ] A phone that is new to the guest Wi-Fi gets on it as today, with the voucher page; another name on that ingress answers it 403.
- [ ] `rescue0` from a laptop: SSH works, nothing else does.
- [ ] An hour without a fault. `10.1.20.14` has the name `kvm-office-gateway.internal.greyrock.io` in NetBox since 2027-01-02, which makes the names until step 10 and, in step 4, task 1, the first reservations file; it resolves. The device `office-gw` is deleted from NetBox, or `netbox-inbound` fails every hour on a router that does not answer. Then the home-ops branch `router-after-swap` of step 3, task 2 is brought up to date and merged, and the owner deletes the router from Unimus, whose stored exports have the WireGuard keys. So nothing logs in to the gateway as if it were RouterOS. Its three scrape targets are `up`. Its journal is in VictoriaLogs (`node:gateway`), and a line written to `/dev/kmsg` there comes in by netconsole (`log_source:netconsole`). Then step 4, task 1, the same day if the owner likes.
- [ ] Updates at 04:00. First the undo, on the real machine and with the owner's go, because the house is cut off for about five minutes: a change that closes the trunk takes itself back, and the alert comes. Then the timer is enabled, and a harmless change is seen to arrive at 04:00. Until then the owner confirms each change on the gateway.
- [ ] The BGP session with `office-crs309`, by command on the switch, with the owner's go. Checked: both learn what [BGP](../gateway.md#bgp) says, and with the **modem's** cable out of the small switch the gateway announces no default route. Then the static routes that the session replaced go, and both still reach everything.

**Only if the swap fails and cannot be repaired on the spot**: the cables back, and another day. The gateway then stands behind the RB5009 again: its temporary address is put back on the console, and its `ddclient` goes on writing `home-wan`, which nobody else does any more.

## Task 4: The cluster's BIND at one address, from every cluster node

As zariel's (owner, 2027-01-01; `bind/primary/app/service.yaml` and `cilium/networks/bgp.yaml` in zariel/home-ops). After the gateway's swap, so its side is done once. Now each secondary has an address of its own, `10.1.25.45` and `.46`, and only k8s-01 speaks BGP: `CiliumBGPClusterConfig` in home-ops `kubernetes/apps/kube-system/cilium/config/l3.yaml` leaves out
the nodes labelled `greyrock.io/workload` `ci` and `scrypted`.

- [ ] home-ops: one Service `bind`, type LoadBalancer, `10.1.25.45`, UDP and TCP 53, `externalTrafficPolicy: Cluster`, over the primary and both secondaries. Only ready pods: no `publishNotReadyAddresses` here. Its second address, `10.1.25.46`, is given up. The two Services per secondary stay for the notify, with their `clusterIP`, and become type ClusterIP.
  The address moves from one Service to the other in one pull request; nothing asks it yet.
- [ ] The primary answers the DNS nodes: its network policy gets what the secondaries' has, the three nodes and the cluster (`allow-query` is `any` on both already). Updates still need an external-dns key, transfers still the cluster's.
- [ ] A second `CiliumBGPClusterConfig` for exactly the two labels, with a peer config and a `CiliumBGPAdvertisement` of its own that selects the Service `bind` alone. That advertisement needs another label than `advertise: bgp`, which the existing peer config selects. k8s-01 announces it with everything else, as now.
- [ ] Hold time 9 and keepalive 3 seconds on all three nodes' sessions (90 and 30 today), so a node without power is out of the routes within ten seconds.
- [ ] `office-crs309` gets the peers k8s-02 (`10.1.20.31`) and k8s-03 (`10.1.20.33`), AS 64514, accepting `10.1.25.45/32` from them and nothing else, and passes that address on to the gateway; by command, with the owner's go. nix-config: the gateway takes `10.1.25.45` from the switch alone, not from k8s-01. home-ops `gen_crs309.py`, both baselines, `docs/network/dns-dhcp.md` and `docs/overview.md` follow.
- [ ] `office-crs309` has `10.1.25.45` from three nodes, and the gateway has it from the switch. `dig @10.1.25.45 greyrock.io SOA` from a pod, UDP and TCP, a hundred times: all answered, and all three pods get questions (bind-exporter). No DNS node exists yet, and a pod does not go by way of the switch: that is checked from ns-01 in step 5, task 2.
- [ ] home-ops: blackbox asks `10.1.25.45` for `auth.greyrock.io` over UDP and over TCP, with an alert.
- [ ] Delete one secondary, then the primary: a `dig` loop in a pod loses nothing but what was under way. Record. At the next restart of each node for another reason the same loop runs; that holds nothing up.

## Record

Filled in as it is measured; the later steps read it. No secret and no public address of the house.

- The machine: MACs, disk, BIOS, TPM
- Towards the provider: DHCP client id, DUID type and IAID
- Speeds on the bench and after the swap; the two CAKE limits
- How `office-crs309` gets its /59
- The commands given on `office-crs309`
