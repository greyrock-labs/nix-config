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

- [ ] In NetBox, both checked free first: `10.1.25.22/32` and AS 64517. dns-03's address is there since step 2, task 1.
- [ ] `nixos_hosts.yaml`: `dns-03: []`; it reads only its own paths. `roles/approle/dns-03.json`: a copy of `dns-02.json` with policy `host-dns-03` and dns-03's address `/32` twice.
  Generate the policy.
- [ ] `external-secrets.hcl`: `read` on `kv/data/hosts/dns-01/bind-cluster-tsig`, and the same for dns-02 and dns-03. External Secrets reads only `kv/cluster/*` and
  `cluster-push/*` today.
- [ ] `scripts/openbao/host_policies.py --check` and the repository's offline tests pass. Merge.
- [ ] The owner applies it (`apply.py` needs their login): `scripts/openbao/apply.py plan`, then `policies` and `roles`. The plan shows the new policy and role, and changes to
  `external-secrets`, nothing else.

**Rollback:** revert and apply again; nothing reads the paths yet.

## Task 2: The node module and its VM test

One pull request, nix-config. No host uses it yet, so nothing live changes. It is the largest piece; build it test first, one subtest at a time.
The shared BIND part and the DHCP nodes are there since step 2 (`nixos/modules/bind/`, `nixos/modules/kea/`, `nixos/modules/dhcp-node/`).

**Files**

| Create | For |
|---|---|
| `nixos/modules/dns-node/default.nix` | Trait `dnsNode`, the options, firewall, reboot check |
| `dnsdist.nix`, `blocky.nix`, `knot.nix`, `greyrock-zone.nix`, `announce.nix`, `query-log.nix` in it | One part each |
| `nixos/tests/dns.nix`, `nixos/tests/dns.py` | The VM test |

Modify: `nixos/modules/bind/` (recursion, and secondaries of a second zone), `nixos/modules/nas/bgp.nix` (move to `nixos/modules/bgp.nix`), `nixos/addresses.nix`,
`flake.nix` (check `dns`), `scripts/flake-vm-tests.sh`, `docs/ci.md`, `AGENTS.md` ("Validation").

### 2a. Options

```nix
mySystem.dnsNode = {
  address           # str: the node's own address
  announce          # bool, default false: FRR announces addresses.dnsShared
  clusterServers    # list of str, default addresses.clusterDns: whom greyrock.io is transferred from
  fallback          # list of { address; hostname; tls ? true; }, default Quad9 9.9.9.9 dns.quad9.net and Cloudflare 1.1.1.1 cloudflare-dns.com
};
```

The trait sets `mySystem.bind = { enable = true; address; recursion = true; internal.role = "secondary"; }`, so every DNS node has the same configuration. `addresses.nix` gets
`dnsShared = "10.1.25.22"` and `clusterDns`; dns-03's address is there since step 2.

### 2b. dnsdist

`services.dnsdist` with `listenAddress = "127.0.0.1"`, the rest in `extraConfig`. `@…@` is filled from Nix. The query rules do not run again after a restart (`dnsdist.cc`, 2.1.3), so
the response rule chooses the pool itself.

