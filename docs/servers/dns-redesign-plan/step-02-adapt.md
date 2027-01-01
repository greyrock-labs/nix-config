# Step 2: adapt what is built

Part of the [plan](../dns-redesign-plan.md). What exists already is in its ["Where we are"](../dns-redesign-plan.md#where-we-are) and in the [record](built.md).

**Now:** the modules for a DNS node, for DHCP with names and for BIND are merged and tested in VMs, and no host uses them. The cluster's BIND runs, and nobody asks it. All of it was made for an earlier plan: two DHCP servers, a node called dns-03, a copy of the cluster's names on each node, secrets in OpenBao.

**After it:** the same modules fit the end: one Kea and one BIND on the gateway, the nodes ns-01 to ns-03 without a copy, and zariel's health check. Still no client uses them. **Live already, so with care:** the VPSs and the NAS, which task 3 changes too.

**Start when** step 1 is done. The gateway's age key, which task 1 encrypts for, needs no machine: it is made when the first file needs it. Task 2 comes before task 3.

What the VM tests showed on 2026-12-31 is in the [record](built.md#results-of-2026-12-31); a test that changes here is run again.

## Task 1: One Kea and one BIND, on the gateway

nix-config C changes the built modules `dhcpNode`, `kea` and `bind`, which are for two servers, dhcp-01 and dhcp-02, that do not come. The old pair on dns-01 and dns-02 keeps working as it is until step 4, task 5.

- [ ] `mySystem.kea`: a server without a partner. No HA hook, no check of a partner; `ping_check` as zariel's (`infra/systems/gateway/dhcp.nix` in zariel/nix-ops). It listens on the gateway's VLANs, and answers
  the relay of `office-crs309` for 10 and 20 at `10.255.0.1`.
- [ ] The agent's key for the reservations, kept in OpenBao at `kv/workstation/age-reservations` until step 12, task 3, or in the vault Agent from the start if that task is already done ([secrets plan](../secrets-plan.md#the-age-keys)), and the rule for `secrets/gateway/reservations` in `.sops.yaml`: the gateway, the owner, the agent.
- [ ] `scripts/reservations.py`, with its test, called from `nixos/tests/lint.nix`: makes the file from NetBox, adds, changes and removes a device, can give one device a DNS server of its own (step 7 needs it), and checks what [the design](../dns-redesign.md#reservations) says. The plain text is never on a disk, and the script prints only what was asked for. The check in CI that the file is sops' `binary` form, and that the agent's key is on no other file; each is shown failing once, with made-up devices.
- [ ] On the gateway a service joins the opened file and the base configuration, has `kea-dhcp4 -t` check it and then the running Kea take it (`config-set`), and only when Kea has taken it replaces the configuration on the disk. `-t` opens no socket and loads no hook, so a file can pass it and still be refused. A refused one leaves Kea and the disk as they are, and there is a metric and an alert for it. Much of this is in `kea-sync.py` already. VM: a changed reservation, a broken file, one that passes `-t` and is refused by Kea, a start with nothing else running; the VM's own file has made-up devices.
- [ ] No `kea-sync`, no port 8090, no NetBox token or webhook on the gateway; dns-01 and dns-02 keep theirs until step 4, task 5.
- [ ] As zariel's `dhcp.nix`: `match-client-id` off, and sockets that Kea could not open are tried again without end.
- [ ] `mySystem.bind`: the primary is `gateway`, with no secondary at first. The SOA names `gateway`; the checks that look for `dhcp-01.` (`shared-address.sh` and the DNS node's `primaries`, `nixos/modules/dns-node/`) follow the
  primary's name. So does the server that `kea-dhcp-ddns` sends to (`nixos/modules/kea/default.nix` has `addresses.dhcp-01.address`). A primary that lost its zones still fetches them from a DNS node, once there is one. Until then they come back with the renewals, within 4 hours, and `newZones` is needed for a reinstall.
- [ ] The ports the gateway opens for these services, as a list that [step 3, task 2](step-03-router.md#task-2-build-and-test-the-router) turns into rules: 67 from its VLANs, from `office-crs309`, and from `10.1.10.0/24` and `10.1.20.0/24` over the transit, because a client renews with its own address and not through the relay; 5301 from the three DNS nodes, and out to them on 5301, UDP and TCP, for BIND's notifies and for fetching the zones back after a reinstall; 9119 and 9547 from Prometheus, TFTP (69) and Matchbox (80) from VLANs 10 and 20.
- [ ] Matchbox on the gateway, trait `matchbox`, in place of netboot.xyz, as zariel's (`infra/systems/gateway/apps.nix`; owner, 2027-01-01). `matchbox-server` is in nixpkgs. A machine without an operating system gets `ipxe.efi` over TFTP, and iPXE then loads `http://10.255.0.1/boot.ipxe`; zariel's classes are in their
  `dhcp.nix`, but they go by the interface, and ours come through the switch's relay: here they go by subnet. From VLANs 10 and 20 only, as today. UEFI HTTP boot (the class `HTTPClient`) gets the same `ipxe.efi` from Matchbox instead of netboot.xyz's.
  - Its profiles and groups are files in this repository, unlike zariel's, which lie on the gateway's disk. The default profile is the NixOS installer with the owner's and the agent's SSH keys, built from `flake.lock`, so nixos-anywhere can start on an empty machine.
  - **No profile ever installs or wipes by itself**: a machine that boots from the network by mistake only shows an installer.
  - Talos is not installed this way: with Secure Boot on, the firmware refuses an unsigned iPXE (home-ops `docs/cluster-rebuild.md`). The same goes for every host here once its Secure Boot is on.
  - dns-01's `netboot` stays unchanged until step 4, task 5. The VM test `dhcp` boots a machine without a disk through it.
- [ ] The static list: dhcp-01 and dhcp-02 go, `office-gw` becomes `gateway`.
- [ ] The VM tests `dhcp` and `dns` with one server, in place of the pair. Subtests `failover`, `transfer` to a second DHCP node go; new: a lease through a relay for VLAN 20 and its renewal without the relay, a copied lease file whose clients keep their addresses, a reserved machine that comes with another client id (network boot, a second system) and keeps its address and its name, `reinstall` with a DNS node as the one that has the zones and
  an old Kea that starts again and is refused nothing, so that step 4, task 1's guard against it is proven; and both old hosts with `kea.active = false`, whose Keas stay off over a reboot.
- [ ] `dhcp-move` goes in the same pull request: it is `tests/dhcp.nix` with `part = "move"`, needs the pair, and `flake-check.sh` evaluates it. Out go `nixos/tests/dhcp-move.py`, that part of `dhcp.nix`, its mention in `dhcp.py`, its lines in `flake.nix` and `scripts/flake-vm-tests.sh`, and the paragraph in `docs/ci.md`.
- [ ] home-ops B: `dhcp-01` and `dhcp-02` leave `nixos_hosts.yaml`, `roles/approle/` and the policies; the gateway gets none, it uses [sops](../secrets-plan.md). Whether the owner applied these two roles in OpenBao was not
  recorded: look, and delete them if they are there.
- [ ] Secrets in sops, as in [the plan](../dns-redesign-plan.md#making-a-tsig-key): the gateway's Kea key, recorded. The built modules read them from OpenBao, which [step 1](step-01-sops.md) changes.

## Task 2: The nodes become ns-01 to ns-03, without a copy of the cluster's names

What is built has dns-01, dns-02 and dns-03 as the nodes, and each keeps a copy of `greyrock.io`. The nodes are ns-01, ns-02 and ns-03, and they ask the cluster. Nobody uses any of it yet.

- [ ] NetBox: `10.1.20.34` is ns-01 (was dns-03), `10.1.20.35` ns-02 (was util-01, which is no longer needed), `10.1.20.36` ns-03, which NetBox had free on 2027-01-01. Look again for a PTR, an answer to `ping` and a lease before taking it.
- [ ] No node copies `greyrock.io` any more (the owner, 2027-01-01). home-ops: the secondaries lose the key `cluster-dns-03`, its transfer permission and its notify; `zone-init.sh` takes the zone back from the secondaries only. `kv/hosts/dns-03/bind-cluster-tsig` then has no reader and is soft-deleted. The network policies and
  `docs/network/dns-dhcp.md` name the three nodes, which ask over port 53.
- [ ] home-ops, once the secondaries' ExternalSecret has synced without that key: the access for `dns-03` goes, and none comes for the new names, which use [sops](../secrets-plan.md): role, policy, `DNS_NODES` in `host_policies.py`, the paths in `external-secrets.hcl`, both tests and `README.md`. `dhcp-01` and `dhcp-02` read `DNS_NODES` too, so if [task 1](#task-1-one-kea-and-one-bind-on-the-gateway)'s home-ops B is not merged yet, its removal of those two is part of this pull request. The owner applies it.
- [ ] nix-config: `greyrock-zone.nix` goes; in `dnsdist.nix` the names below `greyrock.io` go to a pool `cluster` with `10.1.25.45` alone, as zariel's pool `k8s`; `addresses.clusterDns` and the VM test lose `.46`; the nodes' firewall closes 5301 to the cluster's nodes, which was for the copy's notifies and transfers. What the cluster does not know still goes to recursion: `home-wan` (written by the gateway from step 3, task 3 on) and the mail records are only public. `shared-address.sh` loses its check `greyrock`,
  and the reboot check asks no name of the cluster. **The cluster's BIND follows an alias only within its own zone**: every alias there must point at a `greyrock.io` name, which the two gateways' do. In the VM test `dns` the subtests `alias`, `tunnels-down` and `internet-down` use aliases to internal and public names: they get an alias to another name in `greyrock.io`, and for the public way an alias in `internal.greyrock.io`, which the node's own BIND follows. The VM test has the cluster's BIND away: internal and public names answer as before.
- [ ] nix-config: the three names in `nixos/modules/dns-node/default.nix`, `addresses.nix` (`dns-03` and `util-01` go, the three come), `dns-static.nix`, the VM test. A node's own resolvers are then itself and the other two nodes, never Technitium. No host changes but for the static list.
- [ ] In the same pull request dnsdist gets the design's rules A and B: iCloud Private Relay off and no data for `resolver.arpa`, for every client. The VM test `dns` asks for `mask.icloud.com`, `mask-h2.icloud.com` and `_dns.resolver.arpa` (SVCB) as a filtered client, a server and a guest, also while the
  VPSs are away. `mask-api.icloud.com` stays allowed.
- [ ] And its rules C to E: guests get no internal name but `voucher.greyrock.io`, which has its address at home; `x.voucher.greyrock.io` has none. The VM test asks as a guest for an internal name, a private reverse name and a name only the cluster has (none has an address, and no question for the first two leaves the node), a name that is both at home and public (the public address), and one on the adult list (blocked).

## Task 3: The DNS nodes as zariel's

What is built differs from zariel's in the points below. One pull request in nix-config, before step 5, task 2; the files are zariel's `roles/dnsVip/`. Nobody uses a DNS node yet; **the VPSs and the NAS are live**.

- [ ] Each node has the zone `bind-check.internal.greyrock.io` in a file of its own, one name with the address `192.0.2.56`, and is its primary. It lies inside `internal.greyrock.io`, which stays a copy of the gateway's.
- [ ] `shared-address.sh` asks through dnsdist: `bind-check.internal.greyrock.io` is `192.0.2.56`; a name that Blocky's list blocks is NXDOMAIN; Knot asked directly has an address for that same name, from its own `local-data` in `knot.nix` and not from its cache, or a node that starts without internet would never announce; `knot-check` has its answer. dnsdist's own check of Blocky stays `blocky-check`, since NXDOMAIN would count as down. The name for Blocky goes to it although the question comes from the node itself. It is a real name from the Pro++ list, not one under `greyrock.io`, which the allowlist lets through, and it joins `queryLog.ignore.domains` in `blocky.nix`: asked every two seconds, it would be most of the log. The SOA check goes, and so does its look for `dhcp-01.`. dnsdist's own check of `bind` (`checkName` in `dnsdist.nix`) asks `bind-check` too: today it asks for the SOA of `internal.greyrock.io`, so an expired zone would mark BIND down and take `bind-check` with it.
- [ ] The check and its metrics run on every DNS node, and `announce` decides only about the address and FRR (`announce.nix` has all of it behind `announce` today). So step 5 sees them on ns-01. A metric says whether the node is meant to announce.
- [ ] The DNS nodes' only BGP neighbour is `office-crs309`. `addresses.bgpNeighbors` has the router too, which the NAS keeps.
  VM: with the gateway away for longer than the zones' expiry the node still announces; started without internet and with an empty Knot cache it announces too; with an empty blocklist it stops.
- [ ] A metric for the BGP session, and no route is taken from a peer (a filter that refuses all, in `bgp.nix` for every host that only announces). That changes FRR on the NAS: after its deployment both its sessions are established and `10.1.25.21` is still announced.
- [ ] Blocky: 6 seconds for recursion, caching off, its lists still on disk. dnsdist: 7 seconds for Blocky, checks that need three failures. Blocky needs zariel's patch for it (`plain-dns-timeout.patch`), with a check of the version that fails the build when Blocky changes. The VM tests `internet-down` and `servfail-fallback` keep their times; Knot's second port stays unless they pass without it.
- [ ] Vector sends the whole journal, not only Blocky's queries, and the log store's name is in `/etc/hosts`.
- [ ] Once a minute each node asks itself for a name that must be blocked and for a public one that must not. It asks Blocky (`127.0.0.1:5303`) with the subnet of a filtered client: through dnsdist that does not work, which replaces a client's own subnet (`setECSOverride`). Metrics for both, and for the time each copied zone still has; the alerts are in step 5, task 3. They never withdraw the address: an outage of the internet fails the second one everywhere.
- [ ] On both VPSs the user Knot runs as may open nothing to a private address, except to answer. resolver-02 first, then resolver-01. A name outside that points to `10.1.20.1` as its server gives SERVFAIL, and public names answer as before.

## Record

- Pull requests
- Which VM tests ran, with the result
- What was found in OpenBao for dhcp-01 and dhcp-02
