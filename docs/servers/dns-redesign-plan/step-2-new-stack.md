# Step 2: dns-03, the cluster's BIND, and Kea's names

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), all of it. Each task can be its own session. Names, ports and key names are in the plan's
[table](../dns-redesign-plan.md#names-used-in-every-step).

**Result:** dns-03 runs the whole stack and the cluster has its BIND; no client uses either. Kea, the static list and the two new external-dns fill the zones, beside
`dns-sync` and the Technitium external-dns, which carry on.

| Task | Pull requests | After | Can run beside |
|---|---|---|---|
| 1 OpenBao access | home-ops A | step 1 | 2, 3, 4 |
| 2 Kea on its own, and starts without anything | nix-config A | step 1 | 1, 3, 4 |
| 3 The node module and its VM test | nix-config B | 2 (its split of the module) | 1, 4 |
| 4 The NAS on DHCP | nix-config C | 2 live | 3, 5 |
| 5 BIND in the cluster, two external-dns | home-ops B, C | 1 | 3, 4 |
| 6 dns-03 | nix-config D, E; home-ops D | 1, 3, 5 | |
| 7 Kea writes names | nix-config F, G | 6 | 8 |
| 8 Query logs and monitoring | home-ops E | 6 | 7 |
| 9 The rest of the proofs | none | 7, 8 | |

The results of the design's "To prove in step 2" go in the [table at the end](#results). A later step waits for the rows that name it.

---

## Task 1: OpenBao access

One pull request, home-ops. No secret is made here, only who may read which path.

**Files:** `scripts/openbao/host_policies.py`, its test if there is one, `nixos_hosts.yaml`, `roles/approle/dns-03.json`, `policies/external-secrets.hcl`, `README.md`.

- [ ] Choose dns-03's address: NetBox, prefix `10.1.20.0/24`, free, below the pool (`.100`), and no answer to `ping` or in either Kea's leases. Create it in NetBox: status active,
  `dns_name` `dns-03.internal.greyrock.io`, **no** tag `dhcp-reservation`. In NetBox too: `10.1.25.22/32` and AS 64517, both checked free first. One address is enough; dns-03
  has no Kea.
- [ ] `host_policies.py` refuses a path of another host today (`allowed()`), on purpose. Add one explicit exception and nothing general:

  ```python
  # dns-03 checks the TSIG keys that dns-01 and dns-02 sign with, so it reads exactly these of theirs.
  OTHER_HOSTS = {
      "dns-03": {f"hosts/{h}/{k}" for h in ("dns-01", "dns-02") for k in ("kea-ddns-tsig", "bind-transfer-tsig")},
  }
  ```

  `allowed(host, path, where)` accepts a `hosts/` path of another host only when it is in `OTHER_HOSTS.get(host, set())`. Test first: `dns-03` with
  `hosts/dns-01/kea-ddns-tsig` passes; `dns-03` with `hosts/dns-01/kea-sync` and `dns-02` with `hosts/dns-01/kea-ddns-tsig` exit with "may not read".
- [ ] `nixos_hosts.yaml`: `dns-03:` with those four paths. `roles/approle/dns-03.json`: a copy of `dns-02.json` with policy `host-dns-03` and dns-03's address `/32` twice.
  Generate the policy.
- [ ] `external-secrets.hcl`: `read` on `kv/data/hosts/dns-01/bind-cluster-tsig`, and the same for dns-02 and dns-03. External Secrets reads only `kv/cluster/*` and `cluster-push/*` today.
- [ ] `scripts/openbao/host_policies.py --check` and the repository's offline tests pass. Merge.
- [ ] The owner applies it (`apply.py` needs their login): `scripts/openbao/apply.py plan`, then `policies` and `roles`. The plan shows the new policy and role, and changes to
  `external-secrets`, nothing else.

**Rollback:** revert and apply again; nothing reads the paths yet.

## Task 2: Kea on its own, and starting without anything

One pull request, nix-config. dns-01 and dns-02 keep Technitium. It is live on both, so it changes how they start, not what they serve.

**Files:** `nixos/modules/dns/default.nix` split into `options.nix`, `technitium.nix` and `kea.nix`; `nixos/modules/openbao-agent.nix`; both hosts; `scripts/test-openbao-install.sh` or a
subtest of `limine-server` for the agent.

- [ ] Trait `kea`: Kea, `kea-sync`, UDP 67, TCP 8005, the site `<host>-kea-sync`, the failover part of the reboot check. Trait `dns` keeps Technitium, port 53, 53443, the console site and
  the part of the check that asks the peer. `mySystem.dns.*` options stay as they are and serve both. Each host sets both traits. `openbao-unseal.nix`, `netboot.nix` and
  `dns-sync.nix` need no Technitium trait by themselves: assert `mySystem.traits.kea` instead of `dns` where they only want the host's addresses.
  Check: `scripts/flake-diff.sh` shows no package change, and `nix eval` of both hosts' unit names shows none gone.
- [ ] Kea starts from its disk. `kea-dhcp4-server` loses `wants` and `after` on `kea-sync.service` and gets a wait of its own, which passes at once except on a first install:

  ```nix
  systemd.services.kea-dhcp4-server.serviceConfig = {
    ExecStartPre = "${pkgs.bash}/bin/bash -c 'until [ -s ${keaConfig} ]; do sleep 2; done'";
    TimeoutStartSec = "infinity";
  };
  ```

  `kea-sync` loses its `ExecStartPost` and `TimeoutStartSec`. `apply()` already writes the file while Kea is not running.
- [ ] `mySystem.openbaoAgent.waitForServer = true` in `kea.nix` (and, in task 3, `dnsNode`): the wait for `/run/secrets` has no limit.
- [ ] `networking.hosts.${addresses.nasServices} = [ "bao.greyrock.io" ];`, as `wg-home.nix` has it.
- [ ] The agent's install hook restarts a unit only when the file changed. Its staging directory is empty after a boot, so today each boot restarts every reader:

  ```sh
  if [ -e "$path" ] && cmp -s "$staged" "$path"; then exit 0; fi
  ```

  before the `install` and `try-restart` of the existing hook, with that hook's own names. Test first: the hook run twice with one value restarts the unit once; a new value restarts it again.
- [ ] Docs: `docs/servers/README.md` ("Secrets", dns-01, dns-02).
- [ ] Merge. dns-02 deploys first. In its 30 minutes: `kea-ha-check.py` is good on dns-02 and `kea-dhcp4-server` is active. Otherwise stop dns-01 with a revert.
- [ ] After both: `scripts/kea-command.py ha-heartbeat` says `hot-standby` on both, a client renews (`kea-leases4.csv` has a new line).
- [ ] The boot test, at the owner's next reboot of dns-02 or its own at 04:30, not forced: `systemd-analyze critical-chain kea-dhcp4-server.service` does not contain
  `kea-sync.service`. The full test without OpenBao is in the VM (task 3).

**Rollback:** revert.

## Task 3: The node module and its VM test

One pull request, nix-config. No host uses it yet, so nothing live changes. It is the largest piece; build it test first, one subtest at a time.

**Files**

| Create | For |
|---|---|
| `nixos/modules/dns-node/default.nix` | Trait `dnsNode`, the options, firewall, the metrics site, reboot check |
| `dnsdist.nix`, `blocky.nix`, `knot.nix`, `bind.nix`, `announce.nix`, `query-log.nix` in it | One part each |
| `static-records.nix`, `static-records.py` in it; `nixos/dns-static.nix` | The static list and its service |
| `scripts/test-dns-static.py` | Its unit test, called from `nixos/tests/lint.nix` like `test-netbox-sync.py` |
| `nixos/tests/dns.nix`, `nixos/tests/dns.py` | The VM test |

Modify: `nixos/modules/nas/bgp.nix` (move to `nixos/modules/bgp.nix`), `nixos/addresses.nix`, `flake.nix` (check `dns`), `scripts/flake-vm-tests.sh`, `docs/ci.md`, `AGENTS.md` ("Validation").

### 3a. Options

```nix
mySystem.dnsNode = {
  address           # str: the node's own address
  announce          # bool, default false: FRR announces addresses.dnsShared
  clusterServers    # list of str, default addresses.clusterDns: whom greyrock.io is transferred from
  fallback          # list of { address; hostname; tls ? true; }, default Quad9 9.9.9.9 dns.quad9.net and Cloudflare 1.1.1.1 cloudflare-dns.com
  primary = {
    enable          # bool, default false: BIND is primary of the internal zones
    firstInstall    # bool, default false: may start with empty zones
    updaters        # list of host names whose Kea may update, default [ ]
    secondaries     # list of host names that transfer the internal zones, default [ ]
  };
};
```

`addresses.nix` gets `dnsShared = "10.1.25.22"`, `clusterDns`, and `dns-03.address`.

### 3b. dnsdist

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
-- @internalZones@: internal.greyrock.io and every private reverse zone (the list of 3e)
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

Not verified, so the test decides: whether `LuaRule` sees `pool` on a response (if not, test `dr.pool` inside the `LuaResponseAction`, as the 2.1 documentation's example does), whether
one server may be listed twice, and whether `NetmaskGroupRule` takes a table directly.

### 3c. Knot

The helper of step 1 (`mySystem.knot`), with `metricsAddress = cfg.address` and:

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
(its documentation), longer than a client waits, so the first question gets nothing and the repeated one is answered: measure it (3h) and record it.

### 3d. Blocky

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

- `cachePath` keeps the lists on disk, serves them when the source is down, and with `fast` starts from them (Blocky 0.38 documentation, "Downloads"). `/var/lib/blocky` is the module's
  state directory.
- Lists, base `https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/wildcard/`, **not** the `-onlydomains` files of today: `pro.plus.txt`, `tif.txt`, `doh-vpn-proxy-bypass.txt`,
  `native.<vendor>.txt` for amazon, apple, huawei, lgwebos, oppo-realme, roku, samsung, tiktok, vivo, winoffice, xiaomi; guest `nsfw.txt`. Fetched on 2026-12-31: `pro.plus`, `tif`,
  `doh-vpn-proxy-bypass`, `nsfw` and three of the native ones exist; check the rest. Check too that their lines start with `*.`.
- `hagezi/nrd` has `domains/dga7.txt` only (no wildcard file, 2026-12-31), and ShadowWhisperer `Typo` is plain too. Blocky's plain domains do not cover subdomains, so these two
  block less than today. StevenBlack's file is a hosts file and names each host; nothing changes there. Accept that and write it in the docs.
- Blocky's HTTP port can also switch blocking off (`/api/blocking/disable`), so it stays on loopback and only `/metrics` goes out.

### 3e. BIND

`services.bind` with `directory = "/var/lib/named"`, port 5301 on `127.0.0.1` and `cfg.address`, IPv6 off, `networking.resolvconf.useLocalResolver = false`.

```
options:  recursion yes; allow-recursion { 127.0.0.1; }; allow-query { any; }; forwarders { 127.0.0.1 port 5302; }; forward only;
          dnssec-validation no; allow-transfer { none; }; minimal-responses yes; notify explicit;
```

- **Empty zones are declared, not built in.** BIND makes its automatic ones only without a global `forward only` (9.20 manual, "empty zones"), and with `forward first` it would ask the root
  itself when Knot fails. So one Nix list, `privateReverse` = `10`, `16.172` to `31.172` and `168.192` (each `.in-addr.arpa`), gives both an empty primary zone per entry and dnsdist's
  `internalZones`. The more specific `1.10` and `255.255.10` win where they exist.
- Keys: one file per key, `/var/lib/dns-keys/<key name>.conf` (`root:named`, 0440; the directory 0711 from tmpfiles), rendered by the agent with `path` set there, so a reboot uses the
  last one:

  ```nix
  mySystem.openbaoAgent.secrets."tsig-cluster-${host}" = {
    path = "/var/lib/dns-keys/cluster-${host}.conf";
    owner = "root"; group = "named"; mode = "0440"; units = [ "bind.service" ];
    template = ''key "cluster-${host}" { algorithm hmac-sha256; secret "{{ with secret "kv/data/hosts/${host}/bind-cluster-tsig" }}{{ .Data.data.secret }}{{ end }}"; };'';
  };
  ```

  The build runs `named-checkconf -z`, which cannot read them: `preCheckConfig` replaces each `include "…";` in `$target` by a key of the same name with the secret `dGVzdA==`, and each
  primary's zone file by the seed file.
- `greyrock.io`: secondary on every node, `primaries { 10.1.25.45 key "cluster-<host>"; 10.1.25.46 key "cluster-<host>"; }`, `allow-notify { key "cluster-<host>"; }`. The notify
  comes from a cluster node's address, so only the key identifies it.
- The internal zones (`internal.greyrock.io`, `1.10.in-addr.arpa`, `255.255.10.in-addr.arpa`):
  - `primary.enable`: `type primary`, `masterfile-format text`, `max-journal-size 10M`, `also-notify { <secondary> port 5301 key "transfer-<secondary>"; }`,
    `allow-transfer { key "transfer-<secondary>"; }` for each, and

    ```
    update-policy {
      grant local-ddns zonesub ANY;
      grant kea-<updater> zonesub A DHCID;      // in the reverse zones: PTR DHCID
    };
    ```

    Kea ends a removal with "delete everything at this name", after checking that no A or AAAA is left (`nc_remove.cc`, 3.2.1). BIND should allow that when all that is left is of a permitted type;
    subtest `kea-expire` proves it. If it is refused, add `ANY` for Kea only, and rely on the DHCID check; record it.
  - otherwise `type secondary` from dns-03, port 5301, key `transfer-<host>`, `allow-notify` with that key, and `allow-transfer { key "transfer-<host>"; }`, so dns-03 can take the zones back.
- Seed SOA of the internal zones: refresh 15 min, retry 1 min, expire 28 days, negative TTL 60 s, NS `dns-03.internal.greyrock.io.`, TTL 300.
- `bind-zones.service`, primary only, `requiredBy` and `before` `bind.service`, as user `named`. For each internal zone:
  1. The file is there and not empty: done.
  2. `firstInstall`: write the seed file.
  3. Otherwise fetch it from each secondary: `dig @<secondary> -p 5301 <zone> AXFR +onesoa -k /var/lib/dns-keys/transfer-<secondary>.conf`, check it with `named-checkzone`, keep
     the one with the higher serial, remove an old journal, and move it into place. The serial and the DHCID records stay as they were.
  4. None could be had: exit 1. BIND does not start, and the unit tries again every 30 seconds. All zones or none.
- `services.prometheus.exporters.bind` on loopback 9119, statistics channel on `127.0.0.1:8053`.

### 3f. The static list

`nixos/dns-static.nix`: `{ addresses }: { "<name>" = "<address>"; … }`, the 25 names of the design's table without the domain; addresses from `addresses.nix` where they are. Take the others from
NetBox (`dns_name` ending in `.internal.greyrock.io`) and check each against the design's list: 25, none more.

`static-records.py`, on the primary only, as `named`, at start and when the list changes (`restartTriggers`), after `bind.service`:

- `plan(wanted: dict[str, str], applied: dict[str, str], live: dict[str, set[str]]) -> list[str]` returns `nsupdate` lines and is what the unit test covers. `applied` is what this service
  wrote before (`/var/lib/dns-static/applied.json`).
- A wanted name whose A record is not exactly the wanted one: delete A and DHCID, add A (TTL 300), and the same for the PTR if the address is in `10.1.0.0/16` or `10.255.255.0/24`.
- A name in `applied` and not in `wanted`: delete the A and PTR it wrote, and only if they still hold the value it wrote.
- Nothing to do gives an empty list and no serial change.
- It sends them with `nsupdate -k /run/named/session.key` to `127.0.0.1` port 5301 and writes `applied.json` only after `NOERROR`. The session key's path is BIND's default; set `session-keyfile`
  if the module runs it elsewhere.

Unit tests: `test_adds_a_and_ptr`, `test_nothing_to_do_is_empty`, `test_changed_address_replaces_both`, `test_removed_name_goes`, `test_removed_name_with_foreign_value_stays`,
`test_no_ptr_for_tunnel_and_test_net` (`10.254.53.2` and `192.0.2.1`), `test_takes_a_name_kea_holds`.

### 3g. The shared address

- `nixos/modules/bgp.nix`: options `importCheck` (default `false`, as the NAS has it) and `timers` (null or `{ keepalive; hold; }`), giving `bgp network import-check` and
  `timers bgp 3 9`. The NAS's generated FRR file must not change: compare it before and after.
- `announce.nix`, when `cfg.announce`: trait `bgp` with AS 64517, router id `cfg.address`, network `10.1.25.22/32`, import check on, timers 3 and 9, and the NAS's two neighbors.
- `boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1` on every node, also without `announce`: dnsdist binds the address before it exists.
- `dns-shared-address.service`: makes the dummy link `dns-shared` (no `.network` file, so networkd leaves it alone), then loops every 2 seconds. The three questions, each `dig +time=1 +tries=1`:
  `internal.greyrock.io SOA` to dnsdist on `127.0.0.1:53`, which covers dnsdist and BIND; `blocky-check…` to `127.0.0.1:5303`; `knot-check…` to `127.0.0.1:5302`. An answer, not only NOERROR, counts.
  Three failed rounds remove `10.1.25.22/32` from the link, three good ones add it. On stop it is removed.
- It writes `dns_shared_address_announced` (0 or 1) and `dns_shared_address_check{part="bind|blocky|knot"}` to `/run/dns-shared/dns.prom`, with its own `--collector.textfile.directory`, as `reboot.nix` does.

### 3h. The rest

- Firewall: TCP and UDP 53 for everyone; 5301 TCP and UDP from the other nodes and the cluster nodes only; 9153 through `mySystem.monitoring.ports`.
- `mySystem.autoReboot.checks.dns-node`: every other node that has `dnsNode` answers `internal.greyrock.io SOA` and `cloudflare.com A`. Its list is an option; empty for dns-03 until step 5,
  when dns-02 joins.
- `query-log.nix`: `services.vector`, `journaldAccess = true`, source `journald` with `include_units = [ "blocky" ]`, a `remap` that parses Blocky's JSON and drops everything that is not a query, adds
  `node`, and a sink:

  ```nix
  sinks.victorialogs = {
    type = "http"; inputs = [ "queries" ]; compression = "gzip"; healthcheck.enabled = false;
    uri = "https://logs-insert.greyrock.io/insert/jsonline?_stream_fields=node,app&_msg_field=message&_time_field=timestamp";
    encoding.codec = "json"; framing.method = "newline_delimited";
    buffer = { type = "disk"; max_size = 1073741824; when_full = "drop_newest"; };
  };
  ```

  The form is VictoriaLogs' own example. Blocky's field names in the console log are not documented: read them in the VM and write them here. Vector's internal metrics (`internal_metrics` to a
  `prometheus_exporter` on loopback) join the metrics site as `/vector/metrics`; the alert on missing logs needs them.
- The node's own resolver: `127.0.0.1` first, then the other nodes' addresses.

### 3i. The VM test

`nixos/tests/dns.nix`, four machines in the style of `nas.nix`: `dns3` (primary, `updaters` and `secondaries` = `dns2`, `announce`), `dns2` (secondary, and trait `kea` with a small `kea-base.json`),
`outside` (the VPSs' Knot on both tunnel addresses, a plain DNS server as `fallback`, the cluster's BIND with the `named.conf` of task 5, an FRR router as AS 64516, a fake NetBox) and `client` (DHCP).
There is no OpenBao: the test writes the key files, and two subtests check what happens without them. Public names are `*.public.test`, held by `outside`; the nodes' Knot forwards without
validation in the test only, since nothing there is signed.

| Subtest | Asserts |
|---|---|
| `split` | `app.greyrock.io` in BIND answers from BIND; `public.greyrock.io`, only outside, answers; the apex MX comes from outside; `app.greyrock.io TXT` is an empty NOERROR and `outside` never saw it |
| `restart-in-time` | An uncached `public.greyrock.io` answers `dig +time=2 +tries=1` |
| `alias` | From `greyrock.io` to `internal.greyrock.io` and to `www.public.test`: the alias **and** an A record |
| `alias-without-target` | NXDOMAIN with the alias in the answer; `outside` was not asked for the first name |
| `reverse` | A PTR in `1.10` answers; `9.9.168.192.in-addr.arpa` is NXDOMAIN and `outside` never saw it |
| `servfail-fallback` | A name both tunnel resolvers answer with SERVFAIL gets the fallback's answer within 2 s |
| `tunnels-down` | Tunnel addresses blocked: after the health check a new public name answers from the fallback |
| `internet-down` | Everything public blocked: a name asked before still answers after its TTL, at the latest on the second try; internal names answer at once; the address stays announced |
| `groups` | A blocked name and its subdomain are NXDOMAIN with TTL at most 120 from a filtered client, and resolve from a server address |
| `spoofed-subnet` | A filtered client sending `+subnet=10.1.20.5/32` is still blocked |
| `rebinding` | `evil.public.test` with a 10.x answer has no address for the client; the allowed domains keep theirs |
| `lists-on-disk` | List source stopped, Blocky restarted: still blocks |
| `cluster-gone` | `outside`'s BIND stopped and `dns3` rebooted: `app.greyrock.io` answers |
| `transfer` | A record added on the primary is on `dns2` within 5 s; a transfer without a key, or with the other host's, is refused |
| `kea-add`, `kea-renew`, `kea-expire` | A and PTR appear, stay on renewal, and are gone with their DHCID after the lease |
| `kea-conflict` | A client that calls itself `unleashed` gets a lease and no DNS name; the static record is unchanged. The same for a second MAC with a reserved name |
| `kea-lost-update` | BIND stopped during a lease: the next renewal adds the name |
| `kea-reserved` | A reserved device that sends no name gets its NetBox name; its lease is 604800 s and T1 14400 s; an unreserved one 28800 s |
| `static` | All names there with PTRs; a restart does not change the serial |
| `no-openbao` | Key files present, `/run/secrets` empty, NetBox and `outside` down, both nodes rebooted: internal names answer and `client` gets a lease |
| `first-boot-waits` | Key files missing: BIND does not start and starts by itself when they appear |
| `withdraw` | Stopping each of dnsdist, BIND, Blocky and Knot withdraws the /32 from the router within 15 s, and starting it announces it again. A powered-off node is gone within 10 s |
| `reinstall` | `dns3`'s zone files deleted: it comes back with the same serial, names and DHCIDs. With `dns2` off, it does not start; when `dns2` returns, it does |
| `query-log` | A query from `client` reaches a fake VictoriaLogs with client, name, answer, reason and node; stopped for a minute, it arrives late and not twice |

- [ ] Each subtest is written before the part it tests, and seen to fail.
- [ ] `scripts/flake-lint.sh` and `scripts/flake-check.sh` pass. `scripts/flake-vm-tests.sh` runs all; one alone: `NIX_KVM=1 scripts/nix-in-container.sh build -L --no-link .#checks.x86_64-linux.dns`.
- [ ] Every row of [Results](#results) that says "VM" is filled in.
- [ ] Docs: `docs/ci.md`, `AGENTS.md`, `docs/dependencies.md` if Renovate has something new to read, a section "DNS nodes" in `docs/servers/README.md`.
- [ ] Merge. No host's system changes: `scripts/flake-diff.sh` shows nothing for any (the NAS has the same FRR file).

**If a proof fails**, the design says what replaces it. Do that only for the two it names (Knot takes over the split; external-dns writes addresses); for anything else stop and report.

## Task 4: The NAS on DHCP

One pull request, nix-config. **It has to be live before step 3.** The switch cuts the NAS's network for seconds; the owner chooses when to confirm it
(`sudo comin confirmation accept`), and nothing else is merged meanwhile.

**Files:** `nixos/modules/server.nix`, `nixos/hosts/nas/default.nix`, `nixos/tests/nas.nix`, `nas.py`, `docs/servers/nas.md`.

- [ ] Before: NetBox has the reservation `10.1.20.12` with the MAC `9c:6b:00:d2:9d:7d` and `DHCP server dhcp-vlan20`, and both running Keas have it
  (`scripts/kea-command.py config-get`, only that entry). The interface is `enp36s0f0`.
- [ ] `mySystem.network.dhcp = { mtu = null or int; extraAddresses = [ ]; }` for `dhcpInterface`. With `dhcpInterface`, `10-lan` gets `linkConfig.MTUBytes` and `address = extraAddresses`.
  Kea sends no MTU option, so the setting stands; check it.
- [ ] The NAS: `dhcpInterface = "enp36s0f0"; dhcp = { mtu = 9000; extraAddresses = [ "10.1.25.21/32" ]; };` and `network.static` goes. DNS, gateway and NTP come from the lease.
- [ ] VM test: `peer` serves DHCP with that reservation (dnsmasq is enough). Existing subtests pass, and two new ones:
  - `dhcp`: `10.1.20.12/24` and `10.1.25.21/32` are both there, outgoing connections leave from `10.1.20.12` (the unlocker sees that address), the default route is there.
  - `dhcp-late`: the NAS boots with DHCP off. After two minutes DHCP comes on. OpenBao, RustFS, NFS and FRR then all run, without a restart by hand.
- [ ] Not verified: networkd may call the link online as soon as the static /32 is there, before the lease. If `dhcp` or `dhcp-late` shows services failing for it, put the /32 on a dummy link of its
  own and leave the wired interface to DHCP alone.
- [ ] Docs: `docs/servers/nas.md` (network, and that the NAS needs a running Kea after a power cut).
- [ ] Merge; wait until comin on the NAS has built it and waits for confirmation. Ask the owner. They confirm.
- [ ] After it: `ip a` shows both addresses and MTU 9000, `ping -M do -s 8972` to a jumbo host works, Kea has the lease, `bao.greyrock.io` and `s3.greyrock.io/health/ready` answer, NFS mounts in the
  cluster work, both BGP sessions are established, `ntpq`-equivalent `timedatectl timesync-status` shows a server of ours.
- [ ] A renewal has passed (four hours) and nothing changed.

**Rollback:** revert; on the console if the network is gone, choose the previous generation at boot. The address is the same either way, so nothing else has to follow.

## Task 5: BIND in the cluster and the two external-dns

Two pull requests, home-ops: B with the first install, C right after it without. Model: `github.com/zariel/home-ops`, `k8s/apps/network/bind/{primary,secondary}` and `external-dns/bind`;
read them first.

**Files:** `kubernetes/apps/network/bind/{ks.yaml,primary/,secondary/}`, `kubernetes/apps/network/external-dns/{ks.yaml,bind/,bind-crd/}`, `kubernetes/apps/network/kustomization.yaml`,
`.github/scripts/dns_conflict_check.py`, docs.

- [ ] Addresses. Load balancers `10.1.25.45` and `.46`: free in NetBox, in `kubectl get svc -A`, and in both repositories (used there: .41, .42, .44, .50, .63). On 2026-12-31 all of these were free in NetBox and among the live Services; look again. Create the two in NetBox. Service
  addresses `10.96.0.53` (primary), `.54` and `.55` (secondaries): not in `kubectl get svc -A`. They are fixed because BIND's lists take addresses, not names.
- [ ] Keys, as in [the plan](../dns-redesign-plan.md#making-a-tsig-key): `kv/cluster/bind-external-dns`, `kv/cluster/bind-external-dns-crd`, `kv/cluster/bind-transfer`,
  `kv/hosts/dns-03/bind-cluster-tsig`. dns-02's and dns-01's come in steps 5 and 7.
- [ ] Kustomizations `bind-primary` (depends on `miroir`), `bind-secondary` (depends on `bind-primary`), `externaldns-bind` and `externaldns-bind-crd` (depend on `bind-primary`). Images with plain
  version tags that Renovate reads. Each key goes in as an ExternalSecret that renders `keys.conf`; Reloader restarts on change.
- [ ] Primary: a Deployment with `Recreate`, a 1 Gi `miroir-local` volume, a ClusterIP Service `bind-primary` at `10.96.0.53`.

  ```
  zone "greyrock.io" {
    type primary; file "/var/lib/bind/greyrock.io.zone";
    masterfile-format text; max-journal-size 10M;
    notify explicit; also-notify { 10.96.0.54 key "cluster-transfer"; 10.96.0.55 key "cluster-transfer"; };
    allow-transfer { key "cluster-transfer"; key "external-dns"; key "external-dns-crd"; };
    update-policy { grant external-dns zonesub ANY; grant external-dns-crd zonesub ANY; };
  };
  ```

  Seed zone: `$TTL 300`, SOA with refresh 15 min, retry 1 min, expire 28 days, negative TTL 60 s; NS `bind-secondary.network.svc.cluster.local.`, outside the zone, so it needs no address.
- [ ] The init container of the primary, with the volume and the keys:

  ```sh
  set -eu
  zone=/var/lib/bind/greyrock.io.zone
  [ -s "$zone" ] && exit 0
  rm -f "$zone.jnl"
  if [ "${FIRST_INSTALL:-no}" = yes ]; then cp /seed/greyrock.io.zone "$zone"; exit 0; fi
  best=-1
  for s in 10.96.0.54 10.96.0.55; do
    dig @"$s" greyrock.io AXFR +onesoa -k /keys/cluster-transfer.conf > /tmp/zone || continue
    named-checkzone greyrock.io /tmp/zone || continue
    serial=$(awk '$4 == "SOA" { print $7; exit }' /tmp/zone)
    if [ "$serial" -gt "$best" ]; then best=$serial; cp /tmp/zone "$zone.new"; fi
  done
  [ "$best" -ge 0 ] || { echo "no secondary has the zone: refusing to start empty"; exit 1; }
  mv "$zone.new" "$zone"
  ```

- [ ] Secondaries: a StatefulSet of two, `podManagementPolicy: Parallel`, required anti-affinity between them, a PodDisruptionBudget with `minAvailable: 1`, `emptyDir`. One Service of type LoadBalancer
  per pod (selector `statefulset.kubernetes.io/pod-name`), `lbipam.cilium.io/ips`, `externalTrafficPolicy: Local`, fixed cluster address. `primaries { 10.96.0.53 key "cluster-transfer"; }`,
  `allow-notify { key "cluster-transfer"; }`, `allow-transfer { key "cluster-transfer"; key "cluster-dns-03"; }`, `also-notify { <dns-03> port 5301 key "cluster-dns-03"; }`.
  An `emptyDir` survives a restart of the container, not of the pod: with both secondaries new and the primary's volume lost at once, the zone is only on the nodes. The runbook says how to copy it back.
- [ ] A bind-exporter in each pod with a PodMonitor, and a CiliumNetworkPolicy each. Primary: 53 from the secondaries and the two external-dns; the exporter from Prometheus. Secondaries: 53 from the
  primary, the DNS nodes and the cluster; the exporter from Prometheus.
- [ ] external-dns: two HelmReleases on the chart the repository already uses (1.24.0, external-dns 0.24.0).

  | | `external-dns-bind` | `external-dns-bind-crd` |
  |---|---|---|
  | `sources` | `gateway-httproute`, `service` | `crd` |
  | `txtOwnerId` | `main` | `main-crd` |
  | `txtPrefix` | `k8s.main.%{record_type}-` | `k8s.main-crd.%{record_type}-` |
  | `managedRecordTypes` | default | `A`, `AAAA`, `CNAME`, `HTTPS`, `TXT` |
  | Key | `external-dns` | `external-dns-crd` |

  Both: `provider: rfc2136`, `policy: sync`, `domainFilters: [greyrock.io]`, `labelFilter: dns-scope!=external`, `triggerLoopOnEvent: true`, a ServiceMonitor, and
  `--rfc2136-host=bind-primary.network.svc.cluster.local`, `--rfc2136-port=53`, `--rfc2136-zone=greyrock.io`, `--rfc2136-tsig-axfr`, `--rfc2136-tsig-secret-alg=hmac-sha256`,
  `--rfc2136-tsig-keyname=<key>`; the secret only through the variable `EXTERNAL_DNS_RFC2136_TSIG_SECRET`.
  The flags were read in external-dns 0.21's documentation, which does not list HTTPS as a managed type although the design's reference uses it: check both against 0.24. If HTTPS is refused, leave it out
  and look whether any DNSEndpoint has one.
- [ ] `nix-config-source.yaml` and `nix-config-webhook.yaml` stay where they are for now. Step 7 moves them.
- [ ] Pull request B with `FIRST_INSTALL=yes` on the init container. `flux-local` or the repository's own CI passes. Merge.
- [ ] Within ten minutes: `dig @10.1.25.45` and `@10.1.25.46 greyrock.io SOA` have the same serial. The names in the zone (an AXFR from the primary's pod) are those of the Technitium zone that carry
  external-dns's TXT, compared as sets. Neither instance logs an error, and each has only its own records.
- [ ] Pull request C removes `FIRST_INSTALL`, at once. After it the primary restarts and the serial does not go back.
- [ ] Volume emptied: scale the primary to 0, delete its volume claim and let Flux make a new one, scale up. This is a claim made today, holding only what the secondaries hold. The names and the serial
  are as before, compared with a transfer taken before. Record.
- [ ] A secondary deleted: the other answers all the time (a `dig` loop), and the new pod has the zone within a minute.
- [ ] Docs: `docs/platform.md` ("Gateways and routes": three instances now), `docs/apps.md`, `docs/network/dns-dhcp.md` (a section "BIND in the cluster", the keys' records), a runbook entry "Zone
  `greyrock.io` lost" in `docs/runbooks.md`.

**Rollback:** remove the four Kustomizations. Nothing reads them, and Technitium's external-dns never stopped.

## Task 6: dns-03

nix-config D (the host), then the install, then E (without `firstInstall`); home-ops D (router, monitoring targets, docs).

### Before the install

- [ ] The owner names the machine, or boots it with any Linux. Read there and write here: model, `ip -br link` (interface, MAC), `lsblk -o NAME,SIZE,MODEL,SERIAL` and the disk's `/dev/disk/by-id/` name,
  `systemd-analyze has-tpm2`, UEFI. MAC, serial and address go in NetBox (device, interface, the address of task 1).
- [ ] nix-config D: `nixos/hosts/dns-03/{default,hardware,disko}.nix`, modelled on dns-02's; `flake.nix`.
  - `network.static` with dns-03's address, gateway `10.1.20.1`, `dns = [ "127.0.0.1" ]` and then dns-01 and dns-02.
  - Traits `server`, `sshServer`, `comin`, `nodeExporter`, `smartctlExporter`, `openbaoAgent`, `dnsNode`. No `kea`, no `dns`.
  - `dnsNode = { address; primary = { enable = true; firstInstall = true; }; };`. No `updaters` before task 7, no `secondaries` before step 5, no `announce` before step 4.
  - `comin.deployDelay = 2700`: after dns-01 (1800), before the NAS (3600). `autoReboot.schedule = "*-*-02/2 05:30:00"`: an hour after dns-02, on days dns-01 does not reboot.
  - The disk is encrypted from the start: LUKS2 with `tpm2-device=auto` as in dns-02's `disko.nix`. Secure Boot is off for the install and turned on after it
    ([secure-boot.md](../../migration/secure-boot.md)); the TPM is enrolled only after that.
  - In the same pull request: dns-03 in `mySystem.resolver.dnsClients` (which also opens the tunnels' `AllowedIPs` and the firewall on the VPSs) and in their Gatus endpoints. Gatus would alert until dns-03
    is installed: add its endpoint in E instead.
  - Docs: `AGENTS.md` ("eight servers" becomes nine, the list), `docs/servers/README.md` (Hosts, deployment order, install), `docs/README.md`.
- [ ] Router, with the exact change approved by the owner: address list `dns` gets dns-03. That also lets it through `dns to dns servers`. dns-03 to `10.254.53.2` and `.6`: check from the
  rules in home-ops `docs/network/router-baseline.md` that a new connection from VLAN 20 passes, as dns-01's does. Record it there (home-ops D) and in `docs/network/tools/gen_office_gw.py`.
- [ ] CI built dns-03 and the pull request is merged. The VPSs have deployed it: `comin_deployment_info`.

### The install

The owner runs it. The agent writes the block from [Install (step 23)](../README.md#install-step-23), steps 1 and 7, without what dns-01 carried over, and fills in every value. It has:

- [ ] A new `secret_id` for AppRole `dns-03`, both IDs in `kv/admin/approle/dns-03` and in the `--extra-files` tree on tmpfs.
- [ ] A disk passphrase of dns-03's own, `dns-03 - Disk Recovery Key` in the owner's 1Password, given to nixos-anywhere with `--disk-encryption-keys`; recorded in the table of
  [disk-encryption.md](../../migration/disk-encryption.md#what-it-gives).
- [ ] nixos-anywhere for `.#dns-03`. It wipes the disk named above: the agent states its model and serial again when asking.
- [ ] First boot with the passphrase; then Secure Boot and the TPM by the two documents.

### After it

- [ ] `comin_deployment_info` for dns-03 is `done`, no failed unit, `bootctl status` says Secure Boot is on, a reboot needs no passphrase.
- [ ] From the workstation, against dns-03's address: the 25 static names and their PTRs; `bao.greyrock.io` is `10.1.25.21`; `greyrock.io MX` equals public DNS; `cloudflare.com` has `ad` with `+dnssec`;
  `dnssec-failed.org` is SERVFAIL. Note: a SERVFAIL from Knot also goes to Quad9, which validates too.
- [ ] From a VLAN 10 client: a domain of the Pro++ list is NXDOMAIN; from a server it resolves.
- [ ] The zones' serials on dns-03 and `10.1.25.45` are equal for `greyrock.io`.
- [ ] nix-config E: `firstInstall` goes, Gatus on both VPSs gets dns-03. Merge at once. After it dns-03 restarts BIND with the zones it has.
- [ ] NetBox: the tag `dhcp-reservation` comes off `dns-01`, `dns-02`, both Kea addresses and `scrypted-internal`; `bambuddy` waits for the pool in task 7. Kea hands out none of these: both
  hosts log the new count, five lower.
- [ ] home-ops D: scrape targets (`node-exporter`, `smartctl-exporter`, `comin`), the router's record, `docs/network/dns-dhcp.md` (dns-03 and the static list), `docs/overview.md`.

**Rollback:** nobody uses it. Turn it off; the pull requests can stay.

## Task 7: Kea writes names

Two pull requests, nix-config: F with a pilot, G for all. It changes DHCP for the whole house, so F goes in when dns-02's 30 minutes can be watched.

**Files:** `nixos/modules/dns/kea.nix`, `kea-base.json`, `kea-sync.py`, `scripts/test-netbox-sync.py`, dns-03's host.

- [ ] Before: count NetBox's reservations by subnet. In VLAN 1, guest and work the 7-day class would apply too; the design wants it for reserved devices, so note how many there are and go on.
- [ ] Two keys: `kv/hosts/dns-01/kea-ddns-tsig` and `kv/hosts/dns-02/kea-ddns-tsig`. dns-03: `primary.updaters = [ "dns-01" "dns-02" ]`, whose keys it reads to `/var/lib/dns-keys/kea-<host>.conf`.
- [ ] `kea-dhcp-ddns` on both, `services.kea.dhcp-ddns.settings`:

  ```nix
  ip-address = "127.0.0.1"; port = 53001;
  tsig-keys = [ { name = "kea-${host}"; algorithm = "HMAC-SHA256"; secret-file = "/run/credentials/kea-dhcp-ddns-server.service/tsig"; } ];
  forward-ddns.ddns-domains = [ { name = "internal.greyrock.io."; key-name = "kea-${host}"; dns-servers = [ { ip-address = addresses.dns-03.address; port = 5301; } ]; } ];
  reverse-ddns.ddns-domains = [ … the same for "1.10.in-addr.arpa." ];
  ```

  Kea runs as a dynamic user, so the file comes with `LoadCredential = "tsig:/var/lib/dns-keys/kea-ddns"`; the agent writes only the base64 text there. `255.255.10` has no DHCP subnet.
  Whether Kea 3.2 limits where `secret-file` may be is not documented where I looked: the VM test shows it. The exporter `services.prometheus.exporters.kea` needs a control socket of this daemon
  for `update-error` and `update-timeout`; its metrics join the site as `/kea/metrics`. dns-01 and dns-02 have no such site yet: put it in `kea.nix`.
- [ ] `kea-base.json`:
  - global: `"dhcp-ddns": { "enable-updates": true }`, `"ddns-send-updates": false`, `"ddns-update-on-renew": true`, `"ddns-conflict-resolution-mode": "check-with-dhcid"`,
    `"ddns-override-client-update": true`, `"ddns-override-no-update": true`, `"ddns-replace-client-name": "never"`, `"ddns-ttl": 300`. Without `ddns-ttl` a 7-day lease gives a TTL of 56 hours.
  - subnets 10, 20, 50, 60 and 99: `"ddns-send-updates": true`, `"ddns-qualifying-suffix": "internal.greyrock.io"`, `"renew-timer": 14400`. The suffix stands only here: it changes the name sent
    to clients even where no update is sent.
  - a class: `{ "name": "reserved", "test": "member('KNOWN')", "valid-lifetime": 604800 }`. **Without** `only-in-additional-list`: such a class is evaluated after the lease is given and its lifetime has
    no effect (Kea 3.2.1 manual, "Classification Steps" and the note on additional classes). Plain, it is evaluated after the reservation is found and before the lease, and a class's lifetime
    overrides the subnet's.
  - VLAN 10's pool starts at `10.1.10.7`.
- [ ] `kea-sync.py`: `netbox_reservations()` adds `"hostname"`, the `dns_name` without `.internal.greyrock.io`, only if it ends in that. The variable `KEA_HOSTNAMES` (a comma-separated list of such short
  names; unset means all) limits it for the pilot. Tests: `test_hostname_is_the_short_name`, `test_no_hostname_outside_the_zone`, `test_no_hostname_without_dns_name`, `test_pilot_limits_hostnames`.
- [ ] VM subtests `kea-*` of task 3 use this real `kea-base.json`, with only the addresses changed.
- [ ] Pull request F with `KEA_HOSTNAMES` = one Talos worker (`k8s-02` or `k8s-03`, not kerfuffle), one printer or IoT device and one desktop. Merge; check dns-02 before dns-01 follows.
- [ ] The pilot, after each has renewed (up to four hours, or at once with `networkctl renew`, or a reconnect):
  - The worker: `talosctl get hostname` and `kubectl get node` show the name as before, and `talosctl read /etc/resolv.conf` and a new pod's have no search domain `internal.greyrock.io`.
  - The desktop: `hostnamectl` as before.
  - All: A and PTR on dns-03, lease 7 days, next renewal in four hours.
  - If a machine is renamed: stop, and report which. The design allows sending names to DNS only, or making that machine ignore them.
- [ ] Unreserved clients on the five VLANs register the name they send; none on guest, work and VLAN 1. No refused update for a reason other than a conflict: read both daemons' logs and write down the conflicts.
- [ ] Pull request G: without `KEA_HOSTNAMES`. Then `bambuddy` loses its tag in NetBox.
- [ ] Failover, with the owner's yes, in the evening: Kea on dns-01 stopped for ten minutes. dns-02 goes to `partner-down`, a client renews there, its name stays on dns-03, and also after dns-01 is back in `hot-standby`.
- [ ] A lease that ends (a phone with its Wi-Fi off, unreserved): the name goes, once; see what the second Kea's removal of the same lease logs. If it counts as an error, the alert in task 8 must not fire on it.
- [ ] Docs: home-ops `docs/network/dns-dhcp.md` and `docs/network/router-baseline.md` ("DHCP": it registers names now; its line that `kea-sync` uses `config-reload` is wrong, it uses `config-set`), and in
  `docs/runbooks.md`: a name that should be gone (`nsupdate` on dns-03), and replaced hardware (`lease4-del` with `"update-ddns": true` through `scripts/kea-command.py`).

**Rollback:** revert G, then F. `dns-sync` still writes every name to Technitium, so no client notices.

## Task 8: Query logs and monitoring

One pull request, home-ops.

- [ ] The way in: an HTTPRoute `victoria-logs-insert` on `envoy-internal`, host `logs-insert.greyrock.io`, **only** the exact path `/insert/jsonline`, to `victoria-logs` port 9428. A SecurityPolicy on
  that route with `authorization.defaultAction: Deny` and `clientCIDRs` = the three nodes' addresses `/32` (pattern: `crowdsec/app/securitypolicy.yaml`). The network policy
  `victoria-logs-ingress` already admits envoy-internal.
- [ ] Checks: from dns-03 `POST /insert/jsonline` is 200 and `/select/logsql/query` 404; from dns-01's address too; from kerfuffle's, 403. A query from VLAN 10 to dns-03 is in Grafana within a minute with client,
  name, answer, reason and `node`. No other path of `victoria-logs.greyrock.io` opened.
- [ ] The nodes read their copy of `greyrock.io` for that name, so logs flow only while Envoy is up; Vector's buffer covers the rest. Scale `victoria-logs` down for five minutes: the queries arrive afterwards.
- [ ] ScrapeConfigs `dnsdist`, `blocky`, `knot`, `bind`, `vector` and `kea` for the hosts that have them, port 9153, each with its `metricsPath`. `up` is 1 for all.
- [ ] Blackbox: dns-03 in new jobs `dns_node_internal` (`dns-probe.internal.greyrock.io`), `dns_node_greyrock` (a module that asks for `bao.greyrock.io` and expects `10.1.25.21`) and `dns_node_public`. Exclude them from the
  general probe alert, as the present ones are. The present jobs stay as they are until steps 5 to 7.
- [ ] A PrometheusRule `dns.yaml`. Read each metric's exact name from the live endpoint first and write the rule from that; a rule on a name that does not exist never fires.

  | Alert | When | For | Severity |
  |---|---|---|---|
  | `DnsPartDown` | `up` of any of the jobs is 0, or the part's check is 0 | 5m | warning |
  | `DnsNodeDown` | a node fails `dns_node_internal` | 5m | warning |
  | `DnsSharedAddressNotAnnounced` | `dns_shared_address_announced == 0` | 5m | warning |
  | `DnsZoneSerialDiffers` | a zone's serials differ between its servers | 15m | warning |
  | `DnsPublicFallback` | dnsdist answers from a server of order 2 | 10m | warning |
  | `KeaDdnsFailing` | `kea-dhcp-ddns` errors or timeouts rise | 15m | warning |
  | `BlocklistStale` | `blocky_last_list_group_refresh_timestamp_seconds` older than 48 h | 1h | warning |
  | `DnsQueryLogMissing` | dnsdist hands Blocky queries and Vector sends none | 30m | warning |

  Serials: bind-exporter has a serial per zone, if its statistics groups include zones; otherwise a small check on dns-03 that asks each server and writes a textfile metric.
  Not known: whether Blocky's refresh time also advances when a download fails and the copy on disk is used. Test it in the VM; if so, alert on `blocky_failed_downloads_total` as well.
- [ ] Each alert seen firing once: stop the part on dns-03 (the owner, or with their yes), or test the expression with `promtool test rules`. Say beforehand which will reach Pushover.
- [ ] A Grafana dashboard for the nodes, provisioned like the others: queries per node and pool, blocked share, fallback, latency, serials.
- [ ] Docs: `docs/monitoring/{README,alerting}.md`.

## Task 9: The remaining proofs

- [ ] RouterOS. Read the version of office-gw and office-crs309. BGP multipath needs 7.22 (its changelog); the option is `multipath=<number>` on `/routing/bgp/instance` (RouterOS manual, "BGP
  instance", read 2026-12-31). If an upgrade is needed, that is a question for the owner before step 4. Read in the manual whether office-crs309 offloads ECMP routes in hardware and how it spreads UDP, and
  write it below. **ECMP itself cannot be proven here**: with only dns-03 there is one path. Step 5 proves it.
- [ ] The cluster's names without the cluster: scale both secondaries and the primary to 0 for ten minutes. dns-03 answers `bao.greyrock.io` and ten others, also after its BIND restarts. Scale up; serials agree.
- [ ] A restart of dns-03 with OpenBao unreachable: the VM's `no-openbao` is the proof. On the machine, only look: after its next reboot BIND's start is earlier than the agent's first login.

## Results

Fill in each: result, date, and where it was seen. "Blocks" is the step that must not start without it.

| What | Where | Blocks | Result |
|---|---|---|---|
| NXDOMAIN from BIND goes to recursion, SERVFAIL to the fallback, within 2 s | VM; dns-03 | 3 | |
| Seconds until a stale answer comes, and whether the second try gets it | VM | 4 | |
| Aliases get full answers | VM; dns-03 | 3 | |
| Multipath: versions, option, hardware offload | manual, routers | 4 | |
| 7-day lease with a plain class on `KNOWN` | VM; pilot | 3 | |
| Names survive a Kea failover | live | 3 | |
| Everything starts with OpenBao, NetBox, cluster and internet away; the NAS gets its address | VM (`dns`, `nas`) | 4 | |
| Reserved names rename no machine | pilot | task 7 G | |
| dns-03 reinstalled takes its zones back | VM | 5 | |
| Names without the cluster; primary's volume emptied | live | 4 | |
| Kea against the update policy: add, renew, expire, conflict | VM; live | 3 | |

## Record

- [ ] dns-03: address, model, interface, MAC, disk. Router versions.
- [ ] Cluster addresses really used. Every name in the plan's table that changed.
- [ ] The time G was live: step 3 starts a day later.
- [ ] Blocky's log fields; metric names used in the rules; conflicts Kea refused.
