# Step 7: everyone

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "Router and cluster", "Order" 7.

**Needs the owner's go.** The request states the order below and how to go back. After it dns-01's Technitium still runs, complete and current, with nobody asking it.

**Result:** all DHCP networks but Work, the redirect, the Talos nodes and every device with fixed resolvers use `10.1.25.22` first and dns-03's address second.

**Start only when** step 6 has been live for a day without a DNS alert.

## Task 1: who has fixed resolvers

- [ ] List them, before asking for the go: `git grep -n -E '10\.1\.20\.(23|25)'` in both repositories, and the queries dns-01 gets from clients whose lease already names
  other resolvers. Known on 2026-12-31:

  | Who | Where | How |
  |---|---|---|
  | DHCP networks 1, 10, 20, 50 (done), 60, 99, guest | `kea-base.json` | nix-config pull request |
  | dns-01, dhcp-01, dhcp-02, util-01 | `network.static.dns` | same pull request |
  | Talos nodes, and CoreDNS through them | home-ops `kubernetes/talos/cluster.yaml.j2`, `nameservers` | pull request, then one node at a time |
  | Redirects for hard-coded clients | office-gw, three pairs of `dstnat` rules and the `srcnat` rule | commands |
  | ICX and other switches | `docs/network/switch-baseline.md` | on the device: `ip dns server-address` appends, so remove the old first |
  | The R750 (static) and Unleashed | `docs/network/wifi-baseline.md` | on the controller |
  | Tailnet DNS settings, if they name a home resolver | Tailscale's admin console | the owner |
  | `jetkvm-cert-updater` and anything else the grep finds | home-ops | pull request |

- [ ] The VPSs resolve through Quad9 and stay so. Work keeps 1.1.1.1 and 8.8.8.8. Home Assistant's bypass on the router stays.

## Task 2: DHCP

- [ ] nix-config: `"domain-name-servers": "10.1.25.22, <dns-03>"` in subnets 1, 10, 20, 60, 99 and 4000. The list of dns-01, dhcp-01, dhcp-02 and util-01: `10.1.25.22`, then dns-03. VLAN 1's clients may reach only certain
  addresses (home-ops `wifi-baseline.md`): check the router's rule lets them to both new ones before the merge.
- [ ] Merge in the morning, while both Keas are in `hot-standby`. The renewals bring it within four hours; a desktop at its next connect.
- [ ] A Windows, a Linux and an Apple client, and a phone on guest: each has the two new servers and browses.
- [ ] The NAS got them with its renewal, and OpenBao, RustFS and its Caddy are well.

## Task 3: the cluster

- [ ] home-ops: `nameservers` in `cluster.yaml.j2`: `10.1.25.22` and dns-03. The rendered machine configurations differ in that only.
- [ ] Owner's go with the `talosctl apply-config` command for each node, in the mode that needs no reboot (`--dry-run` first shows whether it does). A worker first, then
  the other, then k8s-01.
- [ ] After each: `talosctl get resolvers`, a new pod resolves `bao.greyrock.io` and `cloudflare.com`, CoreDNS logs no error.
- [ ] The cluster now asks nodes that get `greyrock.io` from the cluster. That is no circle: they answer from their copies. Check it once: CoreDNS restarted while the BIND secondaries are at 0 resolves `bao.greyrock.io`.

## Task 4: the redirect

- [ ] Commands from the live rules: `dns: force lan`, `guest` and `cameras to dns-01` get `to-addresses=10.1.25.22` and a new comment, UDP and TCP; the `srcnat` rule follows to `10.1.25.22`. Without the
  latter, replies go straight back through office-crs309 and are dropped by the client.
- [ ] Owner's go. Apply all in one go.
- [ ] `dig @8.8.8.8 bao.greyrock.io` from VLAN 10, 50, 60 and guest answers `10.1.25.21`, UDP and TCP. In VictoriaLogs VLAN 10's such query comes from `10.255.0.1` and is filtered.
- [ ] From VLAN 20 `dig @8.8.8.8 bao.greyrock.io` is still NXDOMAIN: servers are never captured.
- [ ] Record in `router-baseline.md` and the generator.

## Task 5: fixed ones, documentation

- [ ] Each device in the list of task 1, with its commands approved. Then its document and NetBox.
- [ ] home-ops, one pull request for the whole step: Talos, router record, `docs/network/{dns-dhcp,switch-baseline,wifi-baseline,router-baseline}.md`, `docs/overview.md`. The alert `HomeDnsDown` says that every client
  depends on dns-01; that is over: `DnsSharedAddressDown` has its role and severity, and `HomeDnsDown` becomes a warning until step 8.

## Task 6: a day of silence

- [ ] After 24 hours: the Technitium query log of dns-01 (`logs/query`), clients of all 24 hours since the last change. Allowed: loopback, the blackbox probes (`10.1.20.10`), Gatus
  (`10.254.53.2`, `.6`), and dns-02's and dns-03's reboot checks.
- [ ] Anything else has a fixed resolver that task 1 missed. Find it by its address in NetBox, move it, and count 24 hours again.

**Rollback**, for each part alone: revert the DHCP pull request; the redirect's old commands; `nameservers` back and applied. dns-01 has every name throughout, as
`dns-sync` and the Technitium external-dns still run.
In a hurry the redirect alone does not help clients that ask `10.1.25.22`; use the prepared redirect of [step 5](step-5-shared-address.md#rollback) for all networks.

## Record

- [ ] The devices that had fixed resolvers and were not in the table. When the day of silence ended: step 8 may be asked for from then.