```lua
setSecurityPollSuffix("")
addLocal("@address@:53")
addLocal("@shared@:53")
addLocal("127.0.0.1:5304")
setACL({"127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"})
setServerPolicy(firstAvailable)
setServFailWhenNoServer(true)
setECSSourcePrefixV4(32)
setECSOverride(true)              -- a client's own subnet option must not choose its blocklists
webserver("127.0.0.1:8083")
setWebserverConfig({acl="127.0.0.1", statsRequireAuthentication=false})

math.randomseed(os.time())
-- A new name each time: neither a cache nor a stale answer can satisfy it. The VPSs hold the subtree.
local function upstreamCheck()
  return newDNSName(string.format("c%d.upstream-check.internal.greyrock.io.", math.random(1, 2^30))), DNSQType.A, DNSClass.IN
end

newServer({address="127.0.0.1:5301", name="bind", pool="bind", checkName="internal.greyrock.io.", checkType="SOA", mustResolve=true})
newServer({address="127.0.0.1:5303", name="blocky", pool="blocky", useClientSubnet=true, checkName="blocky-check.internal.greyrock.io.", mustResolve=true})
newServer({address="127.0.0.1:5302", name="knot", pool="recursion", order=1, checkFunction=upstreamCheck, checkTimeout=1500, mustResolve=true})
-- @fallback@: one per entry, pool={"recursion","fallback"}, order=2, tls="openssl", subjectName=…, validateCertificates=true, port 853
-- The internet is gone and every check above fails: Knot still has stale answers.
newServer({address="127.0.0.1:5302", name="knot-stale", pool="recursion", order=3, healthCheckMode="up", udpTimeout=6})

local internal = newSuffixMatchNode()
-- @internalZones@: internal.greyrock.io and every private reverse zone (the list of 2e)
local ours = newSuffixMatchNode()
ours:add(newDNSName("greyrock.io."))

addAction(AllRule(), LuaAction(function(dq) dq:setRestartable() return DNSAction.None end))
addAction(DSTPortRule(5304), PoolAction("recursion"))
addAction(SuffixMatchNodeRule(internal), PoolAction("bind"))
addAction(QNameRule("greyrock.io."), PoolAction("recursion"))
addAction(SuffixMatchNodeRule(ours), PoolAction("bind"))
addAction(NetmaskGroupRule({"10.1.20.0/24", "10.1.30.0/24", "10.1.99.0/24", "127.0.0.0/8", "172.16.0.0/12"}), PoolAction("recursion"))
addAction(AllRule(), PoolAction("blocky"))

local function restartOn(pool)
  return LuaResponseAction(function(dr)
    dr.pool = pool
    dr:restart()
    return DNSResponseAction.None
  end)
end
-- Only when BIND knows nothing: an alias whose target is missing has an answer, and stays.
addResponseAction(AndRule({RCodeRule(DNSRCode.NXDOMAIN), RecordsCountRule(DNSSection.Answer, 0, 0), SuffixMatchNodeRule(ours), NotRule(SuffixMatchNodeRule(internal)),
  LuaRule(function(dr) return dr.pool == "bind" end)}), restartOn("recursion"))
addResponseAction(AndRule({RCodeRule(DNSRCode.SERVFAIL), LuaRule(function(dr) return dr.pool == "recursion" end)}), restartOn("fallback"))
```

Not verified, so the test decides: whether `LuaRule` sees `pool` on a response (if not, test `dr.pool` inside the `LuaResponseAction`, as the 2.1 documentation's
example does), whether one server may be listed twice, and whether `NetmaskGroupRule` takes a table directly.

### 2c. Knot

The helper of step 1 (`mySystem.knot`), with:

```nix
network.listen = [ { interface = "127.0.0.1"; port = 5302; } ];
cache.size-max = "500M";
options.serve-stale = true;
local-data.rules = [ { name = "knot-check.internal.greyrock.io"; address = "192.0.2.54"; ttl = "5s"; } ];
forward = [
  { subtree = "upstream-check.internal.greyrock.io"; servers = upstreams; options.dnssec = false; }   # not signed
  { subtree = "."; servers = upstreams; }
];
```

`upstreams` is `[ "10.254.53.2" "10.254.53.6" ]` in the form the schema wants (`servers[].address`). Knot tries upstreams for about four seconds before it gives a stale answer
(its documentation), longer than a client waits, so the first question gets nothing and the repeated one is answered: measure it (2h) and record it.

### 2d. Blocky

```nix
services.blocky.settings = {
  ports = { dns = "127.0.0.1:5303"; http = "127.0.0.1:4000"; };
  upstreams = { init.strategy = "fast"; groups.default = [ "tcp+udp:127.0.0.1:5304" ]; };
  bootstrapDns = [ { upstream = "tcp+udp:127.0.0.1:5304"; } ];
  ecs = { useAsClient = true; forward = false; };
  customDNS.mapping."blocky-check.internal.greyrock.io" = "192.0.2.55";
  blocking = {
    blockType = "nxDomain";
    blockTTL = "2m";
    loading = {
      strategy = "fast";
      refreshPeriod = "4h";
      downloads = { timeout = "1m"; attempts = 5; cooldown = "10s"; cachePath = "/var/lib/blocky/lists"; };
    };
    denylists = { filtered = [ … ]; guest = [ … ]; };
    allowlists.filtered = [ "*.mask-api.icloud.com" "*.tailscale.com" "*.greyrock.io" ];   # inline block, one per line
    clientGroupsBlock = { default = [ "filtered" ]; "192.168.23.0/24" = [ "guest" ]; };
  };
  rebindingProtection = { enable = true; allowedDomains = [ "home.arpa" "greyrock.io" "plex.direct" "ipv4only.arpa" ]; };
  prometheus.enable = true;
  log.format = "json";
  queryLog.type = "console";
};
```

