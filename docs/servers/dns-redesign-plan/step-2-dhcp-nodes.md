# Step 2: dhcp-01 and dhcp-02

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "The DHCP nodes", "BIND", "Names", "Starting after a power cut", "Secrets",
"Order" 2. Names, ports and key names are in the plan's [table](../dns-redesign-plan.md#names-used-in-every-step).

**Needs the owner's go** before task 6, [as written there](#the-request). The owner also runs both installs.

**Result:** Kea runs on dhcp-01 and dhcp-02 at the addresses it has today, and writes names into BIND on dhcp-01, with a copy on dhcp-02. dns-01 and dns-02 have
Technitium and no Kea. No client asks the new BIND; `dns-sync` goes on writing every name to Technitium, so nobody notices.

**Start only when** nothing: it can run beside [step 1](step-1-vps-knot.md). Merges of the two do not fall together while task 6 runs.

| Task | Pull requests | After |
|---|---|---|
| 1 Addresses and OpenBao access | home-ops A | |
| 2 Kea on its own, starting without anything | nix-config A | |
| 3 The module of a DHCP node, BIND and the VM test | nix-config B | 2 |
| 4 The two hosts and their install | nix-config C, D; home-ops B | 1, 3 |
| 5 What the move needs | none | 4 |
| 6 Kea moves | nix-config E, F, G, H; home-ops C | 5, the owner's go |
| 7 Kea writes names | nix-config I, J | 6 |
| 8 Kea leaves dns-01 and dns-02 | nix-config K; home-ops D | 7 |

---

## Task 1: Addresses and OpenBao access

One pull request, home-ops. No secret is made here, only who may read which path.

**Files:** `scripts/openbao/host_policies.py`, its test if there is one, `nixos_hosts.yaml`, `roles/approle/{dhcp-01,dhcp-02}.json`, `README.md`.

- [x] Four addresses in NetBox: dhcp-01 `10.1.20.27`, dhcp-02 `10.1.20.28`, dns-03 `10.1.20.34`, util-01 `10.1.20.35`; each with its `dns_name`
  `<host>.internal.greyrock.io`, active (reserved for the two that come later), without the tag `dhcp-reservation`. Before: free in NetBox and below the pool
  (`.100`), no answer to `ping` from the desktops' network or from dns-02, no PTR, not in seven days of either Kea's log. After: all four names resolve through
  Technitium. `10.1.20.29` and `.30` stay as they are until task 6.
- [x] `test_host_policies.py` failed before the change (4 errors) and passes after it. `host_policies.py` refused a path of another host (`allowed()`), on purpose. Add one explicit exception and nothing general:

  ```python
  # Whoever checks a TSIG key reads it: BIND on dhcp-01 those of its secondaries and of dhcp-02's Kea, BIND on dhcp-02 those of the DNS nodes.
  DNS_NODES = {f"hosts/{h}/bind-transfer-tsig" for h in ("dns-01", "dns-02", "dns-03")}
  OTHER_HOSTS = {
      "dhcp-01": DNS_NODES | {"hosts/dhcp-02/bind-transfer-tsig", "hosts/dhcp-02/kea-ddns-tsig"},
      "dhcp-02": DNS_NODES,
  }
  ```

  `allowed(host, path, where)` accepts a `hosts/` path of another host only when it is in `OTHER_HOSTS.get(host, set())`. Test first: `dhcp-01` with
  `hosts/dhcp-02/kea-ddns-tsig` passes; `dhcp-01` with `hosts/dhcp-02/kea-sync`, `dhcp-02` with `hosts/dhcp-01/kea-ddns-tsig` and `dns-01` with
  `hosts/dns-02/bind-transfer-tsig` exit with "may not read".
- [x] `nixos_hosts.yaml`: `dhcp-01:` with its five paths, `dhcp-02:` with its three. Each `roles/approle/<host>.json` is a copy of `dns-02.json` with policy
  `host-<host>` and the host's own address `/32` twice. Every connection leaves from that address, never from the Kea address. Generate the policies.
