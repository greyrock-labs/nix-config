# Step 4: DHCP moves to the router

Part of the [plan](../dns-redesign-plan.md). What exists already is in its ["Where we are"](../dns-redesign-plan.md#where-we-are) and in the [record](built.md).

**Now:** two Keas on dns-01 and dns-02 give out addresses, with reservations that `kea-sync` takes from NetBox. `dns-sync` writes names from NetBox into Technitium. Both Keas start from their own disk since 2026-12-31.

**After it:** one Kea on the gateway, with the encrypted reservations of this repository, writes names into the BIND there. The RB5009 is retired. Technitium still answers everyone, and `dns-sync` still feeds it, so nobody notices.

**Needs the owner's go** for task 1, and for task 3.

**Start when** step 2 is done and the swap (step 3, task 3) has been good for an hour. Step 3, task 4 may still be open. Step 5 starts after task 2. Task 3 follows task 2; task 4 waits a week after the swap, task 5 a week after task 1, and both are done before step 10.

## Task 1: Kea moves

**Needs the owner's go.** The request states: for a few minutes nobody gets a new address; devices that have one keep it.

- [ ] `secrets/gateway/reservations` is made from NetBox with `scripts/reservations.py` and merged, and the gateway has opened it.
- [ ] Before: both old Keas in `hot-standby`, their leases equal (`compare-kea-leases.py`). What a client gets from the gateway is equal to theirs: the pools, the lease times, the DHCP options, and `next-server` with the boot file, as long as the trait `matchbox` is off. But for one pool: VLAN 10's starts at `.7` on the gateway from its first start, because `.6` is bambuddy's and has no reservation any more. Different on purpose, and not for a client to see (`kea-config.nix`): no HA, `ping_check`, `match-client-id` off, the retries for a socket, an interface for each network the router is in itself (not 10 and 20, which come through the relay). The export from NetBox is run once more and equals `secrets/gateway/reservations`. Both Keas have the same MACs and addresses and exactly six entries more, which are not exported because these never ask for a lease, although NetBox tags them `dhcp-reservation`: `dns-01`, `dns-02`, both Kea addresses, `bambuddy` and `scrypted-internal`. The names equal NetBox's `dns_name`; the old Keas have none to compare. From here on a reservation is changed in the file, and its name in NetBox too until step 10, for Technitium.
- [ ] Prepared and not active: `office-crs309`'s relays for VLANs 10 and 20 to `10.255.0.1`. Nothing relays VLAN 20 today.
- [ ] nix-config D: `kea.active = false` on dns-01 and dns-02. Both stop, and stay stopped over a reboot. **Look on both** that `kea-dhcp4-server` is gone.
- [ ] dns-01's lease files copied to the gateway once Kea has stopped there and nix-config E (the next box) is live, which makes the directory and holds Kea back until they are there, all of `kea-leases4.csv*`: Kea tidies up every hour and keeps the older leases in the second file. Their checksums are equal before Kea starts on the gateway. Once it runs, its `lease4-get-all` has every lease of dns-01's answer from just before the stop (`compare-kea-leases.py`), and only then do the switch's relays change. The copy goes over SSH by the owner's command and is deleted on the way. On the gateway the files go to `/var/lib/private/kea`, **owned by `nobody:nogroup`**, mode 0600: with the owner `kea` Kea does not start (VM, 2027-01-01).
- [ ] nix-config E, confirmed on the gateway: the relay of the swap goes, BIND starts, and Kea waits for the leases: `systemd.services.kea-dhcp4-server.unitConfig.ConditionPathExists = "/root/leases-are-here"`, as in the VM test `dhcp`. Once the files are there, the owner makes that file and starts `kea-dhcp4-server`. The line goes with the next pull request. E has `newZones` with all three zones, for this first start alone: without it BIND does not start, because nobody has them. It comes out in [step 5, task 2](step-05-ns-01.md#after-it). Then `office-crs309`'s relays.
- [ ] One client per VLAN renews and keeps its address, and one that is new gets one: 10, 20, 50, 60, 99, guest, work and VLAN 1. Every lease from before is still there; the new clients' come on top.
- [ ] A reservation added by pull request, confirmed on the gateway, and its device gets the address.
- [ ] The static names answer on `10.255.0.1:5301`, asked on the gateway itself, with a PTR for each in `10.1.0.0/16` and `10.255.255.0/24`.
- [ ] home-ops C: ScrapeConfigs `kea` (9547) and `bind` (9119), alerts for both and for free addresses per network, and the dashboard **DHCP** the owner asked for. Its `AGENTS.md` says that reservations exist only in NetBox: it names `secrets/gateway/reservations` and the script here instead.
- [ ] A day with no device that lost its address.
- [ ] Then netboot: `next-server` and the boot file of VLANs 10 and 20 change to Matchbox's. A real machine on VLAN 20 boots over PXE into the installer and answers SSH with the agent's key; one of the M720qs does, before its install. The owner starts it. The same over UEFI HTTP boot.

## Task 2: Kea writes names

- [ ] Subtests `kea-*` are good. Count the reservations by subnet: in VLAN 1, guest and work the 7-day class would apply too; the design wants it for reserved devices, so note how many.
- [ ] Pull request F: `mySystem.dhcpNode.ddns = true` (written and tested, `nixos/modules/dhcp-node/`) **together with** `hostnames`, never alone: without it every reserved device gets its name at once. `hostnames` = one Talos worker (`k8s-02` or `k8s-03`, not k8s-01), `todds-workstation` and `kvm-tailscale-exit-01`, each if it has a reservation. The option is readable here, so only names that are public already go in it.
- [ ] The pilot, after each has renewed: A, PTR and DHCID are in BIND; the lease is 604800 s; **the machine's own hostname is unchanged**, on the Talos worker above all.
- [ ] Unreserved clients on VLANs 10, 20, 50, 60 and 99 register the name they send; none on guest, work and VLAN 1. No refused update but conflicts.
- [ ] Pull request G: `hostnames` goes, so it is all of them.
- [ ] A lease that ends (a phone with its Wi-Fi off, unreserved): its name goes.
- [ ] A source for the alert on failed updates of `kea-dhcp-ddns`, and the alert.
- [ ] Documents: home-ops `docs/network/{dns-dhcp,router-baseline}.md`, and a runbook for a replaced device (`lease4-del` with `update-ddns`) and for a name that stayed.

## Task 3: The RB5009 retires

When task 2 is done, with the owner's go.

- [ ] home-ops, whose jobs have left `office-gw` alone since step 3, task 3: both users' credentials on it (`kv/cluster/mikrotik-cert-updater`, `kv/cluster/mikrotik-netbox-inbound`, as far as no switch uses them), `sync-office-pd`.
  Revoked and soft-deleted in the same task.
- [ ] `git grep office-gw` in this repository finds only history: the exception for it in `ssh-identity-guard.sh` and its test go first, because it lets the owner's login be used; then the peer's name and the comments in `wg-home.nix` and the VPSs' hosts.
- [ ] `office-gw` out of the documents (the static list lost it in step 2), with `docs/network/tools/gen_office_gw.py`, which makes the RB5009's import file. The RB5009 is reset: it holds the WireGuard keys the gateway goes on using.

## Task 4: Blocked addresses

A week after step 3, task 3, before or after step 4, task 3, so that a fault in the swap is not mistaken for a blocked address. The owner asked for both on 2027-01-01.

- [ ] Spamhaus DROP, IPv4 and IPv6, to and from every network, as zariel's `spamhaus.nix`: a table of its own, an update each day, the last good list kept on disk, and their check that no protected address is in it. Ours on top: a copy of the list in this repository for the first start, and a much shorter list changes nothing, like a failed download.
- [ ] China's and Russia's IPv4 ranges, as zariel has them: only between the internet and the cluster, both ways, from a list in this repository. Not for the other networks: devices and phones may use servers there.
- [ ] Neither blocks the four VPSs, Spectrum's gateway or a private address, whatever a list says. Visitors of the public sites come through the VPSs' tunnels: read whether the gateway sees their own addresses; if not, these lists do nothing for them.
- [ ] Before the China and Russia rule drops, it counts and logs for three days. What the cluster needs there (image registries, mirrors) is an exception or a reason not to do it.
- [ ] Counters in Prometheus, and an alert when the Spamhaus list is older than three days.

## Task 5: Kea leaves dns-01 and dns-02

When the move is a week old, and before step 10. [Step 5](step-05-ns-01.md) does not wait for it: it starts after task 2.

- [ ] nix-config H: trait `kea` off on dns-01 and dns-02; `kea-sync.py`, its module, its site and the parts of `scripts/test-netbox-sync.py` that test it; `mySystem.kea` of both and `addresses.dns-0x.kea` go. `kea-base.json` moves to `nixos/modules/dhcp-node/` (its path is also in `scripts/reservations.py`), with what `kea-config.nix` changes on it written in, and the VM test `dhcp` loses the old pair.
- [ ] Trait `netboot`, its module and `pkgs/netbootxyz-snponly` go in the same pull request, UDP 69 closed on dns-01. home-ops `docs/network/dns-dhcp.md` and `router-baseline.md` ("Network boot") name the gateway.
- [ ] The secrets, now without a reader: in NetBox the webhooks `kea-sync dns-01` and `kea-sync dns-02`, out of the event rule too, and the tokens of those names; then `kv/hosts/dns-01/kea-sync` and `kv/hosts/dns-02/kea-sync` soft-deleted.
- [ ] The owner removes `/var/lib/private/kea` on both: old leases and the reservations' MACs.
- [ ] In pull request H both hosts keep what came with the module `kea` and their other services need: `waitForServer`, and `bao.greyrock.io` in `/etc/hosts` (`nixos/modules/kea/default.nix`). Without it `dns-sync`, Caddy and the backup give up five minutes after a power cut, because the NAS takes longer.
- [ ] The Caddy credentials of both stay until step 10.
- [ ] home-ops D: `docs/network/{dns-dhcp,netbox,router-baseline}.md`, `docs/overview.md`; `git grep -n -i kea` finds the rest.

## Results

Fill in each with date, command and what came back. The VM results are from the check `dhcp` with one server, 2027-01-01; those of 2026-12-31 with two are in the [record](built.md#results-of-2026-12-31).

| What | Where | Blocks task | Result |
|---|---|---|---|
| The gateway, reinstalled, takes its zones back | VM | 2 | Yes, same serials, names and DHCIDs; without ns-01 BIND waits. Check `dhcp`, `reinstall`. It also showed that the zone files must be flushed to the disk: a crash seconds later left them empty |
| Kea against the update policy: add, renew, expire, conflict | VM; live | VM: 2; live: step 5 | VM: all four work with `A DHCID` and `PTR DHCID`, no `ANY` needed; check `dhcp`, `kea-*`. Live: open |
| 7-day lease with a plain class on `KNOWN` | VM; pilot | pull request G | VM: 604800 s, T1 14400 s; check `dhcp`, `kea-reserved`. Pilot: open |
| Kea and BIND start with nothing else running | VM | 1 | Yes, after a power cut, from the disk; check `dhcp`, the last subtest |
| A lease through the relay for VLAN 20; a copied lease file | VM; live | VM: 1; live: 2 | VM: yes, both; all four clients keep their addresses through the relay, and one on each of VLANs 10 and 20 renews without it. Check `dhcp`, `first-start`, `relay`, `renewal`. Live: open |
| No client lost its address | live | 2 | |
| Reserved names rename no machine | pilot | pull request G | |

## Record

- [ ] When Kea moved, how long nobody gave out addresses, counts of leases before and after.
- [ ] The time G was live: step 6 starts at least a day later. Conflicts Kea refused.
- [ ] Every name in the plan's table that changed.
