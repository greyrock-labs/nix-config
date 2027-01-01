# Step 3: dns-03, the cluster's BIND, the NAS on DHCP, monitoring

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), all of it. Each task can be its own session. Names, ports and key names are in the plan's
[table](../dns-redesign-plan.md#names-used-in-every-step).

**Result:** dns-03 runs the whole stack and the cluster has its BIND; no client uses either. The internal zones come from the DHCP nodes, `greyrock.io` from the two
new external-dns, beside `dns-sync` and the Technitium external-dns, which carry on.

**Tasks 1, 2 and 4** may start when step 1 is live, task 2 also needs step 2's task 3 merged. **The rest starts only when** step 1 is live and so are tasks 1 to 7 of [step 2](step-2-dhcp-nodes.md); its task 8 may still be open. Kea runs on dhcp-01 and dhcp-02 and writes names, and no result of step 2 that blocks
step 3 is open. Read step 2's [record](step-2-dhcp-nodes.md#record) for the addresses.

| Task | Pull requests | After | Can run beside |
|---|---|---|---|
| 1 OpenBao access | home-ops A | | 2, 3 |
| 2 The node module and its VM test | nix-config A | | 1, 3, 4 |
| 3 The NAS on DHCP | nix-config B | | 1, 2, 4; not beside [step U](step-u-utility-node.md)'s unlocker |
| 4 BIND in the cluster, two external-dns | home-ops B, C | 1 | 2, 3 |
| 5 dns-03 | nix-config C, D; home-ops D | 1, 2, 4 | |
| 6 Query logs and monitoring | home-ops E | 5 | |
| 7 The rest of the proofs | none | 6 | |

The results of the design's "To prove on the way" that belong here go in the [table at the end](#results). A later step waits for the rows that name it.

---

## Task 1: OpenBao access

One pull request, home-ops. No secret is made here, only who may read which path. The DHCP nodes' access, dns-03's transfer key included, is there since step 2.

**Files:** `scripts/openbao/nixos_hosts.yaml`, `roles/approle/dns-03.json`, `policies/host-dns-03.hcl`, `policies/external-secrets.hcl`, `README.md`.

- [x] NetBox: `10.1.25.22/32` (reserved, anycast) and AS 64517. A search before creating them found both free. dns-03's address is there since step 2, task 1.
- [x] `nixos_hosts.yaml`: `dns-03: []`; it reads only its own paths. `roles/approle/dns-03.json` is a copy of `dns-02.json` with policy `host-dns-03` and dns-03's address `/32` twice.
  `host_policies.py --check` passes.
- [x] `external-secrets.hcl`: `read` on `kv/data/hosts/<host>/bind-cluster-tsig` for dns-01, dns-02 and dns-03. `test_external_secrets_policy.py` passes, and fails on three deliberate mistakes.
- [x] The repository's offline tests and CI pass. Merged: [home-ops#122](https://github.com/greyrock-labs/home-ops/pull/122).
- [x] The owner applied it with `apply.py plan`, `policies` and `roles`. Changed: `external-secrets`, `host-dns-03` and the role `dns-03`, nothing else.

**Rollback:** revert and apply again; nothing reads the paths yet.

## Task 2: The node module and its VM test

One pull request, nix-config. No host uses it yet, so nothing live changes. Built test first. What the module does is in
[the servers' README](../README.md#dns-nodes); the code has the settings. Below: what the plan had wrong or left open, and what measuring gave.

**Files:** `nixos/modules/dns-node/` (`default.nix`, and one file for each part: `dnsdist.nix`, `blocky.nix`, `knot.nix`, `greyrock-zone.nix`, `announce.nix` with
`shared-address.sh`, `query-log.nix`, `metrics.nix`), `nixos/tests/dns.nix` and `dns.py`. Changed: `nixos/modules/bind/` (`recursion`, `keys` for a second zone, the
empty private reverse zones), `nixos/modules/nas/bgp.nix`, now `nixos/modules/bgp.nix` (`importCheck`, `timers`), `nixos/addresses.nix` (`dnsShared`, `clusterDns`, `bgpNeighbors`).

### 2a. Options

`mySystem.dnsNode.{address,announce,clusterServers,fallback,peers}`, described in `default.nix`. `peers` is the list of the reboot check: the other DNS nodes that are
there already, empty for dns-03 until step 6. Each must answer an internal name, `bao.greyrock.io`, a public name, and through its Blocky and its Knot; dnsdist sends the check names of those
two to them, for everyone. `fallback` has no `tls`: it is always TLS.

### 2b. dnsdist

- Three things that were not verified work in 2.1.3: `LuaRule` sees `pool` on a response, one server may be listed twice, `NetmaskGroupRule` takes a table.
- After `dr:restart()` the response action must return `DNSResponseAction.Allow`. With `None` the later rules look at a response that is gone, and a question over TCP loses
  its connection.
- The server `knot` needs `udpTimeout=6`. Knot waits two seconds for a VPS before it asks the other one, and dnsdist's own limit is two seconds.
- `knot` is down after three failed checks, not one, and the fallbacks are checked every five seconds.

### 2c. Knot

- **Old answers come from a second port, `127.0.0.1:5305`, at once.** With `serve-stale` alone Knot tries the upstreams for 2.0 to 4 seconds for each question, not only the
  first. Blocky's client gives up after a fixed two seconds whatever `upstreams.timeout` says, so a filtered client got nothing in ten seconds, at no try. On port 5305, which
  only dnsdist's last server `knot-stale` uses, a few lines of Lua let Knot use the old answer without trying first. Knot calls its Lua interface internal, so an update can
  break this; `internet-down` fails then.

### 2d. Blocky

- All lists were fetched on 2026-12-31 (HTTP 200). Every line of HaGeZi's wildcard files starts with `*.`. `dga7`, ShadowWhisperer's `Typo` and StevenBlack's file name single
  hosts, and block only those.
- Blocky answers `test.` itself (RFC 6761), so the test's public names are under `public.example`.
- The console log's fields: `client_ip`, `client_names`, `question_name` (with a trailing dot), `question_type`, `answer`, `response_code`, `response_type`, `response_reason`,
  `duration_ms`, `instance`. `queryLog.ignore.domains` leaves out the health checks' name.

### 2e. BIND

Forwards to dnsdist's recursion port `127.0.0.1:5304`, not to Knot itself as first planned: an alias to a public name would have had neither the fallback nor an old answer. Recursion for loopback only, secondary of the internal zones and `greyrock.io`, primary of an empty zone for every other private address: `privateReverse` in `nixos/modules/bind/internal-zones.nix` for both BIND and dnsdist.

### 2f. Starting alone

As planned.

### 2g. The shared address

As planned. The NAS's system is the same as before.

### 2h. The rest

- **Metrics:** Blocky and the BIND exporter both have Go's own metrics, so Vector gives each part's metrics the label `part` (`dnsdist`, `blocky`, `knot`, `bind`). Names to
  use: `dnsdist_queries`, `blocky_query_total`, `resolver_request_total`, `bind_up`, `vector_*`. Histograms come through unchanged. A stopped part's metrics are gone after 44 to 52 s in the VM, 85 s at the latest.
- Now and then (1 query in 25 in the VM) Vector sends the newest log entry only together with the next one
  ([vectordotdev/vector#26523](https://github.com/vectordotdev/vector/issues/26523), open). Nothing is lost, and on a real node the next query is never far.
- Vector does not start when its disk buffer (1 GiB) is larger than the free disk.

### 2i. The VM test

`nixos/tests/dns.nix`, five machines in the style of `nas.nix`: `dns3` and `dns2` (trait `dnsNode`; `dns3` with `announce`), `dhcp1` (trait `dhcpNode` as in step
2's test, primary, both nodes as its secondaries), `outside` (the VPSs' Knot on both tunnel addresses, a DNS-over-TLS server as `fallback` with a certificate of a test CA that only the nodes trust, and the module's own TLS settings, a small
BIND in place of the cluster's, which does not prove the `named.conf` of task 4, an FRR router as AS 64516, a fake NetBox) and `client` (DHCP). There is no `dhcp2`: the nodes list both DHCP nodes, so the test always has
one that does not answer. What only concerns the DHCP nodes is proven in step 2's test `dhcp`. There is no OpenBao: the test writes the key files, and two subtests
check what happens without them. Public names are `*.public.example`, held by `outside`; the nodes' Knot forwards without validation in the test only, since nothing
there is signed.

| Subtest | Asserts |
|---|---|
| `split` | `app.greyrock.io` in BIND answers from BIND; `public.greyrock.io`, only outside, answers; the apex MX comes from outside; `app.greyrock.io TXT` is an empty NOERROR and `outside` never saw it |
| `restart-in-time` | An uncached `public.greyrock.io` answers `dig +time=2 +tries=1` |
| `alias` | From `greyrock.io` to `internal.greyrock.io` and to `www.public.example`: the alias **and** an A record |
| `alias-without-target` | NXDOMAIN with the alias in the answer; `outside` was not asked for the first name |
| `reverse` | A PTR in `1.10` answers; `9.9.168.192.in-addr.arpa` is NXDOMAIN and `outside` never saw it |
| `one-tunnel-down` | One VPS away: every new name still answers, from the other one or the fallback |
| `metrics` | All four parts on port 9153, with their own label; gone when the part stops; nothing but metrics; the parts' own ports closed |
| `reboot-check` | Passes only while BIND, Blocky, Knot and dnsdist of the other node answer |
| `servfail-fallback` | A name both tunnel resolvers answer with SERVFAIL gets the fallback's answer within 2 s, over TLS, for a question over UDP and over TCP |
| `fallback-certificate` | With a certificate for another name the fallback is not used |
| `tunnels-down` | Tunnel addresses blocked: after the health check a new public name answers from the fallback, also behind an alias in `greyrock.io` |
| `internet-down` | Everything public blocked: a name asked before still answers after its TTL, at the first try, for a filtered client and behind an alias too; internal names answer at once; the address stays announced |
| `groups` | A blocked name and its subdomain are NXDOMAIN with TTL at most 120 from a filtered client, and resolve from a server address |
| `spoofed-subnet` | A filtered client sending `+subnet` with a guest's or a server's address is still blocked (only the guest's proves it: a server's is in Blocky's default group) |
| `rebinding` | `evil.public.example` with a 10.x answer has no address for the client; the allowed domains keep theirs |
| `lists-on-disk` | List source stopped, Blocky restarted: still blocks |
| `cluster-gone` | `outside`'s BIND stopped and `dns3` rebooted: `app.greyrock.io` answers |
| `transfer` | A record added on `dhcp1` is on both nodes within 5 s; a transfer from a node without a key, or with the other host's, is refused. `greyrock.io` can be taken from `dns3` with `cluster-dns-03`'s key and not without |
| `dhcp1-gone` | `dhcp1` off and both nodes rebooted: internal names answer |
| `no-openbao` | Key files present, `/run/secrets` empty, NetBox and `outside` down, `dhcp1` and both nodes rebooted together: internal names answer and `client` gets a lease |
| `first-boot-waits` | Key files missing: BIND does not start and starts by itself when they appear |
| `no-split-zone` | A node with only the internal zones does not announce; it does once `greyrock.io` has arrived. Losing `greyrock.io` later does not withdraw it |
| `withdraw` | Stopping each of dnsdist, BIND, Blocky and Knot withdraws the /32 from the router within 15 s, and starting it announces it again. A powered-off node is gone after the hold time of 9 s |
| `reinstall` | `dns3`'s whole `/var/lib/named` deleted: it fetches all zones again, with the serials of `dhcp1` and the cluster |
| `query-log` | A query from `client` reaches a fake VictoriaLogs with client, name, answer, reason and node; stopped for a minute, it arrives late and not twice |

- [x] Each subtest was written before the part it tests, and seen to fail: all did with only the trait and its options there.
- [x] `scripts/flake-lint.sh` and `scripts/flake-check.sh` pass (exit 0, 2026-12-31), and the VM tests `dns`, `dhcp` and `nas` in full. One alone:
  `NIX_KVM=1 scripts/nix-in-container.sh build -L --no-link .#checks.x86_64-linux.dns`.
- [x] Every row of [Results](#results) that says "VM" is filled in, but for the part of `nas` (task 3).
- [x] Docs: `docs/ci.md`, `AGENTS.md`, a section "DNS nodes" in `docs/servers/README.md`. Renovate has nothing new to read: every package is from nixpkgs.
- [x] Merged with this page. No host changes: `config.system.build.toplevel.drvPath` of all 11 is the same as before, the NAS included.

**If a proof fails**, the design says what replaces it. Do that only for the two it names (Knot takes over the split; external-dns writes addresses); for anything
else stop and report.

## Task 3: The NAS on DHCP

One pull request, nix-config. **It has to be live before step 4.** The switch cuts the NAS's network for seconds; the owner chooses when to confirm it
(`sudo comin confirmation accept`), and nothing else is merged meanwhile.

**Files:** `nixos/modules/server.nix`, `nixos/hosts/nas/default.nix`, `nixos/tests/nas.nix`, `nas.py`, `docs/servers/nas.md`.

- [ ] Before: step 2's tasks 1 to 7 are done, its task 8 is not being merged, both Keas are in `hot-standby`, and step U's unlocker part is not under way. NetBox has the reservation `10.1.20.12` with the MAC
  `9c:6b:00:d2:9d:7d` and `DHCP server dhcp-vlan20`, and both running Keas have it (`scripts/kea-command.py config-get`, only that entry). The interface is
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
- [ ] Merge; wait until comin on the NAS has built it and waits for confirmation. Ask the owner. They confirm.
- [ ] After it: `ip a` shows both addresses and MTU 9000, `ping -M do -s 8972` to a jumbo host works, Kea has the lease, `bao.greyrock.io` and
  `s3.greyrock.io/health/ready` answer, NFS mounts in the cluster work, both BGP sessions are established, `ntpq`-equivalent `timedatectl timesync-status` shows a
  server of ours.
- [ ] A renewal has passed (four hours) and nothing changed.

**Rollback:** revert; on the console if the network is gone, choose the previous generation at boot. The address is the same either way, so nothing else has to follow.

## Task 4: BIND in the cluster and the two external-dns

Done on 2026-12-31: [home-ops#123](https://github.com/greyrock-labs/home-ops/pull/123) with the first install, [home-ops#125](https://github.com/greyrock-labs/home-ops/pull/125) right after it without. No client uses it. The manifests and their reasons are in home-ops
`kubernetes/apps/network/bind/` and `external-dns/{bind,bind-crd}/`, the description in its `docs/network/dns-dhcp.md`. Below: what was verified, and what is not as first planned.

- [x] Addresses, all free before: load balancers `10.1.25.45` and `.46`, now in NetBox; Service addresses `10.96.0.53` (primary), `.54` and `.55` (secondaries).
- [x] Keys: `kv/cluster/bind-external-dns`, `kv/cluster/bind-external-dns-crd`, `kv/cluster/bind-transfer`, `kv/hosts/dns-03/bind-cluster-tsig`, recorded in home-ops
  `docs/network/dns-dhcp.md`. Their hashes differ. dns-02's and dns-01's come in steps 6 and 8.
- [x] Kustomizations `bind-primary`, `bind-secondary`, `externaldns-bind` and `externaldns-bind-crd`: `flate test all` and `flate diff all` (additions only), then all Ready, and all five
  exporter and external-dns targets up.
- [x] Primary: one pod with a volume that kopiur backs up hourly, zone file and journal in one directory. Its init container is
  [`zone-init.sh`](https://github.com/greyrock-labs/home-ops/blob/main/kubernetes/apps/network/bind/primary/resources/zone-init.sh): it starts from the newest copy it can reach, and from
  nothing only with `FIRST_INSTALL=yes`. `test_zone_init.py` has 17 cases, with stand-ins and with BIND's real tools and journals; it runs in CI. The servers it asks are in `copies`
  beside it, `address port key-file` per line: today the two secondaries only.
- [x] Secondaries: two, on k8s-02 and k8s-03, with a toleration for the workers' taint `greyrock.io/workload`. `externalTrafficPolicy` is `Cluster`: only k8s-01 speaks BGP and no secondary runs there.
  Cilium's DSR keeps the client's address, so the policy by address works. **Both addresses depend on k8s-01.** `publishNotReadyAddresses` lets the first notify reach a secondary that has
  no zone yet; it answers SERVFAIL until then.
- [x] Network policies: dns-01 and dns-02 get answers over UDP and TCP, the workstation times out.
- [x] The two external-dns (0.24). The flag is `--rfc2136-axfr`. `--min-ttl=300s`, or a record without a TTL gets 0; not `--rfc2136-min-ttl`, which writes a lower TTL again at every pass.
  HTTPS is no managed type in 0.24 and no DNSEndpoint has one. Both take `dns-scope in (internal,shared)`. `ingress-ext.greyrock.io` is claimed by the Service
  of envoy-external (`10.1.25.41`) and by the DNSEndpoint `public-edge` (`104.168.59.58`): at home it is to be the first, in public DNS the second. Until home-ops has that, `externaldns-bind` leaves the name out.
- [x] `nix-config-source.yaml` and `nix-config-webhook.yaml` are unchanged. Step 8 moves them.
- [x] Serials: 4 on `10.1.25.45`, `10.1.25.46` and the primary. Names: a transfer compared as a set with the Technitium records of external-dns, 65 and 65, no difference; 46 of owner `main`, 19 of
  `main-crd`, none with two. A second pass of both changes nothing, and neither logs an error.
- [x] A rebuilt cluster: home-ops `docs/cluster-rebuild.md`. `copies` gets dns-03 in [task 6](#task-6-query-logs-and-monitoring), dns-02 and dns-01 in steps 6 and 8.
- [x] `FIRST_INSTALL` is gone. The primary restarted and its serial did not go back.
- [x] First snapshot `bind-primary-20270101020200`: succeeded, with zone file and journal, seen in the restored volume.
- [x] Restore: snapshot at serial 4, then a test name (serial 5), primary to 0, claim deleted. `RestoreSucceeded`, `resolution: Snapshot`; the init container found 4 on the volume and 5 on both
  secondaries and took that. The transfer was identical, all 134 records.
- [x] Restore alone, both secondaries at 0 too: the primary kept the volume's serial 4, external-dns added the missing name, both secondaries fetched serial 5, 134 records again.
- [x] A secondary deleted, a `dig` loop for 50 s: `.46` answered 197 of 197; `.45` failed for about a second and then had the zone.
- [x] Docs in home-ops: platform, apps, overview, dns-dhcp, runbooks, cluster-rebuild.

For later tests: `flux resume` does not bring replicas back after a scale to 0, so scale up by hand. Until dns-03 runs, each secondary logs failed notifies to `10.1.20.34` port 5301;
that is expected. Renovate keeps BIND on even minors (`.renovate/apps/bind.json5`).

**Rollback:** remove the four Kustomizations. Nothing reads them, and Technitium's external-dns never stopped.

## Task 5: dns-03

nix-config C (the host), then the install, then D (Gatus); home-ops D (router, monitoring targets, docs).

### Before the install

- [ ] The machine is a NUC i7. The owner boots it with any Linux. Read there and write here: model, `ip -br link` (interface, MAC), `lsblk -o NAME,SIZE,MODEL,SERIAL`
  and the disk's `/dev/disk/by-id/` name, `systemd-analyze has-tpm2` and `cat /sys/class/tpm/tpm0/tpm_version_major` (2), UEFI. MAC, serial and address go in NetBox (device, interface, the address step 2 reserved).
- [ ] The key `kv/hosts/dns-03/bind-transfer-tsig`, as in [the plan](../dns-redesign-plan.md#making-a-tsig-key).
- [ ] nix-config C: `nixos/hosts/dns-03/{default,hardware,disko}.nix`, modelled on dns-02's; `flake.nix`.
  - `network.static` with dns-03's address, gateway `10.1.20.1`. No `dns`: the trait sets it, 127.0.0.1 and then dns-01 and dns-02.
  - Traits `server`, `sshServer`, `comin`, `nodeExporter`, `smartctlExporter`, `openbaoAgent`, `dnsNode`; nothing else.
  - `dnsNode.address`; no `announce` before step 5.
  - On dhcp-01 and dhcp-02: `bind.internal.secondaries` gets `"dns-03"`. BIND restarts there, Kea does not: check it in CI's diff.
  - `comin.deployDelay = 2700`: after dns-01 (1800), before the NAS (3600). `autoReboot.schedule = "*-*-02/2 05:30:00"`: an hour after dns-02 and half an hour after
    dhcp-02, on days dns-01 and dhcp-01 do not reboot.
  - The disk is encrypted from the start: LUKS2 with `tpm2-device=auto` as in dns-02's `disko.nix`. Secure Boot is off for the install and turned on after it, with pull request D
    ([secure-boot.md](../../migration/secure-boot.md)); the TPM is enrolled only after that.
  - In the same pull request: dns-03 in `mySystem.resolver.dnsClients` (which also opens the tunnels' `AllowedIPs` and the firewall on the VPSs) and in their Gatus
    endpoints. Gatus would alert until dns-03 is installed: add its endpoint in D instead.
  - Docs: `AGENTS.md` (the count of servers and the list), `docs/servers/README.md` (Hosts, deployment order, install), `docs/README.md`.
- [ ] Router, with the exact change approved by the owner: address list `dns` gets dns-03. That also lets it through `dns to dns servers`. dns-03 to `10.254.53.2`
  and `.6`: check from the rules in home-ops `docs/network/router-baseline.md` that a new connection from VLAN 20 passes, as dns-01's does. Record it there
  (home-ops D) and in `docs/network/tools/gen_office_gw.py`.
- [ ] CI built dns-03 and the pull request is merged. The VPSs and both DHCP nodes have deployed it: `comin_deployment_info`.

### The install

The owner runs it. The agent writes the block from [Install (step 23)](../README.md#install-step-23), steps 1 and 7, without what dns-01 carried over, and fills in
every value. It has:

- [ ] A new `secret_id` for AppRole `dns-03`, both IDs in `kv/admin/approle/dns-03` and in the `--extra-files` tree on tmpfs.
- [ ] A disk passphrase of dns-03's own, `dns-03 - Disk Recovery Key` in the owner's 1Password, given to nixos-anywhere with `--disk-encryption-keys`; recorded in the table of
  [disk-encryption.md](../../migration/disk-encryption.md#what-it-gives).
- [ ] nixos-anywhere for `.#dns-03`. It wipes the disk named above: the agent states its model and serial again when asking.
- [ ] First boot with the passphrase; then the Secure Boot keys. `boot.secureBoot.enable` needs them, so it comes in pull request D; then the rest of Secure Boot
  and the TPM by the two documents.

### After it

- [ ] `comin_deployment_info` for dns-03 is `done`, no failed unit, `bootctl status` says Secure Boot is on, a reboot needs no passphrase.
- [ ] From the workstation, against dns-03's address: the 28 static names, with a PTR for each in `10.1.0.0/16` and `10.255.255.0/24`; `bao.greyrock.io` is
  `10.1.25.21`; `greyrock.io MX` equals public DNS; `cloudflare.com` has `ad` with `+dnssec`; `dnssec-failed.org` is SERVFAIL. Note: a SERVFAIL from Knot also goes
  to Quad9, which validates too.
- [ ] From a VLAN 10 client: a domain of the Pro++ list is NXDOMAIN; from a server it resolves.
- [ ] The zones' serials on dns-03 and `10.1.25.45` are equal for `greyrock.io`; the three internal zones' equal dhcp-01's (`dig @<address> -p 5301` from dns-03).
- [ ] nix-config D: `boot.secureBoot.enable` on dns-03; Gatus on both VPSs gets dns-03.
- [ ] home-ops D: scrape targets (`node-exporter`, `smartctl-exporter`, `comin`), the router's record, `docs/network/dns-dhcp.md` (dns-03), `docs/overview.md`.

**Rollback:** nobody uses it. Turn it off; the pull requests can stay.

## Task 6: Query logs and monitoring

One pull request, home-ops.

- [ ] The way in: an HTTPRoute `victoria-logs-insert` on `envoy-internal`, host `logs-insert.greyrock.io`, **only** the exact path `/insert/jsonline`, to
  `victoria-logs` port 9428. A SecurityPolicy on that route with `authorization.defaultAction: Deny` and `clientCIDRs` = the three nodes' addresses `/32` (pattern:
  `crowdsec/app/securitypolicy.yaml`). The network policy `victoria-logs-ingress` already admits envoy-internal.
- [ ] Checks: from dns-03 `POST /insert/jsonline` is 200 and `/select/logsql/query` 404; from dns-01's address too; from k8s-01's, 403. A query from VLAN 10 to
  dns-03 is in Grafana within a minute with client, name, answer, reason and `node`. No other path of `victoria-logs.greyrock.io` opened.
- [ ] The nodes read their copy of `greyrock.io` for that name, so logs flow only while Envoy is up; Vector's buffer covers the rest. Scale `victoria-logs` down for
  five minutes: the queries arrive afterwards.
- [ ] dns-03 as a copy for the cluster's primary, which task 7 needs: the line `10.1.20.34 5301 /keys/cluster-dns-03.conf` in `bind/primary/resources/copies`, that key as a file of its own in the
  primary's ExternalSecret, and egress to port 5301 of dns-03.
- [ ] One ScrapeConfig `dns-node` for dns-03, port 9153. `up` is 1 and each of the four parts has metrics.
- [ ] Blackbox: dns-03 in new jobs `dns_node_internal` (`dns-probe.internal.greyrock.io`), `dns_node_greyrock` (a module that asks for `bao.greyrock.io` and expects
  `10.1.25.21`) and `dns_node_public`. Exclude them from the general probe alert, as the present ones are. The present jobs stay as they are until steps 7 and 8.
- [ ] The PrometheusRule `dns.yaml` of step 2 gets these. Read each metric's exact name from the live endpoint first and write the rule from that; a rule on a name
  that does not exist never fires.

  | Alert | When | For | Severity |
  |---|---|---|---|
  | `DnsPartDown` | `up{job="dns-node"}` is 0, a part's `dns_shared_address_check` is 0, or a part's metrics are absent | 5m | warning |
  | `DnsNodeDown` | a node fails `dns_node_internal` | 5m | warning |
  | `DnsSharedAddressNotAnnounced` | `dns_shared_address_announced == 0` | 5m | warning |
  | `DnsZoneSerialDiffers` | a zone's serials differ between its servers | 15m | warning |
  | `DnsPublicFallback` | dnsdist answers from a server of order 2 | 10m | warning |
  | `BlocklistStale` | `blocky_last_list_group_refresh_timestamp_seconds` older than 48 h | 1h | warning |
  | `DnsQueryLogMissing` | dnsdist hands Blocky queries and Vector sends none | 30m | warning |

  Serials: the cluster's bind-exporters give `bind_zone_serial`. If that of a node or a DHCP node does not, a small check on dns-03 that asks each server, both DHCP nodes
  included, and writes a textfile metric. Not known: whether Blocky's refresh time also advances when a download fails and the copy on disk is used. Test it in the
  VM; if so, alert on `blocky_failed_downloads_total` as well.
- [ ] Each alert seen firing once: stop the part on dns-03 (the owner, or with their yes), or test the expression with `promtool test rules`. Say beforehand which
  will reach Pushover.
- [ ] The four dashboards [below](#dashboards). Each panel is seen with real data from dns-03; one that stays empty goes or gets a reason.
- [ ] Docs: `docs/monitoring/{README,alerting}.md`.

### Dashboards

The owner asked for these on 2026-12-31. They take the place of Technitium's console. Each is a `GrafanaDashboard` in home-ops, in one folder "DNS and DHCP" with the DHCP one of step 2, with its JSON in the repository. A variable
`node` covers dns-02 and dns-01 as they join, so steps 6 and 8 change nothing. Read each metric's exact name from the live endpoint first.

| Dashboard | Shows | From |
|---|---|---|
| **DNS overview** | Queries per node and pool, blocked share, use of the public fallback, answer codes, which nodes announce the shared address, each part's check, state of both VPSs' Knot, age of the blocklists | Prometheus |
| **DNS performance** | The time and load of each layer, see the next table | Prometheus |
| **DNS queries** | Top names, top blocked names, busiest devices, and the log to search by device, name and reason, 14 days. Only what passes Blocky is in it | VictoriaLogs |
| **BIND** | Serial of each zone on every server, side by side; transfers and failed ones; updates taken and refused, from Kea and from external-dns; the cluster's three too | Prometheus |

**DNS performance** has one row per layer, in the order a query passes them, each with median, 95th and 99th percentile where there is a histogram, queries per second, errors and timeouts, and the hit rate where it
has a cache:

| Row | Time | Notes |
|---|---|---|
| What clients see | dnsdist's own histogram, `dnsdist_latency` | The whole way. By node |
| dnsdist to each server behind it | `dnsdist_server_latency`, per server: Blocky, Knot, BIND, public fallback | A running average, not a percentile. The one source for BIND: its exporter's `query_duration_seconds` is for recursion, not for answers from its zones |
| Blocky | `blocky_request_duration_seconds`, by response type | A blocked or cached answer is Blocky's own time; a resolved one includes Knot |
| Knot at home | Knot's latency histogram, and its cache | A cached answer is its own time; the rest includes the tunnel and the VPS |
| Knot on the VPSs | the same metrics, job `knot-upstream` | Includes the servers on the internet |
| Tunnel | blackbox `wg_upstream` | The round trip alone |

- Each time **includes the layers that query went through below it**, and not every query goes through all: a cached or blocked answer stops at its layer, and BIND and the public fallback are asked by dnsdist directly. The tunnel's round trip is a probe of its own. The dashboard
  says so in its header, and no panel subtracts percentiles, which gives wrong numbers. The first row, from the bottom, that rises is where to look first.
- Below the rows: CPU and memory of each part's unit if node-exporter has them, otherwise of the node.
- Check that the histograms come through Vector unchanged: the same buckets as on loopback.
- [ ] Proof: delay the tunnel in the VM, or compare a fresh name with a cached one on dns-03: the right rows rise and the others do not.

## Task 7: The remaining proofs

- [ ] RouterOS. Read the version of office-gw and office-crs309. BGP multipath needs 7.22 (its changelog); the option is `multipath=<number>` on
  `/routing/bgp/instance` (RouterOS manual, "BGP instance", read 2026-12-31). If an upgrade is needed, that is a question for the owner before step 5. Read in the
  manual whether office-crs309 offloads ECMP routes in hardware and how it spreads UDP, and write it below. **ECMP itself cannot be proven here**: with only dns-03
  there is one path. Step 6 proves it.
- [ ] The cluster's names without the cluster: scale both secondaries and the primary to 0 for ten minutes. dns-03 answers `bao.greyrock.io` and ten others, also
  after its BIND restarts. Scale up; serials agree.
- [ ] An old snapshot and only a node: after a snapshot let external-dns add a test name, wait until dns-03 has it, scale all three BINDs to 0, delete the primary's volume claim, and scale
  up only the primary. Its init container takes the zone from dns-03, test name included. Then the secondaries. Record.
- [ ] A restart of dns-03 with OpenBao unreachable: the VM's `no-openbao` is the proof. On the machine, only look: after its next reboot BIND's start is earlier
  than the agent's first login.

## Results

Fill in each: result, date, and where it was seen. "Blocks" is the step that must not start without it.

| What | Where | Blocks | Result |
|---|---|---|---|
| NXDOMAIN from BIND goes to recursion, SERVFAIL to the fallback, within 2 s | VM; dns-03 | 4 | VM, 2026-12-31: yes, over UDP and TCP, each within 0.1 s (`restart-in-time`, `servfail-fallback`). dns-03: open |
| Seconds until a stale answer comes, and whether the second try gets it | VM | 5 | 2026-12-31: at most 0.1 s at the first try, for filtered and other clients, with Knot's second port ([2c](#2c-knot)); without it 2 to 4 s, and nothing for filtered clients (`internet-down`) |
| Aliases get full answers | VM; dns-03 | 4 | VM, 2026-12-31: yes, to an internal and to a public name (`alias`). dns-03: open |
| Multipath: versions, option, hardware offload | manual, routers | 5 | |
| Everything starts with OpenBao, NetBox, cluster and internet away; the NAS gets its address | VM (`dns`, `nas`) | 5 | `dns`, 2026-12-31: dhcp-01 and both DNS nodes start together with all of that away, internal names answer and a client gets a lease (`no-openbao`). `nas`: open, task 3 |
| A DNS node reinstalled from nothing has all zones again | VM | 6 | 2026-12-31: yes, within 30 s, with the same serials (`reinstall`) |
| Names without the cluster; primary's volume emptied | live | 5 | Volume emptied, 2026-12-31: no name lost, with the secondaries there and without them (task 4). The names without the cluster, and the zone taken back from dns-03: open, task 7 |

## Record

- [ ] dns-03: address, model, interface, MAC, disk. Router versions.
- [x] Cluster addresses really used: as planned, `10.1.25.45` and `.46`, `10.96.0.53` to `.55`. Of the plan's table no name changed but `mySystem.dnsNode.peers`, which is new.
- [ ] Both external-dns live since 2026-12-31 20:59 EST. dns-03: open; step 4 starts a day after it.
- [ ] Blocky's log fields: [2d](#2d-blocky). Metric names: [2h](#2h-the-rest) has one of each part; the cluster's BINDs have `bind_up`, `bind_zone_serial{zone_name="greyrock.io"}`, `bind_incoming_queries_total{type}` and `bind_response_rcodes_total`. Those used in the rules are open.
