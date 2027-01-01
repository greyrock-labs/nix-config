# Step 9: everyone

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "Router and cluster".

**Needs the owner's go.** The request states the order below. After it Technitium still runs on dns-01 and dns-02, complete and current, with nobody asking it.

**Now:** three DNS nodes answer at `10.1.25.22`. Everyone but the owner's workstation uses Technitium.

**After it:** all DHCP networks but Work, the redirect, the Talos nodes and every device with fixed resolvers use `10.1.25.22` and nothing else.

**Start only when** step 8 has been live for a day without a DNS alert.

## Task 1: who has fixed resolvers

- [ ] List them, before asking for the go: `git grep -n -E '10\.1\.20\.(23|25)'` in both repositories, and the queries dns-01 gets from clients whose lease already names
  other resolvers. Known on 2026-12-31:

  | Who | Where | How |
  |---|---|---|
  | DHCP networks 1, 10, 20, 50, 60, 99, guest | the gateway's Kea | nix-config pull request |
  | dns-01, dns-02 | `network.static.dns` | same pull request |
  | Talos nodes, and CoreDNS through them | home-ops `kubernetes/talos/cluster.yaml.j2`, `nameservers` | pull request, then one node at a time |
  | Redirects for hard-coded clients | the gateway: three redirects and the source rewriting | nix-config pull request |
  | ICX and other switches | `docs/network/switch-baseline.md` | on the device: `ip dns server-address` appends, so remove the old first |
  | The R750 (static) and Unleashed | `docs/network/wifi-baseline.md` | on the controller |
  | Tailnet DNS settings, if they name a home resolver | Tailscale's admin console | the owner |
  | `jetkvm-cert-updater` and anything else the grep finds | home-ops | pull request |

- [ ] The VPSs resolve through Quad9 and stay so. Work keeps 1.1.1.1 and 8.8.8.8. Home Assistant's bypass on the router stays.

## Task 2: DHCP

- [ ] nix-config: `"domain-name-servers": "10.1.25.22"` in subnets 1, 10, 20, 50, 60, 99 and 4000, and the workstation's own entry from step 7 goes. The list of dns-01 and dns-02: `10.1.25.22` alone. The gateway keeps `1.1.1.1` ([why](../gateway.md#what-it-does)). VLAN 1's clients may reach only certain
  addresses (home-ops `wifi-baseline.md`): check the router's rule lets them to it before the merge.
- [ ] Merge in the morning, and the gateway takes it at 04:00 or once the owner confirms it. The renewals bring it within four hours; a desktop at its next connect.
- [ ] A Windows, a Linux and an Apple client, and a phone on guest: each has `10.1.25.22` as its only server and browses.
- [ ] The NAS got them with its renewal, and OpenBao, RustFS and its Caddy are well.

## Task 3: the cluster

- [ ] home-ops: `nameservers` in `cluster.yaml.j2`: `10.1.25.22` alone. The rendered machine configurations differ in that only.
- [ ] Owner's go with the `talosctl apply-config` command for each node, in the mode that needs no reboot (`--dry-run` first shows whether it does). A worker first, then
  the other, then k8s-01.
- [ ] After each: `talosctl get resolvers`, a new pod resolves `bao.greyrock.io` and `cloudflare.com`, CoreDNS logs no error.
- [ ] home-ops: CoreDNS asks the cluster's BIND itself for `greyrock.io`, as zariel's: `forward greyrock.io <BIND's Service address>` with `force_tcp`. Ours on top is `next NXDOMAIN`, and after it, in the same block, the `forward` to the node's resolvers. `next` is in
  [CoreDNS's manual](https://github.com/coredns/coredns/blob/master/plugin/forward/README.md) (read 2027-01-01, not tried): what BIND does not know, such as `home-wan`, is then asked outside. A SERVFAIL is not cached (`servfail 0`).
  CoreDNS has `s3.greyrock.io` itself, `10.1.25.21` (plugin `hosts` with `fallthrough`), for good: a rebuilt cluster restores BIND's volume from there, and BIND does not start without it. Tried from a pod with all three BIND pods away.
  From a pod: `auth.greyrock.io`, `home-wan.greyrock.io` and `cloudflare.com` have addresses, the first also with every DNS node's port 53 refused to CoreDNS. `greyrock.io MX` is empty there, because BIND has the name without it: look first whether an app asks for it.
- [ ] The cluster now asks nodes that ask the cluster's BIND for `greyrock.io`. That is no circle as long as BIND and external-dns start without such a name: restart CoreDNS, both secondaries and the primary together, and all come up by themselves.

## Task 4: the redirect

- [ ] A pull request for the gateway: the three redirects (LAN, guest, cameras) go to `10.1.25.22`, UDP and TCP, and the source rewriting follows to that address. It is for VLAN 10 alone, as today: without it
  replies go straight back through office-crs309 and are dropped by the client. All others keep their own address, or dnsdist would not know a guest as one and would answer internal names.
- [ ] Owner's go. Merge; the owner confirms it on the gateway.
- [ ] `dig @8.8.8.8 bao.greyrock.io` from VLAN 10, 50 and 60 answers `10.1.25.21`, UDP and TCP; from guest it has no address, and `nas.internal.greyrock.io` neither. In VictoriaLogs VLAN 10's such query comes from `10.255.0.1` and is filtered.
- [ ] From VLAN 20 `dig @8.8.8.8 bao.greyrock.io` is still NXDOMAIN: servers are never captured.
- [ ] Record in `router-baseline.md`.

- [ ] When the last guest lease with the old servers is over (4 hours) and this redirect is live: a phone on guest opens a public site of ours over the VPS. Then the gateway loses `guest: public names`, and the owner takes `10.1.25.41` off the list in Unleashed. The phone still opens it, `https://10.1.25.41` does not
  answer, and a phone new to the guest Wi-Fi still gets on it with the voucher page (`10.1.25.42` stays on both lists). home-ops `docs/network/public-edge.md` says so.

## Task 5: fixed ones, documentation

- [ ] Each device in the list of task 1, with its commands approved. Then its document.
- [ ] home-ops, one pull request for the whole step: Talos, router record, `docs/network/{dns-dhcp,switch-baseline,wifi-baseline,router-baseline}.md`, `docs/overview.md`. The alert `HomeDnsDown` says that every client
  depends on dns-01; that is over: `DnsSharedAddressDown` has its role and severity, and `HomeDnsDown` becomes a warning until step 10.

## Task 6: a day of silence

- [ ] After 24 hours: the Technitium query logs of dns-01 and dns-02 (`logs/query`), clients of all 24 hours since the last change. Allowed: loopback, from `10.1.20.10` only the names that the blackbox jobs `dns_home` and `dns_home_public` ask for (CoreDNS has that address too, so anything else means that the cluster still asks Technitium), Gatus
  (`10.254.53.2`, `.6`), and the two Technitium servers' own reboot checks of each other.
- [ ] Anything else has a fixed resolver that task 1 missed. Find it by its address in NetBox, move it, and count 24 hours again.

## Record

- [ ] The devices that had fixed resolvers and were not in the table. When the day of silence ended: step 10 may be asked for from then.