- [x] `scripts/openbao/host_policies.py --check` and `test_host_policies.py` pass on the merged `main`: [home-ops#118](https://github.com/greyrock-labs/home-ops/pull/118).
- [ ] The owner applies it (`apply.py` needs their login): `scripts/openbao/apply.py plan`, then `policies` and `roles`. The plan shows the two new policies and roles, nothing else.

**Rollback:** revert and apply again; nothing reads the paths yet.

## Task 2: Kea on its own, and starting without anything

One pull request, nix-config A. It is live on dns-01 and dns-02, so it changes how they start, not what they serve.

**Files:** `nixos/modules/dns/default.nix` split: Technitium stays, Kea goes to `nixos/modules/kea/` with `kea-base.json`, `kea-sync.py` and `kea-ha-check.py`;
`nixos/modules/openbao-agent.nix`; both hosts; `scripts/test-netbox-sync.py` (path); `scripts/test-openbao-install.sh` or a subtest of `limine-server` for the agent.

- [x] Trait `kea`: Kea, `kea-sync`, UDP 67, TCP 8005, the site `<host>-kea-sync`, the failover part of the reboot check. Trait `dns` keeps Technitium, port 53,
  53443, the console site and the part of the check that asks the peer. dns-01 and dns-02 set both. The reboot check is two: `dns-peer` (trait `dns`) and `kea-peer` (trait `kea`).

  ```nix
  mySystem.kea = {
    interface     # str
    address       # str: the host's own address
    syncListen    # str, default "127.0.0.1": where kea-sync takes NetBox's webhook, port 8090
    keaAddress    # str: 10.1.20.29 or .30
    serverName    # str: which peer of kea-base.json this server is, "dns-01" or "dns-02"
    active        # bool, default true: has the Kea address and runs Kea
    haSources     # list of str: who may reach port 8005
  };
  ```

- [x] **`serverName` names the slot, not the machine.** `dns-01` is the primary at `10.1.20.29` and `dns-02` the standby at `10.1.20.30`, in `kea-base.json`,
  whichever machine has the address. Kea refuses a heartbeat whose sender it does not know by name (3.2.1, `ha_service.cc`), so with names that differ each server
  takes the other for dead. comin deploys the two at different times, so a renaming would make them differ for a while. Therefore the names stay for good; the
  description of the option `serverName` says so (`kea-sync` reads `kea-base.json` as strict JSON, which has no comments).
- [x] `active = false`: no Kea address, no `kea-dhcp4-server`, no failover check. `kea-sync`, its site and its secret stay, so the configuration on disk is current and can be tested.
  `kea-sync` never listens on the Kea address, which may be absent: on dns-01 and dns-02 on `127.0.0.1`, behind their Caddy as today, on a DHCP node on its own address.
- [x] `haSources` = the own addresses of dns-01, dns-02, dhcp-01 and dhcp-02 and both Kea addresses, from `addresses.nix`, which gets `dhcp-01` and `dhcp-02` with
  `{ address; kea; }`, and `dns-03` and `util-01` with `{ address; }`. A server's connections leave from its own address, so all four are needed before the move.
- [x] Kea starts from its disk. `kea-dhcp4-server` loses `wants` and `after` on `kea-sync.service` and waits by itself for a configuration and for its address,
  since Kea refuses to start when the interface does not have it (`cfg_iface.cc`):

  ```nix
  systemd.services.kea-dhcp4-server = {
    startLimitIntervalSec = 0;
    serviceConfig = {
      # Fails after 90 seconds and is tried again, so a missing address does not hold up a deployment for ever.
      ExecStartPre = "${lib.getExe waitForConfigAndAddress}";
      TimeoutStartSec = 90;
      Restart = lib.mkForce "on-failure";
      RestartSec = 5;
    };
  };
  ```

  The script loops every 2 seconds until the file is not empty and `ip -4 -o addr show dev <interface>` has the address without `tentative`. `kea-sync` loses its
  `ExecStartPost` and `TimeoutStartSec`. `apply()` already writes the file while Kea is not running.
  Proved in a VM test of dns-01 and dns-02 with the real `kea-base.json`: after a power cut, with NetBox and OpenBao away, both reach `hot-standby` and a client
  gets its lease while `kea-sync` is not running; a restart of `kea-sync` leaves Kea's process alone; without its address Kea waits, fails after 90 seconds, tries
  again, and starts when the address is there. That test becomes part of `nixos/tests/dhcp.nix` in task 3.
- [x] `mySystem.openbaoAgent.waitForServer = true`: the wait for `/run/secrets` has no limit, so `multi-user.target` is not reached before OpenBao answers, as on the NAS. `networking.hosts.${addresses.nasServices} = [ "bao.greyrock.io" ];`,
  as `wg-home.nix` has it.
- [x] The agent's install hook (`nixos/modules/openbao-install.sh`) restarts a unit only when the file changed. Its staging directory is empty after a boot, so without this each boot restarts every reader:

  ```sh
  if [ -e "$path" ] && cmp -s "$staged" "$path"; then exit 0; fi
  ```

  before the `install` and `try-restart` of the existing hook, with that hook's own names. An unchanged file still gets its owner and mode.
  `scripts/test-openbao-install.sh` failed before the change ("same value again") and passes after it. On the other hosts nothing changes: their files are all in
  `/run/secrets`, which is empty after a boot too.
- [x] `scripts/flake-diff.sh` shows no package change, `nix eval` of both hosts' unit names shows none gone, and the generated Kea configuration is the same:
  `kea-sync` run against one fake NetBox before and after gives equal files.
- [x] Docs: `docs/servers/README.md` ("Secrets", dns-01, dns-02).
- [x] Merged while both were in `hot-standby` ([#55](https://github.com/greyrock-labs/nix-config/pull/55)). dns-02 deployed first; ten seconds after its Kea started, its journal had `HOT-STANDBY`,
  partner `HOT-STANDBY`, and no unit had failed.
- [x] After both: `hot-standby` on both, dns-01 also ten seconds after its start, and a client renewed there (`DHCP4_LEASE_ALLOC` in its journal, the update in dns-02's).
- [ ] The boot test, at dns-02's next reboot, not forced: `systemd-analyze critical-chain kea-dhcp4-server.service` does not contain `kea-sync.service`. The full test is in the VM.

**Rollback:** revert.

## Task 3: The module of a DHCP node and its VM test

One pull request, nix-config B. No host uses it yet, so nothing live changes. Build it test first, one subtest at a time.

| Create | For |
|---|---|
| `nixos/modules/dhcp-node/default.nix` | Trait `dhcpNode`: sets `kea` and `mySystem.bind`, `kea-dhcp-ddns`, the metrics, the reboot check |
| `nixos/modules/bind/default.nix`, `internal-zones.nix`, `bind-zones.sh` | BIND, also for the DNS nodes of step 3 |
| `nixos/modules/bind/static-records.nix`, `static-records.py`; `nixos/dns-static.nix` | The static list and its service |
| `scripts/test-dns-static.py`, `scripts/compare-kea-leases.py`, `scripts/test-compare-kea-leases.py` | Called from `nixos/tests/lint.nix` like `test-netbox-sync.py` |
| `nixos/modules/kea/ddns.nix` | What `kea-base.json` gets when `ddns` is on; written here, used in task 7 |
| `nixos/tests/dhcp.nix`, `dhcp.py`, `dhcp-names.py`, `dhcp-move.py` | The VM test, in two parts that run side by side |

Modify: `flake.nix` (checks `dhcp` and `dhcp-move`), `scripts/flake-vm-tests.sh`, `docs/ci.md`, `AGENTS.md` ("Validation"), `nixos/modules/server.nix`.

### 3a. Options

```nix
mySystem.bind = {
  enable                  # bool
  address                 # str: the host's own address
  recursion               # bool, default false; the DNS nodes set it in step 3
  internal = {
    role                  # "primary" or "secondary"
    newZones              # list of zones that may start empty when their file is missing, default [ ]; primary only
    primaries             # list of host names it copies the zones from, default [ "dhcp-01" ]; secondary only
    updaters              # list of host names whose Kea may update, default [ ]; primary only
    secondaries           # list of host names that transfer the internal zones from here, default [ ]
  };
};
mySystem.kea.ddns         # bool, default false: Kea sends names (task 7)
mySystem.kea.hostnames    # which reserved devices get their NetBox name: "all", the default, or a list of short names; only with ddns
mySystem.dhcpNode.partner # the other DHCP node
```

### 3b. BIND, the shared part

`services.bind` with `directory = "/var/lib/named"`, port 5301 on `127.0.0.1` and `address`, IPv6 off, `networking.resolvconf.useLocalResolver = false`.

```
options:  recursion no; allow-query { any; }; dnssec-validation no; allow-transfer { none; }; minimal-responses yes; notify explicit;
```

- Firewall: 5301 TCP and UDP from the partner and the three DNS nodes only.
- Keys: one file per key, `/var/lib/dns-keys/<key name>.conf` (`root:named`, 0440; the directory 0711 from tmpfiles), rendered by the agent with `path` set there, so a
  reboot uses the last one:

  ```nix
  mySystem.openbaoAgent.secrets."tsig-transfer-${secondary}" = {
    path = "/var/lib/dns-keys/transfer-${secondary}.conf";
    owner = "root"; group = "named"; mode = "0440"; units = [ "bind.service" ];
    template = ''key "transfer-${secondary}" { algorithm hmac-sha256; secret "{{ with secret "kv/data/hosts/${secondary}/bind-transfer-tsig" }}{{ .Data.data.secret }}{{ end }}"; };'';
  };
  ```

  The build runs `named-checkconf -z`, which cannot read them: `preCheckConfig` replaces each `include "…";` in `$target` by a key of the same name with the secret
  `dGVzdA==`, and each primary's zone file by the seed file.
- `internal.greyrock.io`, `1.10.in-addr.arpa` and `255.255.10.in-addr.arpa` on the primary: `type primary`, `masterfile-format text`, `max-journal-size 10M`,
  `also-notify { <secondary> port 5301 key "transfer-<secondary>"; }`, `allow-transfer { key "transfer-<secondary>"; }` for each, and

  ```
  update-policy {
    grant local-ddns zonesub ANY;
    grant kea-<updater> zonesub A DHCID;      // in the reverse zones: PTR DHCID
  };
  ```

  Kea ends a removal with "delete everything at this name", after checking that no A or AAAA is left (`nc_remove.cc`, 3.2.1). BIND allows that when all that
  is left is of a permitted type (subtest `kea-expire`).
- On dhcp-02: `type secondary` from dhcp-01, port 5301, key `transfer-dhcp-02`, `allow-notify` with that key; `also-notify` and `allow-transfer` for its own
  `secondaries` with their keys, and `allow-transfer` for `transfer-dhcp-02`, so dhcp-01 can take the zones back.
- Seed SOA: refresh 15 min, retry 1 min, expire 28 days, negative TTL 60 s, NS `dhcp-01.internal.greyrock.io.`, TTL 300, and the A record of dhcp-01: `named-checkconf -z`
  refuses a zone whose NS has no address.
- `bind-zones.sh`, primary only, as the first part of `bind.service`'s own `preStart` (`lib.mkBefore`), as user `named`; `bind.service` gets `Restart = "on-failure"`,
  `RestartSec = 30` and `StartLimitIntervalSec = 0`. It is no unit of its own: when a required unit fails, systemd drops BIND's start and does not take it up again. For each internal zone:
  1. The file is there and `named-checkzone -j` reads it and its journal: done. BIND itself would start with a damaged one and answer SERVFAIL.
  2. It is in `newZones`: write the seed file.
  3. Otherwise fetch it from each secondary: `dig @<secondary> -p 5301 <zone> AXFR +onesoa -k /var/lib/dns-keys/transfer-<secondary>.conf`, check it with
     `named-checkzone`, keep the one with the newer serial (RFC 1982: `(a - b) mod 2^32` between 1 and `2^31 - 1`), remove an old journal, and move it into place. The serial and the
     DHCID records stay as they were.
     Whatever was written is flushed to the disk before BIND starts.
  4. None could be had: exit 1, so BIND does not start, and systemd tries the whole start again every 30 seconds. All zones or none.
- `services.prometheus.exporters.bind`, port 9119, statistics channel on `127.0.0.1:8053`. It can only be read. On a DHCP node it listens on the own address, through
  `mySystem.monitoring.ports`; on a DNS node on loopback, where Vector collects it (step 3).

### 3c. The static list

`nixos/dns-static.nix`: `{ addresses }: { "<name>" = "<address>"; … }`, the 28 names of the design's table without the domain; addresses from `addresses.nix` where
they are. Take the others from NetBox (`dns_name` ending in `.internal.greyrock.io`) and check each against the design's list: 28, none more. dns-03 and util-01 are
in it from the start with the addresses of task 1; nothing answers there yet.

`static-records.py`, on the primary only, as `named`, at start, when the list changes and every 15 minutes, after `bind.service`. The timer is there because Kea, when a lease ends, deletes
the PTR of its address without a look at the DHCID (`nc_remove.cc`, 3.2.1), also one that is now static:

- `plan(wanted: dict[str, str], applied: dict[str, list[str]], live: dict[tuple[str, str], set[str]]) -> dict[str, list[str]]` returns `nsupdate` lines **per zone** and is what the unit test
  covers. `live` holds A, PTR and DHCID records, by name and type. `applied` has, for each name, every address this service may have written before (`/var/lib/dns-static/applied.json`).
- A wanted name whose A record is not exactly the wanted one, or has a DHCID (Kea would delete it with the lease): delete A and DHCID, add A (TTL 300).
- **The PTR is compared by itself**, also when the A record is right: if the address is in `10.1.0.0/16` or `10.255.255.0/24` and its PTR is not exactly the name, or has a DHCID, delete PTR and DHCID there and add
  the PTR. When a name has moved, the PTR at the address in `applied` goes, if it still points to this name; also when the new address has no reverse zone here.
- A name in `applied` and not in `wanted`: delete the A and PTR it wrote, and only if they still hold the value it wrote and have no DHCID (then they are Kea's).
- Nothing to do gives an empty plan and no serial change.
- It sends them with `nsupdate -k /run/named/session.key` to `127.0.0.1` port 5301, **one update per zone**, since a DNS update has exactly one zone. Before it sends, it adds the wanted addresses to `applied.json`, and only
  after `NOERROR` from every zone it drops the old ones, so nothing is forgotten that half a run wrote. After a part has failed, the unit fails and tries again; the next run compares with the live records, so what already went through is no
  longer in the plan. The session key's path is BIND's default; set `session-keyfile` if the module runs it elsewhere.

Unit tests: `test_adds_a_and_ptr`, `test_nothing_to_do_is_empty`, `test_changed_address_replaces_both`, `test_removed_name_goes`, `test_removed_name_with_foreign_value_stays`,
`test_right_a_and_missing_ptr`, `test_right_a_and_wrong_ptr`, `test_move_retires_old_ptr`, `test_move_out_of_the_reverse_zones`,
`test_one_update_per_zone`, `test_retry_after_one_zone_failed`, `test_no_ptr_for_tunnel_and_test_net` (`10.254.53.2` and `192.0.2.1`), `test_takes_a_name_kea_holds`.

### 3d. The rest of the node

- The Kea address on a DHCP node gets `DuplicateAddressDetection = "ipv4"`: systemd-networkd then probes before it uses the address, and gives it up on a conflict
  (systemd.network(5), RFC 5227). It is the second guard against two machines with one address; the first is the order of task 6.
  `network.static.probeExtraAddresses`, default false, so no other host's file changes.
- Reboot checks: `kea-ha-check.py` comes with the Kea module, and `bind-peer` asks the partner's BIND for the SOA of each internal zone on port 5301.
- `kea-dhcp-ddns` when `ddns` is on; its settings are in [task 7](#task-7-kea-writes-names). The Kea exporter (`services.prometheus.exporters.kea`, 9547) listens on the own address,
  through `mySystem.monitoring.ports`, while Kea is active. It reads `kea-dhcp4`'s socket only: version 0.7.1 exits when it is given the one of `kea-dhcp-ddns`.
- **No Caddy**, no certificate and no console name. `syncListen` is the own address, and 8090 is open to the three cluster nodes only, since NetBox's requests leave from its
  node's address. The path is `/hook`; anything unsigned gets 403 (`kea-sync.py` does that today). Subtest `webhook`: a signed request from an allowed address starts a sync, an
  unsigned one gets 403, one from another address no connection.

### 3e. `compare-kea-leases.py`

`compare-kea-leases.py A.json B.json`: two answers of `lease4-get-all`. It compares, by address, `hw-address`, `client-id`, `subnet-id`, `hostname`, `state` and the
end of the lease (`cltt` + `valid-lft`), and prints both counts, how many are only in A, only in B, and different, and exits 1 if any are. It prints addresses, no
MAC and no name. A lease renewed between the two reads differs once; the second run shows whether it still does. Tests: one per kind, and `test_equal_is_silent`.

### 3f. The VM test

`nixos/tests/dhcp.nix`, six machines in the style of `nas.nix`: `dns1` and `dns2` (trait `kea` only, slots `dns-01` and `dns-02`), `dhcp1` and `dhcp2` (trait
`dhcpNode`), `services` (a fake NetBox, a DHCP relay for a second network) and `client`. There is no OpenBao: the test writes the key files. It uses the real
`kea-base.json` with only the addresses changed. The rows from `move` to `conflict` are the check `dhcp-move`, the others `dhcp`.

| Subtest | Asserts |
|---|---|
| `move` | The whole of task 6, by switching each machine between two built configurations: after each part `client` keeps its address, both new servers have every lease, and `client` never waits longer than a retry. Every state named in task 6 is seen |
| `move-back` | In the first move from every point in [the table of ways back](#the-way-back), in the second after the address was given up and while the new server copies: the pair is `hot-standby` again with all leases. The one that stays crashes while alone: it comes back by itself. Not tested: the moves backwards after both |
| `release` | After `active = false` and the switch, the address is gone from the interface and does not answer ARP |
| `conflict` | `dhcp2` told to take an address `dns2` still has: it does not use it, Kea does not start, `dns2` is undisturbed. When `dns2` lets go, `dhcp2` takes it by itself |
| `transfer` | A record added on `dhcp1` is on `dhcp2` within 5 s; a transfer without a key, or with one of Kea's, is refused |
| `static` | All names there with PTRs; a restart does not change the serial; a DHCID at a static name goes, and a PTR that went comes back |
| `kea-add`, `kea-renew`, `kea-expire` | A and PTR appear, stay on renewal, and are gone with their DHCID after the lease |
| `kea-conflict` | A client that calls itself `unleashed` gets a lease and no DNS name; the static record is unchanged. The same for a second MAC with a reserved name |
| `kea-lost-update` | BIND stopped during a lease: the next renewal adds the name |
| `kea-reserved` | A reserved device that sends no name gets its NetBox name; its lease is 604800 s and T1 14400 s; an unreserved one 28800 s |
| `failover` | `dhcp1` off: `client` renews at `dhcp2`, its name stays there; `dhcp1` back: `hot-standby`, and the name is there still |
| `no-openbao` | Key files present, `/run/secrets` empty, NetBox down, both DHCP nodes rebooted: BIND answers and `client` gets a lease |
| `first-boot-waits` | Key files missing: BIND does not start and starts by itself when they appear |
| `reinstall` | `dhcp1`'s zone files deleted: it comes back with the same serial, names and DHCIDs. With `dhcp2` off, BIND does not start; when `dhcp2` returns, **BIND** starts within a minute without a command |

- [x] All subtests pass. Not each was seen to fail first: `conflict`, `failover`, `kea-lost-update` and the exporters' were, and each showed a mistake; the others were written with the code.
- [x] The lint, the evaluation of every host and both VM tests pass; CI runs `scripts/flake-lint.sh`, `scripts/flake-check.sh` and `scripts/flake-vm-tests.sh`, which leaves out `dhcp-move`
  since the owner does not want its quarter of an hour in CI. One test alone:
  `NIX_KVM=1 scripts/nix-in-container.sh build -L --no-link .#checks.x86_64-linux.dhcp`.
- [x] Every row of [Results](#results) that says "VM" is filled in.
- [x] Docs: `docs/ci.md`, `AGENTS.md`, a section "DHCP nodes" in `docs/servers/README.md`.
- [x] Merged with this page. No host changes: `config.system.build.toplevel.drvPath` of all 11 is the same as before.

## Task 4: The two hosts and their install

nix-config C (both hosts), the installs, D (after them); home-ops B (targets, documents).

### Read on the machines first

- [ ] The machines are two M720qs; the owner has one and buys two more, one of them for util-01. Tasks 1 to 3 do not
  wait for them; this task does. The owner boots each with any Linux. Read there and write into [Record](#record): model, `ip -br link` (interface, MAC),
  `lsblk -o NAME,SIZE,MODEL,SERIAL` and the disk's `/dev/disk/by-id/` name, UEFI or not, memory (nixos-anywhere's installer needs 1.5 GB), and
  `systemd-analyze has-tpm2` with `cat /sys/class/tpm/tpm0/tpm_version_major`.
- [ ] The TPM version read is `2` on both, as the owner says. If not, stop and tell the owner.
- [ ] MAC, serial and the addresses of task 1 go in NetBox (device, interface). Do not move the Kea addresses yet.

### Secrets

- [ ] TSIG keys, as in [the plan](../dns-redesign-plan.md#making-a-tsig-key): `kv/hosts/dhcp-01/kea-ddns-tsig`, `kv/hosts/dhcp-02/kea-ddns-tsig`,
  `kv/hosts/dhcp-02/bind-transfer-tsig`.
- [ ] For each host, made by the owner:

  | Path | Issuer and name | Used by |
  |---|---|---|
  | `kv/hosts/<host>/kea-sync#netbox_token` | NetBox, `kea-sync <host>`, read-only | `kea-sync` on that host |
  | `kv/hosts/<host>/kea-sync#webhook_secret` | generated; NetBox webhook `kea-sync <host>` | `kea-sync` and that webhook |

  Hand the owner one block with everything filled in. The NetBox webhooks are made now, disabled, with the URL `http://<own address>:8090/hook`, and enabled after the
  install. Check first that NetBox's worker may connect there: its network policy, and the `block-all` egress label if it has one.
- [ ] The records: this repository's `docs/servers/README.md` ("Secrets") and the metadata of each path.

### The hosts

- [ ] nix-config C: `nixos/hosts/{dhcp-01,dhcp-02}/{default,hardware,disko}.nix`, modelled on dns-02's; `flake.nix`.

  | | dhcp-01 | dhcp-02 |
  |---|---|---|
  | `kea.serverName`, `keaAddress` | `dns-01`, `10.1.20.29` | `dns-02`, `10.1.20.30` |
  | `kea.active` | **false** | **false** |
  | `bind.internal` | `primary`, `newZones` = all three, `updaters = [ "dhcp-01" "dhcp-02" ]`, `secondaries = [ "dhcp-02" ]` | `secondary`, no `secondaries` before step 3 |
  | `comin.deployDelay` | 1800, as dns-01 | 0, as dns-02 |
  | `autoReboot.schedule` | `*-*-01/2 05:00:00` | `*-*-02/2 05:00:00` |

  - The two deploy half an hour apart and reboot on different days, and the reboot check asks the partner. dhcp-02 shares its times with dns-02 and dhcp-01 with
    dns-01, so in the hours when Kea is on dns-01 and dhcp-02, that pair is apart too.
  - Traits `server`, `sshServer`, `comin`, `nodeExporter`, `smartctlExporter`, `openbaoAgent`, `dhcpNode`. `network.static` with the own address, gateway `10.1.20.1`,
    `dns` dns-01 and dns-02, the four NTP servers.
  - The disk is encrypted from the start: LUKS2 with `tpm2-device=auto` as in dns-02's `disko.nix`. `boot.secureBoot.enable` comes in D: it needs the machine's keys.
  - Docs: `AGENTS.md` (the count of servers, the list), `docs/servers/README.md` (Hosts, deployment order, install), `docs/README.md`.
- [ ] CI built both. Merge. dns-01 and dns-02 do not change.

### The install

dhcp-01 first, then dhcp-02, which transfers from it. The owner runs it. The agent writes the block from [Install (step 23)](../README.md#install-step-23), steps 1
and 7, without what dns-01 carried over, and fills in every value. For each:

- [ ] A new `secret_id` for AppRole `<host>`, both IDs in `kv/admin/approle/<host>` and in the `--extra-files` tree on tmpfs.
- [ ] A disk passphrase of its own, `<host> - Disk Recovery Key` in the owner's 1Password, given to nixos-anywhere with `--disk-encryption-keys`; recorded in the table of
  [disk-encryption.md](../../migration/disk-encryption.md#what-it-gives).
- [ ] nixos-anywhere for `.#<host>`. It wipes the disk named above: the agent states its model and serial again when asking.
- [ ] First boot with the passphrase. The owner makes the Secure Boot keys ([secure-boot.md](../../migration/secure-boot.md#turning-it-on), step 1).
- [ ] nix-config D, once both run: `boot.secureBoot.enable` on both, and `newZones` gone. Merge as soon as dhcp-02 has the zones. dhcp-01 restarts BIND with the zones it has.
- [ ] Then the rest of that document, one host after the other, and the TPM by [disk-encryption.md](../../migration/disk-encryption.md#4-first-boot-and-the-tpm), with
  `/dev/disk/by-partlabel/` as on dns-02.

### After it

- [ ] `comin_deployment_info` is `done` on both, no failed unit, `bootctl status` says Secure Boot is on, a reboot needs no passphrase.
- [ ] `ip a` on both: only the own address. Nobody but dns-01 and dns-02 answers DHCP: `kea-dhcp4-server` does not exist on the new hosts.
- [ ] On dhcp-01 and dhcp-02, `dig @127.0.0.1 -p 5301`: the 28 static names, with a PTR for each in `10.1.0.0/16` and `10.255.255.0/24`. Equal serials.
- [ ] A changed description on one reservation in NetBox: `kea-sync` logs a sync on all four hosts.
- [ ] home-ops B: targets of both in `node-exporter`, `smartctl-exporter`, `comin`; a new ScrapeConfig `bind`, port 9119;
  `docs/network/dns-dhcp.md` (the hosts and the static list), `docs/overview.md`, `docs/monitoring/`. Kea's own metrics follow after the move, because its target
  would only be down until then.

**Rollback:** nobody uses them. Turn them off; the pull requests can stay.

## Task 5: What the move needs

Nothing here changes anything live.

- [ ] The check `dhcp-move` passes on the `main` of that day. CI does not run it: `NIX_KVM=1 scripts/nix-in-container.sh build -L --no-link .#checks.x86_64-linux.dhcp-move`.
- [ ] The new hosts' Kea configuration. On each pair (dns-02 with dhcp-02, dns-01 with dhcp-01) the two `/var/lib/kea/kea-dhcp4.conf` differ only in the interface's
  name. Compare them on the machines, printing only the paths that differ. `kea-dhcp4 -t` refuses a file whose address the interface does not have, so test a copy
  on tmpfs with the host's own address put in its place.
- [ ] Port 8005: from dhcp-02 a connection to `10.1.20.29:8005` opens, from dhcp-01 to `10.1.20.30:8005` too.
- [ ] Clocks: `timedatectl timesync-status` on all four. Kea stops the pair (`terminated`) at 60 seconds of difference.
- [ ] Both Keas are in `hot-standby` and in touch, and `compare-kea-leases.py` finds dns-01's and dns-02's leases equal, on the second run at the latest.
- [ ] The four pull requests are open, green, reviewed and rebased one on the other: E and G only set `kea.active = false` on one old host, F and H `true` on one new one.
- [ ] Each of the four changes one host only (`scripts/flake-diff.sh`, and the units in CI's diff).
- [ ] A window by day in which nothing else is merged in nix-config, no reservation is changed in NetBox, and step U's change of `next-server` is not under way.
  Renovate merges some updates by itself (`docs/dependencies.md`): look at its open pull requests, and wait for one that would change a DHCP host to be live first.

## Task 6: Kea moves

### What can go wrong, and what follows from it

| Fact (Kea 3.2.1 manual, "High Availability", and `ha_service.cc`) | So |
|---|---|
| After a start **or a `config-set`** a server is `waiting` and serves nobody. With no partner it goes on only after `max-response-delay`, 60 seconds here | While one server is alone, it must not restart nor get a new configuration: no merge, no change of a reservation |
| When a partner vanishes, the primary drops questions until it has noticed, up to 60 seconds; the standby also wants five unanswered clients | The server that stays is told first, with `ha-maintenance-start`. It then serves everybody at once, and its partner goes silent |
| `ha-maintenance-start` goes to the server that **stays**: it becomes `partner-in-maintenance`, the other `in-maintenance`; when that one stops, `partner-down` within about 20 seconds (VM test, 2026-12-31) | The command goes to dns-01 in the first move and to dhcp-02 in the second |
| `in-maintenance` never ends by itself | If the move does not go on: `ha-maintenance-cancel` on the server that stays |
| A new server is `waiting`, `syncing`, `ready`, then `hot-standby`. While it copies, the partner's DHCP pauses for at most 60 seconds | One short pause in each move; clients retry |
| comin deploys the hosts at different times | Letting go and taking are two pull requests. The second is merged only when the address was seen to be gone |

### The request

> Kea moves from dns-02 to dhcp-02 and then from dns-01 to dhcp-01, one at a time, on *day and time*. In each move one server serves the house alone: about ten
> minutes in the first, more than an hour in the second without your `comin confirmation accept`. If that one fails in this time, there is no DHCP until it is back:
> new devices get nothing, and a device that has an address keeps it only until its lease ends. Devices renew at half the lease, so one that did has at least four hours left, on
> guest two, on VLAN 1 five minutes; one that missed its renewals, such as a laptop that slept, can lose it at once. While the leases are copied, new
> devices may wait up to a minute. In the window: nothing else is merged, no reservation is changed in NetBox, neither old nor new server is restarted. No alert is
> expected. You run the commands with `sudo`, or say that the agent may. Every point has a way back.

- [ ] The owner's go, with date and time.

### First move: `10.1.20.30`, dns-02 to dhcp-02

The standby goes first: it serves nobody in the normal state. Commands go through `scripts/kea-command.py`.

- [ ] 1. `status-get` on both: `hot-standby`, in touch. Copy dns-02's leases to tmpfs.
- [ ] 2. On **dns-01**: `ha-maintenance-start`. `status-get`: dns-01 `partner-in-maintenance`, dns-02 `in-maintenance`. A client renews.
- [ ] 3. Merge E. dns-02 deploys at once: Kea stops, the address goes. **Wait until dns-01 is `partner-down`.** If the address is on a new server before that, both stay in
  maintenance (seen in the VM test); `ha-maintenance-cancel` on dns-01 ends it, and both go to `hot-standby`. The same holds for [each way back](#the-way-back).
- [ ] 4. **The address is gone:** `ip -4 a` on dns-02 does not have `10.1.20.30`, and from another host on VLAN 20 `arping -c 3 10.1.20.30` gets no answer. If
  dns-02 still has it, the owner removes it with `ip addr del`. Do not go on before.
- [ ] 5. Merge F. dhcp-02 deploys at once: it probes and takes the address, and Kea starts as `dns-02`. If somebody still had the address, systemd-networkd goes on
  probing and takes it when it is free; no command is needed.
- [ ] 6. dhcp-02 goes `waiting`, `syncing`, `ready`; then **both `hot-standby` and in touch**, on both servers' `status-get`. More than five minutes in one state is
  a fault: read both logs, and go back.
- [ ] 7. **All leases arrived:** `compare-kea-leases.py` on `lease4-get-all` of dns-01 and dhcp-02: equal counts, nothing only on one side; repeated, no address
  differs twice. The count is not below that of step 1 but for leases that ended. The files stay on tmpfs and are deleted.
- [ ] 8. The router's and office-crs309's ARP entries for `10.1.20.30` show dhcp-02's MAC. NetBox is not changed yet: both Keas would take a new configuration from it.

**Before the second move**, all of it:

- [ ] A renewal period has passed, four hours, with `hot-standby` all the time (both logs).
- [ ] New leases and renewals given by dns-01 are on dhcp-02: the comparison again.
- [ ] dhcp-02 has not restarted, and no deployment is waiting on any of the four hosts.

### Second move: `10.1.20.29`, dns-01 to dhcp-01

- [ ] 1. As above, with dns-01's leases. A renewal by unicast works too: `networkctl renew` on a server of VLAN 20.
- [ ] 2. On **dhcp-02**: `ha-maintenance-start`. dhcp-02 `partner-in-maintenance`, dns-01 `in-maintenance`. A client gets a **new** lease from dhcp-02, through the
  router's relay and through office-crs309's (VLAN 10). This is the first time it serves alone, and the last point from which `ha-maintenance-cancel` undoes
  everything.
- [ ] 3. Merge G. dns-01 waits 30 minutes; the owner may end that with `sudo comin confirmation accept`. Kea stops; dhcp-02 is `partner-down`.
- [ ] 4. The address is gone from dns-01, by both checks.
- [ ] 5. Merge H. dhcp-01 waits its 30 minutes or for the owner; then it takes the address and Kea starts as `dns-01`, the primary.
- [ ] 6. Both `hot-standby` and in touch.
- [ ] 7. All leases arrived: dhcp-02 against dhcp-01.
- [ ] 8. ARP entries as above, for `10.1.20.29` and dhcp-01.
- [ ] The day after: `hot-standby` in both logs throughout; no client lost its address (NetBox's reservations against the leases); a phone, a new device and one on guest
  got leases. The window is over; merges and NetBox are free again.

### After both

- [ ] NetBox: `10.1.20.30` loses the tag `dhcp-reservation` and moves to dhcp-02's interface; then `10.1.20.29` the same, to dhcp-01's. Each gives both Keas a new
  configuration: wait for `hot-standby` in between.
- [ ] home-ops C: a ScrapeConfig `kea`, port 9547, and a new PrometheusRule `dns.yaml`. Read each metric's exact name from the live endpoint first; a rule on a name
  that does not exist never fires. Nothing watches Kea today.

  | Alert | When | For | Severity |
  |---|---|---|---|
  | `KeaDown` | `up{job="kea"} == 0`, or the exporter reports no answer from Kea | 5m | critical |
  | `KeaDdnsFailing` | `kea-dhcp-ddns` errors or timeouts rise; the exporter cannot read that daemon (task 7), so write this rule there, on another source | 15m | warning |
- [ ] The dashboard **DHCP** (the owner asked for dashboards on 2026-12-31), in the same pull request: state of both servers and whether they are in touch, leases and free addresses per network, requests and answers
  by type, declined addresses. Failed name registrations join it with task 7. What Kea's exporter does not offer, such as the pair's state, is left out and written in the record,
  not guessed. Provisioned as the others are, see [step 3](step-3-new-stack.md#dashboards).

### The way back

At every point one server has all leases and serves. It is the one that must not restart.

| Where | Who serves | Back |
|---|---|---|
| After 2 | the one that stays | `ha-maintenance-cancel` on it; both return to `hot-standby` |
| After 3 or 4 | the one that stays, alone | **Once it is `partner-down`**, revert E (or G). If both hang in maintenance: `ha-maintenance-cancel` on the one that stays. The old host takes the address again, copies the leases and both are `hot-standby` |
| After 5, not `hot-standby` | the one that stays, alone or with a partner that copies | Revert F (or H) first, see that the address is **gone from the new host** by both checks and that the one that stays is `partner-down`, then revert E (or G). Never both reverts in one merge |
| After 7 | both | Not needed. If the new host must go: from 2, in the other direction |
| The one that stays fails while alone | nobody | Get it up first: it starts by itself and serves 60 seconds later. If it cannot, put the other on its feet, by the revert or by taking the address, whichever is nearer. It serves after 60 seconds. Leases are not recovered: they are all static (the owner, 2026-12-31), so each device gets its address from its reservation |
| After both moves | dhcp-01, dhcp-02 | The same moves backwards; possible until task 8 |

## Task 7: Kea writes names

Two pull requests, nix-config: I with a pilot, J for all. They change DHCP for the whole house, so I goes in when dhcp-02's 30 minutes can be watched, and both Keas are
in `hot-standby`.

**Files:** `nixos/modules/kea/`, `kea-base.json`, `kea-sync.py`, `scripts/test-netbox-sync.py`, both hosts.

- [ ] Subtests `reinstall` and `kea-*` are good.
- [ ] Before: count NetBox's reservations by subnet. In VLAN 1, guest and work the 7-day class would apply too; the design wants it for reserved devices, so note
  how many there are and go on.
- [ ] `ddns = true` on both. What it sets is written and tested since task 3 (`nixos/modules/kea/{default,ddns}.nix`), `services.kea.dhcp-ddns.settings`:

  ```nix
  ip-address = "127.0.0.1"; port = 53001;
  tsig-keys = [ { name = "kea-${host}"; algorithm = "HMAC-SHA256"; secret-file = "/run/credentials/kea-dhcp-ddns-server.service/tsig"; } ];
  forward-ddns.ddns-domains = [ { name = "internal.greyrock.io."; key-name = "kea-${host}"; dns-servers = [ { ip-address = addresses.dhcp-01.address; port = 5301; } ]; } ];
  reverse-ddns.ddns-domains = [ … the same for "1.10.in-addr.arpa." ];
  ```

  Kea runs as a dynamic user, so the file comes with `LoadCredential = "tsig:/var/lib/dns-keys/kea-ddns"`; the agent writes only the base64 text there. `255.255.10`
  has no DHCP subnet. The Kea exporter cannot read this daemon, so `update-error` and `update-timeout` have no metric: `KeaDdnsFailing` of task 6 needs another source, such as
  the daemon's log.
- [ ] What `ddns.nix` adds to `kea-base.json`, which stays as it is:
  - global: `"dhcp-ddns": { "enable-updates": true }`, `"ddns-send-updates": false`, `"ddns-update-on-renew": true`, `"cache-threshold": 0.0`, `"ddns-conflict-resolution-mode": "check-with-dhcid"`,
    `"ddns-override-client-update": true`, `"ddns-override-no-update": true`, `"ddns-replace-client-name": "never"`, `"ddns-ttl": 300`. Without `ddns-ttl` a 7-day lease
    gives a TTL of 56 hours. With the default lease cache (0.25 since Kea 3.0) a renewal in the first quarter of a lease sends no update: 42 hours for a reserved device.
  - subnets 10, 20, 50, 60 and 99: `"ddns-send-updates": true`, `"ddns-qualifying-suffix": "internal.greyrock.io"`, `"renew-timer": 14400`. The suffix stands only
    here: it changes the name sent to clients even where no update is sent.
  - a class: `{ "name": "reserved", "test": "member('KNOWN')", "valid-lifetime": 604800 }`. **Without** `only-in-additional-list`: such a class is evaluated after
    the lease is given and its lifetime has no effect (Kea 3.2.1 manual, "Classification Steps" and the note on additional classes). Plain, it is evaluated after
    the reservation is found and before the lease, and a class's lifetime overrides the subnet's.
  - VLAN 10's pool starts at `10.1.10.7`.
- [x] `kea-sync.py`, already merged with task 2 and switched off there: `netbox_reservations()` adds `"hostname"`, the `dns_name` without `.internal.greyrock.io`, only if it ends in that. The variable
  `KEA_HOSTNAMES` decides for which: unset for none, `all`, or a comma-separated list of such short names. Tests: `test_hostname_is_the_short_name`,
  `test_no_hostname_unless_wanted`, `test_no_hostname_outside_the_zone`, `test_no_hostname_without_dns_name`, `test_pilot_limits_hostnames`.
- [ ] Pull request I with `ddns = true` and `hostnames` (it sets `KEA_HOSTNAMES`) = one Talos worker (`k8s-02` or `k8s-03`, not k8s-01), one printer or IoT device and one desktop. Merge; check dhcp-02
  before dhcp-01 follows.
- [ ] The pilot, after each has renewed (up to four hours, or at once with `networkctl renew`, or a reconnect):
  - The worker: `talosctl get hostname` and `kubectl get node` show the name as before, and `talosctl read /etc/resolv.conf` and a new pod's have no search domain
    `internal.greyrock.io`.
  - The desktop: `hostnamectl` as before.
  - All: A and PTR in BIND on dhcp-01 and dhcp-02, lease 7 days, next renewal in four hours.
  - If a machine is renamed: stop, and report which. The design allows sending names to DNS only, or making that machine ignore them.
- [ ] Unreserved clients on the five VLANs register the name they send (a whole name in another domain is not registered; no zone here is for it); none on guest, work and VLAN 1. No refused update for a reason other than a conflict: read
  both daemons' logs and write down the conflicts.
- [ ] Pull request J: `hostnames` goes, so it is `all`.
- [ ] NetBox: the tag `dhcp-reservation` comes off `dns-01`, `dns-02`, `scrypted-internal` and `bambuddy`. Kea hands out none of these: both hosts log the new count, four lower.
- [ ] Failover, with the owner's yes, in the evening: Kea on dhcp-01 stopped for ten minutes. dhcp-02 goes to `partner-down`, a client renews there, its name stays,
  and also after dhcp-01 is back in `hot-standby`.
- [ ] A lease that ends (a phone with its Wi-Fi off, unreserved): the name goes, once; see what the second Kea's removal of the same lease logs. If it counts as an
  error, `KeaDdnsFailing` must not fire on it.
- [ ] Docs: home-ops `docs/network/dns-dhcp.md` and `docs/network/router-baseline.md` ("DHCP": it registers names now; its line that `kea-sync` uses `config-reload`
  is wrong, it uses `config-set`), and in `docs/runbooks.md`: a name that should be gone (`nsupdate` on dhcp-01), and replaced hardware (`lease4-del` with
  `"update-ddns": true` through `scripts/kea-command.py`).

**Rollback:** revert J, then I. `dns-sync` still writes every name to Technitium, so no client notices.

## Task 8: Kea leaves dns-01 and dns-02

When both moves are a week old, and before step 6. [Step 3](step-3-new-stack.md) does not wait for it: it starts after task 7. After it, going back to the old hosts means a revert and new secrets.

- [ ] nix-config K: the check `dhcp-move` goes (`flake.nix`, `nixos/tests/dhcp-move.py`, `docs/ci.md`); trait `kea` off on dns-01 and dns-02; `mySystem.kea` of both and `addresses.dns-0x.kea` go; `haSources` is the two DHCP
  nodes' addresses; `dns-01-kea-sync` and `dns-02-kea-sync` leave the DNSEndpoint. Trait `dns` keeps its own reboot check, which asks the other Technitium.
  Technitium and the unlocker do not restart: read CI's diff. On dhcp-01 and dhcp-02 only the firewall changes.
- [ ] Merge. DNS from both, `hot-standby` as before, no failed unit.
- [ ] The secrets, now without a reader: in NetBox the webhooks `kea-sync dns-01` and `kea-sync dns-02`, out of the event rule too, and the tokens of those names
  (the owner, or the agent at their word). Then soft-delete `kv/hosts/dns-01/kea-sync` and `kv/hosts/dns-02/kea-sync`. An hour later both agents are quiet, and a
  changed description reaches dhcp-01 and dhcp-02.
- [ ] The owner removes `/var/lib/private/kea` on dns-01 and dns-02: old leases and the reservations' MACs.
- [ ] The Caddy credentials of dns-01 and dns-02 stay: the Technitium consoles and `dns-sync` use them until steps 8 and 6.
- [ ] home-ops D: `docs/network/{dns-dhcp,netbox,router-baseline}.md`, `docs/overview.md`, the comments in `docs/network/tools/gen_*.py`. `git grep -n -i kea` in
  both repositories: nothing still says that it runs on dns-01 or dns-02, but for the two slot names, with their explanation.

## Results

Fill in each: result, date, and where it was seen. "Blocks" is what must not start without it.

| What | Where | Blocks | Result |
|---|---|---|---|
| networkd removes the released address; probes the new one | VM | task 6 | Yes, both; while another machine has the address it goes on probing, and takes it when it is free; 2026-12-31, check `dhcp-move`, `release`, `conflict` |
| Kea's move and every way back | VM | task 6 | Both moves, all leases on the new servers; back from every point of the first move in the second after the address was given up and while dhcp-01 copies; 2026-12-31, check `dhcp-move`. Not tested: the moves backwards after both |
| Every lease arrived; no client lost its address | live | second move; task 7 | |
| dhcp-01 reinstalled takes its zones back | VM | task 7 | Yes, same serials, names and DHCIDs; without dhcp-02 BIND waits. 2026-12-31, check `dhcp`, `reinstall`. It also showed that the zone files must be flushed to the disk: a crash seconds later left them empty |
| Kea against the update policy: add, renew, expire, conflict | VM; live | task 7; step 3 | VM: all four work with `A DHCID` and `PTR DHCID`, no `ANY` needed; 2026-12-31, check `dhcp`, `kea-*`. Live: open |
| 7-day lease with a plain class on `KNOWN` | VM; pilot | task 7 J | VM: 604800 s, T1 14400 s; 2026-12-31, check `dhcp`, `kea-reserved`. Pilot: open |
| Reserved names rename no machine | pilot | task 7 J | |
| Names survive a Kea failover | live | step 3 | |
| Both DHCP nodes start with OpenBao and NetBox away | VM | task 6 | Yes, after a power cut of both, from their disks; 2026-12-31, check `dhcp`, `no-openbao` |

## Record

- [ ] dhcp-01, dhcp-02: address, model, interface, MAC, disk, TPM. The addresses reserved for dns-03 and util-01.
- [ ] Times of both moves; how long one server was alone; counts of leases before and after.
- [ ] The time J was live: step 4 starts at least a day later. Conflicts Kea refused.
- [ ] Every name in the plan's table that changed.