- `cachePath` keeps the lists on disk, serves them when the source is down, and with `fast` starts from them (Blocky 0.38 documentation, "Downloads").
  `/var/lib/blocky` is the module's state directory.
- Lists, base `https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/`, **not** the `-onlydomains` files of today: `pro.plus.txt`, `tif.txt`, `doh-vpn-proxy-bypass.txt`,
  `native.<vendor>.txt` for amazon, apple, huawei, lgwebos, oppo-realme, roku, samsung, tiktok, vivo, winoffice, xiaomi; guest `nsfw.txt`. Fetched on 2026-12-31: `pro.plus`, `tif`,
  `doh-vpn-proxy-bypass`, `nsfw` and three of the native ones exist; check the rest. Check too that their lines start with `*.`.
- `hagezi/nrd` has `domains/dga7.txt` only (no wildcard file, 2026-12-31), and ShadowWhisperer `Typo` is plain too. Blocky's plain domains do not cover subdomains, so these two
  block less than today. StevenBlack's file is a hosts file and names each host; nothing changes there. Accept that and write it in the docs.
- Blocky's HTTP port can also switch blocking off (`/api/blocking/disable`), so it stays on loopback, where Vector reads `/metrics`.

### 2e. BIND

[Step 2](step-2-dhcp-nodes.md#3b-bind-the-shared-part) made `nixos/modules/bind/`: the keys on disk, the check at build, port 5301, the internal zones as primary or
secondary. A DNS node adds:

```
options (recursion = true):  recursion yes; allow-recursion { 127.0.0.1; }; allow-query { any; }; forwarders { 127.0.0.1 port 5302; }; forward only;
                             dnssec-validation no; allow-transfer { none; }; minimal-responses yes; notify explicit;
```

- **Empty zones are declared, not built in.** BIND makes its automatic ones only without a global `forward only` (9.20 manual, "empty zones"), and with
  `forward first` it would ask the root itself when Knot fails. So one Nix list, `privateReverse` = `10`, `16.172` to `31.172` and `168.192` (each `.in-addr.arpa`),
  gives both an empty primary zone per entry and dnsdist's `internalZones`. The more specific `1.10` and `255.255.10` win where they exist.
- The internal zones: `type secondary`, transferred from dhcp-01 **and** dhcp-02, port 5301, key `transfer-<host>`, `allow-notify` with that key, and
  `allow-transfer { key "transfer-<host>"; }`, so dhcp-01 can take the zones back. No DNS node is a primary, and none needs anything special for a first install or
  a reinstall.
- `greyrock.io`: secondary on every node, `primaries { 10.1.25.45 key "cluster-<host>"; 10.1.25.46 key "cluster-<host>"; }`, `allow-notify { key "cluster-<host>"; }`,
  `allow-transfer { key "cluster-<host>"; }`, so the cluster's primary can take the zone back. The notify
  comes from a cluster node's address, so only the key identifies it. The key's file:

  ```nix
  mySystem.openbaoAgent.secrets."tsig-cluster-${host}" = {
    path = "/var/lib/dns-keys/cluster-${host}.conf";
    owner = "root"; group = "named"; mode = "0440"; units = [ "bind.service" ];
    template = ''key "cluster-${host}" { algorithm hmac-sha256; secret "{{ with secret "kv/data/hosts/${host}/bind-cluster-tsig" }}{{ .Data.data.secret }}{{ end }}"; };'';
  };
  ```

### 2f. Starting alone

- `mySystem.openbaoAgent.waitForServer = true` and `networking.hosts.${addresses.nasServices} = [ "bao.greyrock.io" ];`, as on the DHCP nodes. The agent's hook
  leaves a service alone when its file did not change (step 2, task 2).

### 2g. The shared address

- `nixos/modules/bgp.nix`: options `importCheck` (default `false`, as the NAS has it) and `timers` (null or `{ keepalive; hold; }`), giving `bgp network import-check` and
  `timers bgp 3 9`. The NAS's generated FRR file must not change: compare it before and after.
- `announce.nix`, when `cfg.announce`: trait `bgp` with AS 64517, router id `cfg.address`, network `10.1.25.22/32`, import check on, timers 3 and 9, and the NAS's two neighbors.
- `boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1` on every node, also without `announce`: dnsdist binds the address before it exists.
- `dns-shared-address.service`: makes the dummy link `dns-shared` (no `.network` file, so networkd leaves it alone), then loops every 2 seconds. The three
  questions, each `dig +time=1 +tries=1`: `internal.greyrock.io SOA` to dnsdist on `127.0.0.1:53`, which covers dnsdist and BIND; `blocky-check…` to
  `127.0.0.1:5303`; `knot-check…` to `127.0.0.1:5302`. An answer, not only NOERROR, counts. **To begin** announcing, a fourth must hold: BIND on `127.0.0.1:5301` answers `greyrock.io SOA` with
  authority. Without that zone the node would answer `bao.greyrock.io` with SERVFAIL. It is asked of BIND, because dnsdist sends the name itself to recursion. It is no reason to stop
  announcing: a zone that ends after four weeks without the cluster would take all three nodes away at once. Three failed rounds remove `10.1.25.22/32` from the link, three good
  ones add it. On stop it is removed.
- It writes `dns_shared_address_announced` (0 or 1) and `dns_shared_address_check{part="bind|blocky|knot|greyrock"}` to `/run/dns-shared/dns.prom`, with its own
  `--collector.textfile.directory`, as `reboot.nix` does.

### 2h. The rest

- Firewall: TCP and UDP 53 for everyone; 5301 TCP and UDP from the other DNS nodes, both DHCP nodes and the cluster nodes only; 9153 through `mySystem.monitoring.ports`.
- `mySystem.autoReboot.checks.dns-node`: every other node that has `dnsNode` answers `internal.greyrock.io SOA` and `cloudflare.com A`. Its list is an option; empty
  for dns-03 until step 6, when dns-02 joins.
- `query-log.nix`: `services.vector`, `journaldAccess = true`, source `journald` with `include_units = [ "blocky" ]`, a `remap` that parses Blocky's JSON and drops
  everything that is not a query, adds `node`, and a sink:

  ```nix
  sinks.victorialogs = {
    type = "http"; inputs = [ "queries" ]; compression = "gzip"; healthcheck.enabled = false;
    uri = "https://logs-insert.greyrock.io/insert/jsonline?_stream_fields=node,app&_msg_field=message&_time_field=timestamp";
    encoding.codec = "json"; framing.method = "newline_delimited";
    buffer = { type = "disk"; max_size = 1073741824; when_full = "drop_newest"; };
  };
  ```

  The form is VictoriaLogs' own example. Blocky's field names in the console log are not documented: read them in the VM and write them here.
- **Metrics**, `metrics.nix`: Vector too, so there is no Caddy on the node. A `prometheus_scrape` source with the loopback endpoints of dnsdist (`8083/metrics`), Blocky (`4000/metrics`),
  Knot (`8453/metrics/prometheus`) and the BIND exporter (`9119/metrics`), the source `internal_metrics`, and one sink `prometheus_exporter` on the node's own address, port 9153. It
  serves only metrics; nothing sent there can change a setting. The four have different metric names; check that, and that histograms come through unchanged.
  When a part stops, its metrics must disappear and not stand still: subtest `metrics` stops Blocky and looks, and that port 9153 answers nothing but metrics.
- The node's own resolver: `127.0.0.1` first, then the other nodes' addresses.

### 2i. The VM test

`nixos/tests/dns.nix`, five machines in the style of `nas.nix`: `dns3` and `dns2` (trait `dnsNode`; `dns3` with `announce`), `dhcp1` (trait `dhcpNode` as in step
2's test, primary, both nodes as its secondaries), `outside` (the VPSs' Knot on both tunnel addresses, a DNS-over-TLS server as `fallback` with a certificate of a test CA that only the nodes trust, and the module's own TLS settings, the cluster's BIND with the
`named.conf` of task 4, an FRR router as AS 64516, a fake NetBox) and `client` (DHCP). There is no `dhcp2`: the nodes list both DHCP nodes, so the test always has
one that does not answer. What only concerns the DHCP nodes is proven in step 2's test `dhcp`. There is no OpenBao: the test writes the key files, and two subtests
check what happens without them. Public names are `*.public.test`, held by `outside`; the nodes' Knot forwards without validation in the test only, since nothing
there is signed.

| Subtest | Asserts |
|---|---|
| `split` | `app.greyrock.io` in BIND answers from BIND; `public.greyrock.io`, only outside, answers; the apex MX comes from outside; `app.greyrock.io TXT` is an empty NOERROR and `outside` never saw it |
| `restart-in-time` | An uncached `public.greyrock.io` answers `dig +time=2 +tries=1` |
| `alias` | From `greyrock.io` to `internal.greyrock.io` and to `www.public.test`: the alias **and** an A record |
| `alias-without-target` | NXDOMAIN with the alias in the answer; `outside` was not asked for the first name |
| `reverse` | A PTR in `1.10` answers; `9.9.168.192.in-addr.arpa` is NXDOMAIN and `outside` never saw it |
| `servfail-fallback` | A name both tunnel resolvers answer with SERVFAIL gets the fallback's answer within 2 s, over TLS |
| `fallback-certificate` | With a certificate for another name the fallback is not used |
| `tunnels-down` | Tunnel addresses blocked: after the health check a new public name answers from the fallback |
| `internet-down` | Everything public blocked: a name asked before still answers after its TTL, at the latest on the second try; internal names answer at once; the address stays announced |
| `groups` | A blocked name and its subdomain are NXDOMAIN with TTL at most 120 from a filtered client, and resolve from a server address |
| `spoofed-subnet` | A filtered client sending `+subnet=10.1.20.5/32` is still blocked |
| `rebinding` | `evil.public.test` with a 10.x answer has no address for the client; the allowed domains keep theirs |
| `lists-on-disk` | List source stopped, Blocky restarted: still blocks |
| `cluster-gone` | `outside`'s BIND stopped and `dns3` rebooted: `app.greyrock.io` answers |
| `transfer` | A record added on `dhcp1` is on both nodes within 5 s; a transfer from a node without a key, or with the other host's, is refused. `greyrock.io` can be taken from `dns3` with `cluster-dns-03`'s key and not without |
| `dhcp1-gone` | `dhcp1` off and both nodes rebooted: internal names answer |
| `no-openbao` | Key files present, `/run/secrets` empty, NetBox and `outside` down, `dhcp1` and both nodes rebooted together: internal names answer and `client` gets a lease |
| `first-boot-waits` | Key files missing: BIND does not start and starts by itself when they appear |
| `no-split-zone` | A node with only the internal zones does not announce; it does once `greyrock.io` has arrived. Losing `greyrock.io` later does not withdraw it |
| `withdraw` | Stopping each of dnsdist, BIND, Blocky and Knot withdraws the /32 from the router within 15 s, and starting it announces it again. A powered-off node is gone within 10 s |
| `reinstall` | `dns3`'s whole `/var/lib/named` deleted: it fetches all zones again, with the serials of `dhcp1` and the cluster |
| `query-log` | A query from `client` reaches a fake VictoriaLogs with client, name, answer, reason and node; stopped for a minute, it arrives late and not twice |

- [ ] Each subtest is written before the part it tests, and seen to fail.
- [ ] `scripts/flake-lint.sh` and `scripts/flake-check.sh` pass. `scripts/flake-vm-tests.sh` runs all; one alone:
  `NIX_KVM=1 scripts/nix-in-container.sh build -L --no-link .#checks.x86_64-linux.dns`.
- [ ] Every row of [Results](#results) that says "VM" is filled in.
- [ ] Docs: `docs/ci.md`, `AGENTS.md`, `docs/dependencies.md` if Renovate has something new to read, a section "DNS nodes" in `docs/servers/README.md`.
- [ ] Merge. No host's system changes: `scripts/flake-diff.sh` shows nothing for any (the NAS has the same FRR file).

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

Two pull requests, home-ops: B with the first install, C right after it without. Model: `github.com/zariel/home-ops`, `k8s/apps/network/bind/{primary,secondary}`
and `external-dns/bind`; read them first.

**Files:** `kubernetes/apps/network/bind/{ks.yaml,primary/,secondary/}`, `kubernetes/apps/network/external-dns/{ks.yaml,bind/,bind-crd/}`,
`kubernetes/apps/network/kustomization.yaml`, `.github/scripts/dns_conflict_check.py`, docs.

- [ ] Addresses. Load balancers `10.1.25.45` and `.46`: free in NetBox, in `kubectl get svc -A`, and in both repositories (used there: .41, .42, .44, .50, .63). On
  2026-12-31 all of these were free in NetBox and among the live Services; look again. Create the two in NetBox. Service
  addresses `10.96.0.53` (primary), `.54` and `.55` (secondaries): not in `kubectl get svc -A`. They are fixed because BIND's lists take addresses, not names.
- [ ] Keys, as in [the plan](../dns-redesign-plan.md#making-a-tsig-key): `kv/cluster/bind-external-dns`, `kv/cluster/bind-external-dns-crd`, `kv/cluster/bind-transfer`,
  `kv/hosts/dns-03/bind-cluster-tsig`. dns-02's and dns-01's come in steps 6 and 8.
- [ ] Kustomizations `bind-primary` (depends on `miroir`), `bind-secondary` (depends on `bind-primary`), `externaldns-bind` and `externaldns-bind-crd` (depend on
  `bind-primary`). Images with plain version tags that Renovate reads. Each key goes in as an ExternalSecret that renders `keys.conf`; Reloader restarts on change.
- [ ] Primary: a Deployment with `Recreate`, a ClusterIP Service `bind-primary` at `10.96.0.53`. Its volume comes from the component
  `kopiur/backup`, as every app's does: `APP: bind-primary`, `KOPIUR_CAPACITY: 1Gi`, the mover's UID and GID those BIND runs as. It is backed up hourly, and a new volume is
  filled from the latest snapshot. Zone file and journal are in the same snapshot, so BIND replays the journal.

  ```
  zone "greyrock.io" {
    type primary; file "/var/lib/bind/zone/greyrock.io.zone";
    masterfile-format text; max-journal-size 10M;
    notify explicit; also-notify { 10.96.0.54 key "cluster-transfer"; 10.96.0.55 key "cluster-transfer"; };
    allow-transfer { key "cluster-transfer"; key "external-dns"; key "external-dns-crd"; };
    update-policy { grant external-dns zonesub ANY; grant external-dns-crd zonesub ANY; };
  };
  ```

  Seed zone: `$TTL 300`, SOA with refresh 15 min, retry 1 min, expire 28 days, negative TTL 60 s; NS `bind-secondary.network.svc.cluster.local.`, outside the zone, so it
  needs no address.
- [ ] The init container of the primary, with the volume and the keys. A restored volume can be up to an hour old, and a server that holds a newer serial would ignore the
  primary until its serial has caught up. So the init container starts from the newest copy it can reach:

  ```sh
  set -eu
  dir=/var/lib/bind TMP=$(mktemp -d) name=greyrock.io.zone
  # RFC 1982: is serial $1 newer than $2?
  newer() { d=$(( ($1 - $2 + 4294967296) % 4294967296 )); [ "$d" -gt 0 ] && [ "$d" -lt 2147483648 ]; }
  serial() { awk '$4 == "SOA" && $7 ~ /^[0-9]+$/ { print $7; exit }' "$1"; }
  # Finish or undo a replacement that was interrupted. zone.new exists only once it is complete.
  rm -rf "$dir/zone.tmp"
  if [ -d "$dir/zone.new" ]; then
    if [ -d "$dir/zone" ]; then rm -rf "$dir/zone.old"; mv "$dir/zone" "$dir/zone.old"; fi
    mv "$dir/zone.new" "$dir/zone"
  fi
  # What the volume has, with its journal. A damaged zone is kept, and is no candidate.
  best=; damaged=; new=
  if [ -d "$dir/zone" ]; then
    j=; [ ! -e "$dir/zone/$name.jnl" ] || j=-j
    if named-compilezone $j -s full -o "$TMP/own" greyrock.io "$dir/zone/$name"; then best=$(serial "$TMP/own"); fi
    [ -n "$best" ] || damaged=1
  fi
  # "address port key-file" per line: both secondaries, and each DNS node from its step on.
  while read -r s port key; do
    dig @"$s" -p "$port" greyrock.io AXFR +onesoa +time=3 +tries=1 -k "$key" > "$TMP/zone" || continue
    named-checkzone greyrock.io "$TMP/zone" || continue
    n=$(serial "$TMP/zone"); [ -n "$n" ] || continue
    if [ -z "$best" ] || newer "$n" "$best"; then best=$n; cp "$TMP/zone" "$TMP/newest"; new=1; fi
  done < "/config/copies"
  if [ -z "$best" ]; then
    if [ -n "$damaged" ] || [ "${FIRST_INSTALL:-no}" != yes ]; then
      echo "no usable zone on the volume and no copy: refusing to start empty"; exit 1
    fi
    cp "/seed/greyrock.io.zone" "$TMP/newest"; new=1
  fi
  [ -n "$new" ] || exit 0
  mkdir "$dir/zone.tmp"; cp "$TMP/newest" "$dir/zone.tmp/$name"; sync
  mv "$dir/zone.tmp" "$dir/zone.new"
  [ ! -d "$dir/zone" ] || { rm -rf "$dir/zone.old"; mv "$dir/zone" "$dir/zone.old"; }
  mv "$dir/zone.new" "$dir/zone"; sync
  ```

  Zone and journal live together in the directory `zone`, so they are replaced as a pair. The previous pair stays in `zone.old`, which is also where a damaged one is found. The logic was tested
  on 2026-12-31 with stand-ins for `dig` and the `named-` tools, 14 cases: restart with a journal, older volume, empty volume, nobody reachable, nothing at all, first install, damaged
  journal with and without a copy, serial wrap both ways, a bad copy, and an interruption at each of three points. With the real tools it has not run: commit it with that test.
- [ ] Secondaries: a StatefulSet of two, `podManagementPolicy: Parallel`, required anti-affinity between them, a PodDisruptionBudget with `minAvailable: 1`,
  `emptyDir`. One Service of type LoadBalancer per pod (selector `statefulset.kubernetes.io/pod-name`), `lbipam.cilium.io/ips`, `externalTrafficPolicy: Local`,
  fixed cluster address. `primaries { 10.96.0.53 key "cluster-transfer"; }`, `allow-notify { key "cluster-transfer"; }`,
  `allow-transfer { key "cluster-transfer"; key "cluster-dns-03"; }`, `also-notify { <dns-03> port 5301 key "cluster-dns-03"; }`. They need no backup: they copy the zone
  again from the primary.
- [ ] A bind-exporter in each pod with a PodMonitor, and a CiliumNetworkPolicy each. Primary: 53 from the secondaries and the two external-dns; the exporter from
  Prometheus. Secondaries: 53 from the primary, the DNS nodes and the cluster; the exporter from Prometheus.
- [ ] external-dns: two HelmReleases on the chart the repository already uses (1.24.0, external-dns 0.24.0).

  | | `external-dns-bind` | `external-dns-bind-crd` |
  |---|---|---|
  | `sources` | `gateway-httproute`, `service` | `crd` |
  | `txtOwnerId` | `main` | `main-crd` |
  | `txtPrefix` | `k8s.main.%{record_type}-` | `k8s.main-crd.%{record_type}-` |
  | `managedRecordTypes` | default | `A`, `AAAA`, `CNAME`, `HTTPS`, `TXT` |
  | Key | `external-dns` | `external-dns-crd` |

  Both: `provider: rfc2136`, `policy: sync`, `domainFilters: [greyrock.io]`, `labelFilter: dns-scope!=external`, `triggerLoopOnEvent: true`, a ServiceMonitor, and
  `--rfc2136-host=bind-primary.network.svc.cluster.local`, `--rfc2136-port=53`, `--rfc2136-zone=greyrock.io`, `--rfc2136-tsig-axfr`,
  `--rfc2136-tsig-secret-alg=hmac-sha256`, `--rfc2136-tsig-keyname=<key>`; the secret only through the variable `EXTERNAL_DNS_RFC2136_TSIG_SECRET`. The flags were
  read in external-dns 0.21's documentation, which does not list HTTPS as a managed type although the design's reference uses it: check both against 0.24. If HTTPS
  is refused, leave it out and look whether any DNSEndpoint has one.
- [ ] `nix-config-source.yaml` and `nix-config-webhook.yaml` stay where they are for now. Step 8 moves them.
- [ ] Pull request B with `FIRST_INSTALL=yes` on the init container. `flux-local` or the repository's own CI passes. Merge.
- [ ] Within ten minutes: `dig @10.1.25.45` and `@10.1.25.46 greyrock.io SOA` have the same serial. The names in the zone (an AXFR from the primary's pod) are those
  of the Technitium zone that carry external-dns's TXT, compared as sets. Neither instance logs an error, and each has only its own records.
- [ ] **A rebuilt cluster** (home-ops `docs/cluster-rebuild.md`): kopiur fills the primary's volume, and the init container then takes a newer copy from a DNS node if there is one.
  Each node allows a transfer of `greyrock.io` with its key `cluster-<host>`, which the primary's init container also gets; its network policy allows the nodes' port 5301. Add
  dns-03 to `/config/copies` in task 6, dns-02 and dns-01 in steps 6 and 8. Write it into `cluster-rebuild.md`.
- [ ] Pull request C removes `FIRST_INSTALL`, at once. After it the primary restarts and the serial does not go back.
- [ ] A first snapshot of `bind-primary` succeeded, and holds the zone file.
- [ ] Restore: after that snapshot, let external-dns add one test name. Take a transfer for comparison. Scale the primary to 0, delete its volume claim, let Flux make a new one,
  scale up. The Restore reports `resolution: Snapshot`; names and serial equal the transfer, the test name included, which came from a secondary. Record.
- [ ] Restore alone: the same with both secondaries at 0. The primary starts from the snapshot, external-dns adds the missing name again, and the secondaries get the zone. Record.
- [ ] A secondary deleted: the other answers all the time (a `dig` loop), and the new pod has the zone within a minute.
- [ ] Docs: `docs/platform.md` ("Gateways and routes": three instances now), `docs/apps.md`, `docs/network/dns-dhcp.md` (a section "BIND in the cluster", the keys'
  records), a runbook entry "Zone `greyrock.io` lost" in `docs/runbooks.md`.

**Rollback:** remove the four Kustomizations. Nothing reads them, and Technitium's external-dns never stopped.

## Task 5: dns-03

nix-config C (the host), then the install, then D (Gatus); home-ops D (router, monitoring targets, docs).

### Before the install

- [ ] The machine is a NUC i7. The owner boots it with any Linux. Read there and write here: model, `ip -br link` (interface, MAC), `lsblk -o NAME,SIZE,MODEL,SERIAL`
  and the disk's `/dev/disk/by-id/` name, `systemd-analyze has-tpm2` and `cat /sys/class/tpm/tpm0/tpm_version_major` (2), UEFI. MAC, serial and address go in NetBox (device, interface, the address step 2 reserved).
- [ ] The key `kv/hosts/dns-03/bind-transfer-tsig`, as in [the plan](../dns-redesign-plan.md#making-a-tsig-key).
- [ ] nix-config C: `nixos/hosts/dns-03/{default,hardware,disko}.nix`, modelled on dns-02's; `flake.nix`.
  - `network.static` with dns-03's address, gateway `10.1.20.1`, `dns = [ "127.0.0.1" ]` and then dns-01 and dns-02.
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

  Serials: bind-exporter has a serial per zone, if its statistics groups include zones; otherwise a small check on dns-03 that asks each server, both DHCP nodes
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
| NXDOMAIN from BIND goes to recursion, SERVFAIL to the fallback, within 2 s | VM; dns-03 | 4 | |
| Seconds until a stale answer comes, and whether the second try gets it | VM | 5 | |
| Aliases get full answers | VM; dns-03 | 4 | |
| Multipath: versions, option, hardware offload | manual, routers | 5 | |
| Everything starts with OpenBao, NetBox, cluster and internet away; the NAS gets its address | VM (`dns`, `nas`) | 5 | |
| A DNS node reinstalled from nothing has all zones again | VM | 6 | |
| Names without the cluster; primary's volume emptied | live | 5 | |

## Record

- [ ] dns-03: address, model, interface, MAC, disk. Router versions.
- [ ] Cluster addresses really used. Every name in the plan's table that changed.
- [ ] The time dns-03 and both external-dns were live: step 4 starts a day later.
- [ ] Blocky's log fields; metric names used in the rules.
