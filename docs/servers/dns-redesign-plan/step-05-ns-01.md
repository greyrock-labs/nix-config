# Step 5: ns-01, the NAS on DHCP, monitoring

Part of the [plan](../dns-redesign-plan.md). What exists already is in its ["Where we are"](../dns-redesign-plan.md#where-we-are) and in the [record](built.md).

**Now:** the cluster's BIND and both its external-dns run, and the module for a DNS node is ready (step 2). No DNS node exists. The NAS has a hard-coded address.

**After it:** ns-01 runs everything and serves nobody. The NAS takes its address from Kea. Logs, alerts and dashboards are there.

**From the owner:** the install of ns-01, and a go before the NAS's pull request is merged.

**Start when** step 4, tasks 1 and 2, and step 3, task 4 are live, and no row of step 4's [results](step-04-dhcp.md#results) that blocks step 5 is open. Read its [record](step-04-dhcp.md#record). Tasks 1 and 2 can run side by side; 3 and 4 follow ns-01.

**If a proof fails**, the plan's ["To prove on the way"](../dns-redesign-plan.md#to-prove-on-the-way) says what replaces it. For anything else stop and report.

## Task 1: The NAS on DHCP

One pull request, nix-config. **It has to be live before step 6.** The switch cuts the NAS's network for seconds; **the owner's go comes before the merge**,
because comin confirms by itself after an hour (`deployDelay`). `sudo comin confirmation accept` only makes it sooner. Nothing else is merged meanwhile.

**Files:** `nixos/modules/server.nix`, `nixos/hosts/nas/default.nix`, `nixos/tests/nas.nix`, `nas.py`, `docs/servers/nas.md`.

- [ ] Before: step 4's tasks 1 and 2 are done, and Kea answers on the gateway. The reservations have `10.1.20.12` with the MAC
  `9c:6b:00:d2:9d:7d`, and the gateway's Kea has it (`scripts/kea-command.py config-get`, only that entry). The interface is
  `enp36s0f0`.
- [ ] `mySystem.network.dhcp = { mtu = null or int; extraAddresses = [ ]; }` for `dhcpInterface`. With `dhcpInterface`, `10-lan` gets `linkConfig.MTUBytes` and
  `address = extraAddresses`. Kea sends no MTU option, so the setting stands; check it.
- [ ] The NAS: `dhcpInterface = "enp36s0f0"; dhcp = { mtu = 9000; extraAddresses = [ "10.1.25.21/32" ]; };` and `network.static` goes. DNS, gateway and NTP come from the lease.
- [ ] VM test: `peer` serves DHCP with that reservation (dnsmasq is enough). Existing subtests pass, and two new ones:
  - `dhcp`: `10.1.20.12/24` and `10.1.25.21/32` are both there, outgoing connections leave from `10.1.20.12` (the unlocker sees that address), the default route is there.
  - `dhcp-late`: the NAS boots with DHCP off. After two minutes DHCP comes on. OpenBao, RustFS, NFS and FRR then all run, without a restart by hand.
- [ ] Not verified: networkd may call the link online as soon as the static /32 is there, before the lease. If `dhcp` or `dhcp-late` shows services failing for it,
  put the /32 on a dummy link of its own and leave the wired interface to DHCP alone.
- [ ] Docs: `docs/servers/nas.md` (network, and that the NAS needs a running Kea after a power cut).
- [ ] The owner's go. Merge. The NAS switches an hour later, or when the owner confirms it there.
- [ ] After it: `ip a` shows both addresses and MTU 9000, `ping -M do -s 8972` to a jumbo host works, Kea has the lease, `bao.greyrock.io` and
  `s3.greyrock.io/health/ready` answer, NFS mounts in the cluster work, both BGP sessions are established, `ntpq`-equivalent `timedatectl timesync-status` shows a
  server of ours.
- [ ] A renewal has passed (four hours) and nothing changed.

## Task 2: ns-01

nix-config C (the host), then the install, then D (Gatus); home-ops D (router, monitoring targets, docs).

### Before the install

- [ ] The machine is an M720q, one of three that are the same. The owner boots it with any Linux. Read there and write here: model, `ip -br link` (interface, MAC), `lsblk -o NAME,SIZE,MODEL,SERIAL`
  and the disk's `/dev/disk/by-id/` name, `systemd-analyze has-tpm2` and `cat /sys/class/tpm/tpm0/tpm_version_major` (2), UEFI.
- [ ] Its age key, in the owner's 1Password, and its transfer key in sops for itself and the gateway ([the plan](../dns-redesign-plan.md#making-a-tsig-key)).
- [ ] nix-config C: `nixos/hosts/ns-01/{default,hardware,disko}.nix`, modelled on dns-02's; `flake.nix`.
  - `network.static` with ns-01's address, gateway `10.1.20.1`. No `dns`: the trait sets it, 127.0.0.1 and then the other two nodes, which are not there yet.
  - Traits `server`, `sshServer`, `comin`, `nodeExporter`, `smartctlExporter`, `dnsNode`, and sops; nothing else.
  - `dnsNode.address`; no `announce` before step 7.
  - On the gateway: BIND's secondaries get `"ns-01"`. BIND restarts there, Kea does not: check it in CI's diff.
  - `comin.deployDelay = 2700`, before the NAS (3600). `autoReboot.schedule = "*-*-02/2 05:30:00"`: an hour after dns-02, and not on the days ns-02 will reboot.
  - The disk is encrypted from the start: LUKS2 with `tpm2-device=auto` as in dns-02's `disko.nix`. Secure Boot is off for the install and turned on after it, with pull request D
    ([secure-boot.md](../../migration/secure-boot.md)); the TPM is enrolled only after that.
  - In the same pull request: ns-01 in `mySystem.resolver.dnsClients` (which also opens the tunnels' `AllowedIPs` and the firewall on the VPSs). Not yet in their Gatus:
    it would alert until ns-01 is installed, so its endpoint comes in D.
  - Docs: `AGENTS.md` (the count of servers and the list), `docs/servers/README.md` (Hosts, deployment order, install), `docs/README.md`.
- [ ] On the gateway, in the same pull request: the address list `dns` gets ns-01, which also lets it through `dns to dns servers`; BIND's port 5301 is open from it and out to it; and a rule lets ns-01 ask `10.254.53.2` and `.6` on port 53, UDP and TCP, because there nothing passes without one. Recorded in home-ops `docs/network/router-baseline.md` (home-ops D).
- [ ] CI built ns-01 and the pull request is merged. The VPSs have deployed it (`comin_deployment_info`), and the owner confirmed it on the gateway.

### The install

The owner runs it. The agent writes the block from [Install (step 23)](../README.md#install-step-23), steps 1 and 7, without what dns-01 carried over, and fills in
every value. It has:

- [ ] Its age key in the `--extra-files` tree on tmpfs.
- [ ] A disk passphrase of ns-01's own, `ns-01 - Disk Recovery Key` in the owner's 1Password, given to nixos-anywhere with `--disk-encryption-keys`; recorded in the table of
  [disk-encryption.md](../../migration/disk-encryption.md#what-it-gives).
- [ ] nixos-anywhere for `.#ns-01`. It wipes the disk named above: the agent states its model and serial again when asking.
- [ ] First boot with the passphrase; then the Secure Boot keys. `boot.secureBoot.enable` needs them, so it comes in pull request D; then the rest of Secure Boot
  and the TPM by the two documents.

### After it

- [ ] `comin_deployment_info` for ns-01 is `done`, no failed unit.
- [ ] From the workstation, against ns-01's address: every static name with its PTR, and every name among the reservations that has a lease; `bao.greyrock.io` is
  `10.1.25.21`; `greyrock.io MX` equals public DNS; `cloudflare.com` has `ad` with `+dnssec`; `dnssec-failed.org` is SERVFAIL. Note: a SERVFAIL from Knot also goes
  to Quad9, which validates too.
- [ ] From a VLAN 10 client: a domain of the Pro++ list is NXDOMAIN; from a server it resolves.
- [ ] ns-01's Knot reaches both VPSs, and dnsdist has not used the public fallback (their counters): Quad9 validates too, so the answers above would look the same through it.
- [ ] From ns-01, `dig @10.1.25.45 greyrock.io SOA`, UDP and TCP, a hundred times: all answered, all three pods get questions, and BIND sees ns-01's own address. The loop of step 3, task 4 again from here, with one secondary deleted and then the primary. And at the next restart of a cluster node for another reason: only from here does the question go through the switch, which has to drop that node's route.
- [ ] The three internal zones' serials on ns-01 equal the gateway's (`dig @<address> -p 5301` from ns-01).
- [ ] When the serials are equal: `newZones` on the gateway goes, in D too. BIND restarts with the zones it has, and the serials do not go back. If it stayed, a reinstalled gateway would start empty instead of fetching them.
- [ ] nix-config D: `boot.secureBoot.enable` on ns-01; Gatus on both VPSs gets ns-01. Once it is live and the TPM enrolled, `bootctl status` says Secure Boot is on and a reboot needs no passphrase.
- [ ] home-ops D: scrape targets (`node-exporter`, `smartctl-exporter`, `comin`), the router's record, `docs/network/dns-dhcp.md` (ns-01), `docs/overview.md`.

## Task 3: Query logs and monitoring

One pull request, home-ops; the way in is a smaller one before the gateway's swap ([step 3, task 2](step-03-router.md#task-2-build-and-test-the-router)).

- [ ] The way in: an HTTPRoute `victoria-logs-insert` on `envoy-internal`, host `logs-insert.greyrock.io`, **only** the exact path `/insert/jsonline`, to
  `victoria-logs-server` port 9428. A SecurityPolicy on that route with `authorization.defaultAction: Deny` and `clientCIDRs` = the addresses of all three nodes, ns-02 and ns-03 already among them, and the gateway's, `/32` each (pattern:
  `crowdsec/app/securitypolicy.yaml`). The network policy `victoria-logs-ingress` already admits envoy-internal.
- [ ] Checks: from ns-01 `POST /insert/jsonline` is 200 and `/select/logsql/query` 404; from k8s-01's, 403. A query from VLAN 10 to
  ns-01 is in Grafana within a minute with client, name, answer, reason and `node`, and so is a line of another unit's journal. No other path of `victoria-logs.greyrock.io` opened.
- [ ] Logs flow only while the cluster is up; Vector's buffer covers the rest. Scale `victoria-logs` down for
  five minutes: the queries arrive afterwards.
- [ ] One ScrapeConfig `dns-node` for ns-01, port 9153. `up` is 1 and each of the four parts has metrics.
- [ ] Blackbox: ns-01 in new jobs `dns_node_internal` (`dns-probe.internal.greyrock.io`), `dns_node_greyrock` (a module that asks for `auth.greyrock.io` and expects
  the address of its ingress; a name of the cluster, because `bao` leaves `greyrock.io` at the end) and `dns_node_public`. Exclude them from the general probe alert, as the present ones are. The present jobs stay as they are until steps 9 and 10.
- [ ] A PrometheusRule `dns.yaml` with these. Read each metric's exact name from the live endpoint first and write the rule from that; a rule on a name
  that does not exist never fires. "Absent" means on one node: compared by `instance` with the nodes there are (`up{…} unless on (instance) …`), since `absent()` is silent while any
  node has the metric. The `dns_*` metrics are the node exporter's (port 9100) and so have another `job` than those of port 9153: join them with `on (instance)`, without the port.

  | Alert | When | For | Severity |
  |---|---|---|---|
  | `DnsPartDown` | `up{job="dns-node"}` is 0, `dns_shared_address_check` is absent, a part's `dns_shared_address_check` is 0, or a part's metrics are absent | 5m | warning |
  | `DnsNodeDown` | a node fails `dns_node_internal` | 5m | warning |
  | `DnsSharedAddressNotAnnounced` | On a node with `dns_shared_address_wanted == 1`: `dns_shared_address_announced == 0`, or any of its `dns_bgp_established` is 0 (those have the label `neighbor` too: `min by (instance) (dns_bgp_established) == 0 and on (instance) dns_shared_address_wanted == 1`), or it has none (`dns_shared_address_wanted == 1 unless on (instance) dns_bgp_established`), because a probe that is cut off leaves nothing | 5m | warning |
  | `DnsZoneSerialDiffers` | a zone's serials differ between its servers | 15m | warning |
  | `DnsBlockingBroken` | `dns_filter_probe_success{probe="blocked"} == 0`, or absent | 5m | warning |
  | `DnsFilteredBroken` | `dns_filter_probe_success{probe="public"} == 0`, or absent. Without internet it stays 1 while Knot still has its old answer, for up to a day | 5m | warning |
  | `DnsZoneExpires` | `dns_zone_expiry_timestamp_seconds - time()` is under 14 days; 0 is a zone that is not there | 1h | warning |
  | `DnsPublicFallback` | dnsdist answers from a server of order 2 | 10m | warning |
  | `BlocklistStale` | `blocky_last_list_group_refresh_timestamp_seconds` older than 48 h | 1h | warning |
  | `DnsQueryLogMissing` | dnsdist hands Blocky clearly more queries than the node's own check, one every two seconds, which is not logged; and `vector_component_sent_events_total{component_id="kinds",output="queries"}` does not rise or is absent (the rest of the journal goes the same way and would hide it) | 30m | warning |

  Serials: the cluster's bind-exporters give `bind_zone_serial`. If that of a node or the gateway does not, a small check on ns-01 that asks each server, the gateway
  included, and writes a textfile metric. Not known: whether Blocky's refresh time also advances when a download fails and the copy on disk is used. Test it in the
  VM; if so, alert on `blocky_failed_downloads_total` as well.
- [ ] Each alert seen firing once: stop the part on ns-01 (the owner, or with their yes), or test the expression with `promtool test rules`. Say beforehand which
  will reach Pushover.
- [ ] The four dashboards [below](#dashboards). Each panel is seen with real data from ns-01; one that stays empty goes or gets a reason.
- [ ] Docs: `docs/monitoring/{README,alerting}.md`.

### Dashboards

The owner asked for these on 2026-12-31. They take the place of Technitium's console. Each is a `GrafanaDashboard` in home-ops, in one folder "DNS and DHCP" with the DHCP one of step 4, with its JSON in the repository. A variable
`node` covers ns-02 and ns-03 as they join, so step 8 changes nothing. Read each metric's exact name from the live endpoint first.

| Dashboard | Shows | From |
|---|---|---|
| **DNS overview** | Queries per node and pool, blocked share (from the log, which leaves the node's own check out), use of the public fallback, answer codes, which nodes announce the shared address, each part's check, state of both VPSs' Knot, age of the blocklists | Prometheus, the log |
| **DNS performance** | The time and load of each layer, see the next table | Prometheus |
| **DNS queries** | Top names, top blocked names, busiest devices, and the log to search by device, name and reason, 14 days. Only what passes Blocky is in it | VictoriaLogs |
| **BIND** | Serial of each zone on every server, side by side; transfers and failed ones; updates taken and refused, from Kea and from external-dns; the cluster's three too | Prometheus |

**DNS performance** has one row per layer, in the order a query passes them, each with median, 95th and 99th percentile where there is a histogram, queries per second, errors and timeouts, and the hit rate where it
has a cache:

| Row | Time | Notes |
|---|---|---|
| What clients see | dnsdist's own histogram, `dnsdist_latency` | The whole way. By node |
| dnsdist to each server behind it | `dnsdist_server_latency`, per server: Blocky, Knot, BIND, the cluster's BIND, public fallback | A running average, not a percentile. The one source for both BINDs: their exporter's `query_duration_seconds` is for recursion, not for answers from its zones |
| Blocky | `blocky_request_duration_seconds`, by response type | A blocked answer is Blocky's own time; a resolved one includes Knot |
| Knot at home | Knot's latency histogram, and its cache | A cached answer is its own time; the rest includes the tunnel and the VPS |
| Knot on the VPSs | the same metrics, job `knot-upstream` | Includes the servers on the internet |
| Tunnel | blackbox `wg_upstream` | The round trip alone |

- Each time **includes the layers that query went through below it**, and not every query goes through all: a cached or blocked answer stops at its layer, and BIND, the cluster's BIND and the public fallback are asked by dnsdist directly. The tunnel's round trip is a probe of its own. The dashboard
  says so in its header, and no panel subtracts percentiles, which gives wrong numbers. The first row, from the bottom, that rises is where to look first.
- Below the rows: CPU and memory of each part's unit if node-exporter has them, otherwise of the node.
- Check that the histograms come through Vector unchanged: the same buckets as on loopback.
- [ ] Proof: delay the tunnel in the VM, or compare a fresh name with a cached one on ns-01: the right rows rise and the others do not.

## Task 4: The remaining proofs

- [ ] RouterOS. Read the version of office-crs309. BGP multipath needs 7.22 (its changelog); the option is `multipath=<number>` on
  `/routing/bgp/instance` (RouterOS manual, "BGP instance", read 2026-12-31). If an upgrade is needed, that is a question for the owner before step 7. Read in the
  manual whether office-crs309 offloads ECMP routes in hardware and how it spreads UDP, and write it below. **For the DNS nodes ECMP cannot be proven here**: with only ns-01
  there is one path, and until multipath is on the switch uses one of the three for `10.1.25.45` too. Step 8 proves both.
- [ ] Without the cluster's BIND: scale both secondaries and the primary to 0 for ten minutes. ns-01 answers internal and public names as before, and keeps the shared address' checks green. Names below `greyrock.io` are SERVFAIL. Scale up: they are back within a minute.
- [ ] An old snapshot: after a snapshot let external-dns add a test name, scale the primary to 0, delete its volume claim, and scale it up. Its init container takes the zone from a secondary, test name included. Record.

## Results

Fill in each: result, date, and where it was seen. "Blocks" is the step that must not start without it.

| What | Where | Blocks | Result |
|---|---|---|---|
| NXDOMAIN from BIND goes to recursion, SERVFAIL to the fallback, within 2 s | VM; ns-01 | 6 | VM, 2026-12-31: yes, over UDP and TCP, each within 0.1 s (`restart-in-time`, `servfail-fallback`). ns-01: open |
| Seconds until a stale answer comes, and whether the second try gets it | VM | 7 | 2026-12-31: at most 0.1 s at the first try, for filtered and other clients, with Knot's second port ([record](built.md#2c-knot)); without it 2 to 4 s, and nothing for filtered clients (`internet-down`) |
| An alias in `greyrock.io` to another name there gets a full answer | VM; ns-01 | 6 | VM, 2026-12-31: yes, when the node still had a copy of the zone, also to an internal and to a public name (`alias`). Without it, 2027-01-01: yes, within `greyrock.io`; to an internal and to a public name from `internal.greyrock.io` (`alias`). ns-01: open |
| Multipath: versions, option, hardware offload | manual, routers | 7 | |
| Everything starts with OpenBao, NetBox, cluster and internet away; the NAS gets its address | VM (`dns`, `nas`) | 7 | 2027-01-01: the gateway's BIND and both DNS nodes start together with all of that away, and internal names answer (`dns`, `no-help`); after a power cut the gateway gives a lease (`dhcp`, `no-help`). `nas`: open, task 1 |
| A DNS node reinstalled from nothing has all zones again | VM | 8 | 2026-12-31: yes, within 30 s, with the same serials (`reinstall`) |
| Names without the cluster; primary's volume emptied | live | 7 | Volume emptied, 2026-12-31: no name lost, with the secondaries there and without them. The names without the cluster: open, task 4 |

## Record

- [ ] ns-01: address, model, interface, MAC, disk. Router versions.
- [ ] Both external-dns live since 2026-12-31 20:59 EST. ns-01: open; step 6 starts a day after it.
- [ ] Blocky's log fields: [2d](built.md#2d-blocky). Metric names: [2h](built.md#2h-the-rest) has one of each part; the cluster's BINDs have `bind_up`, `bind_zone_serial{zone_name="greyrock.io"}`, `bind_incoming_queries_total{type}` and `bind_response_rcodes_total`. Those used in the rules are open.
