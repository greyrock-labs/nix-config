# What is built: the record

Everything finished on 2026-12-31, as it was written then: what was done, with the command and result that proved it. It is history, for whoever changes or repairs these parts. What is open is in the [plan](../dns-redesign-plan.md), and nothing here is a task.

**It was written for an earlier plan.** What has changed since:

| In here | Now |
|---|---|
| dhcp-01 and dhcp-02, a pair of Keas | One Kea on the gateway |
| dns-01, dns-02, dns-03 as DNS nodes; util-01 | ns-01, ns-02, ns-03; no util-01 |
| Each node copies `greyrock.io` | The nodes ask the cluster's BIND at `10.1.25.45` |
| Secrets in OpenBao for these machines | sops |
| "step 1" | Done: the first part below |
| "step 2", tasks 4 / 5 / 6 / 7 | [Step 2, task 1](step-02-adapt.md) / [step 4](step-04-dhcp.md), tasks 1 / 2 / 5 |
| "step 3", tasks 3 / 5 / 6 / 7 | [Step 5](step-05-ns-01.md), tasks 1 / 2 / 3 / 4 |
| "steps 4, 5, 6, 7, 8, 9" | Steps 6, 7, 8, 9, 10, 11 |

One thing is still to be looked at, without a hurry: at dns-02's next reboot, whether Kea starts without `kea-sync` (the one open box below). It lapses when Kea stops there, in step 4, task 1.

## The VPSs run Knot

**Result:** resolver-01 and resolver-02 answer home's queries with Knot Resolver, recursing from the root. Today's Technitium at home uses them unchanged.

**Interfaces**

- Consumes: `mySystem.wgHome.address` (`10.254.53.2`, `10.254.53.6`), `mySystem.resolver.dnsClients`.
- Produces: `nixos/modules/knot-resolver.nix` (trait-free helper used by step 3 too); the answer `192.0.2.53` for every name below
  `upstream-check.internal.greyrock.io`; metrics at `http://<tunnel address>:9153/knot/metrics`.

**Not here:** ns-01 joins the clients, tunnels and Gatus in step 3. The shared address joins in step 5. The gateway never asks the VPSs.

### Task 1: Knot on resolver-02

One pull request, nix-config. resolver-01 keeps Technitium, so home always has a resolver that did not change.

**Files:** create `nixos/modules/knot-resolver.nix`; modify `nixos/modules/resolver.nix`, `nixos/modules/default.nix`,
`nixos/hosts/resolver-02/default.nix`.

- [x] `nixos/modules/resolver.nix`: option `mySystem.resolver.knot = lib.mkEnableOption "Knot Resolver instead of Technitium"`. Everything that is Technitium's (service,
  `technitium-settings`, the site `${host}`, the secret `technitium-admin`) goes under `lib.mkIf (!cfg.knot)`; Gatus, `status-${host}`, the firewall and the tunnel stay.
  2026-12-31: `nix eval` of resolver-01's `toplevel.drvPath` is the same before and after (`60vhbs0r…`); resolver-02's agent secrets no longer have `technitium-admin`.
- [x] `nixos/modules/knot-resolver.nix`: what both kinds of host share.

  ```nix
  options.mySystem.knot = {
    enable = lib.mkEnableOption "Knot Resolver";
    settings = lib.mkOption { type = lib.types.attrs; default = { }; };
  };
  config = lib.mkIf cfg.enable {
    services.knot-resolver = {
      enable = true;
      settings = lib.recursiveUpdate {
        management.interface = "127.0.0.1@8453";
        monitoring.metrics = "always";
        logging.level = "notice";
      } cfg.settings;
    };
    # The unit has no Restart=. Its supervisord restarts the manager and the workers, but nothing restarts supervisord.
    systemd.services.knot-resolver.serviceConfig = { Restart = "always"; RestartSec = "2s"; };
    # The module would make Knot the host's own resolver.
    networking.resolvconf.useLocalResolver = false;
  };
  ```

  Differs from the first plan: `Restart`. nixpkgs' unit has none (read in 6.5.1's `knot-resolver.service`). In a VM, Knot answered again within 6 seconds of a `SIGKILL` of
  its main process.

- [x] Metrics, in `resolver.nix`: Knot's management API can also change its configuration, so only its metrics leave the host, through the Caddy that serves the status page:

  ```nix
  services.caddy.virtualHosts."http://:9153".extraConfig = ''
    bind ${address}
    handle /knot/metrics {
      rewrite * /metrics/prometheus
      reverse_proxy 127.0.0.1:8453
    }
    handle {
      abort
    }
  '';
  mySystem.monitoring.ports = [ 9153 ];
  ```

  The home nodes have no Caddy and do this otherwise (steps 2 and 3).

  Differs from the first plan: the site had the address as its name. Caddy then answers a request by host name, such as Prometheus's, with an empty 200.

  2026-12-31, the VM test `knot` (`nixos/tests/knot.nix`: resolver-02's own Knot settings and this site): `/knot/metrics` gives `resolver_request_total` and the rest, by address and by host name; `/`, `/v1/config` and
  `/knot/metrics/../../v1/config` are cut off; port 8453 refuses from outside.
- [x] The resolver's settings, in `resolver.nix` under `lib.mkIf cfg.knot`:

  ```nix
  mySystem.knot = {
    enable = true;
    settings = {
      workers = 2;                    # both VPSs have 2 vCPU
      network = {
        do-ipv6 = false;              # no global IPv6 address
        listen = [ { interface = address; port = 53; freebind = true; } ];
      };
      cache.size-max = "200M";
      views = [
        { subnets = [ "0.0.0.0/0" "::/0" ]; answer = "refused"; }
        { subnets = cfg.dnsClients; answer = "allow"; }
      ];
      local-data.rules = [
        { name = "upstream-check.internal.greyrock.io"; subtree = "redirect"; address = "192.0.2.53"; ttl = "5s"; }
      ];
    };
  };
  ```

  Validation, QNAME minimization and "no client subnet, no query log" are Knot's defaults (6.5.1 documentation: `options.minimize` is true, `dnssec` is on); do not set
  them, and check them below. `subnets` takes addresses without a prefix length (documentation, "Views").

  2026-12-31: `kresctl validate` passes in the build of `knot-resolver.yaml`. In the same VM a query from `10.1.20.23` gets `192.0.2.53` over UDP and TCP, one from
  `10.1.10.9` gets REFUSED, so the narrower view wins; `systemctl reload` works; memory 155 MB when idle.
- [x] `nixos/hosts/resolver-02/default.nix`: `resolver.knot = true;`.
- [x] Local: `scripts/flake-lint.sh` and `scripts/flake-check.sh` pass (the module validates Knot's settings at build; CI does that part).
  2026-12-31: with the machine's own nix, `nix build .#checks.x86_64-linux.lint` and `nix flake check --no-build`, both exit 0.
- [x] The console name `resolver-02.greyrock.io` leaves `kubernetes/dns/dnsendpoint.yaml` (`scripts/dns-records.sh`, or CI commits it). Nothing else may leave: `git diff` shows
  one name. 2026-12-31: `scripts/dns-records.sh` removed only `resolver-02.greyrock.io`.
- [x] Docs in the pull request: `docs/servers/README.md` (the table "What runs where", the resolver's section, the secret `technitium`), `docs/dns-records.md` if it names the console.
- [x] Before the merge, from dns-02 or a cluster pod: save the answers of the check below against `10.254.53.6`, for comparison.
  2026-12-31, from dns-01: Technitium gave NOERROR with `ad`, SERVFAIL, NOERROR with `+cd`, NOERROR over TCP, `64.188.8.13`, and NXDOMAIN for the check name.
- [x] Merge. `comin_deployment_info{instance=~"resolver-02.*"}` shows the new commit with status `done`.
  2026-12-31: #52 merged at 14:43, `a0f94991` `done` at 14:45; Knot active since 14:44:48.

**Checks**, from an allowed client. The workstation is not one: use `tssh dns-01`, which has no `dig`; `nix shell nixpkgs#dig -c dig …` works there.

The boxes without a line of their own: 2026-12-31 14:46, from dns-01, with exactly the result named.

- [x] `dig @10.254.53.6 cloudflare.com +dnssec`: NOERROR, flag `ad`.
- [x] `dig @10.254.53.6 dnssec-failed.org`: SERVFAIL. With `+cd`: NOERROR.
- [x] `dig @10.254.53.6 abc123.upstream-check.internal.greyrock.io +short`: `192.0.2.53`.
- [x] `dig @10.254.53.6 example.org +tcp`: NOERROR.
- [x] `dig @10.254.53.6 whoami.akamai.net +short`: the VPS's own public address, so nothing forwards. It gave `64.188.8.13`.
- [x] From public-edge, `dig @64.188.8.13 example.org`: no answer, on UDP and TCP. `10.254.53.6:8453` does not answer a cluster node, and
  `curl http://10.254.53.6:9153/` is cut off while `/knot/metrics` answers from k8s-01, by address and as `resolver-02.internal.greyrock.io`.
  2026-12-31: both digs timed out. From k8s-01, through blackbox-exporter's module `http_2xx`: `/knot/metrics` 200 for both names, `/` EOF, port 8453 a timeout.
- [x] Home still resolves: blackbox `dns_upstream` and `dns_home_public` are 1 for every target; `status-resolver-02.greyrock.io` shows green.
  2026-12-31 14:46: all 1 (the one for resolver-02 was 0 in the scrape during the switch), and all three Gatus endpoints `true`.
- [x] No restart of `knot-resolver`, memory below 600 MB, few SERVFAIL. The plan wanted half a day before this check; the owner dropped the wait on 2026-12-31.
  2026-12-31 14:49, five minutes after the start: `NRestarts=0`, 121 MB, 1 SERVFAIL in 1632 answers, no warning in the journal.

**Rollback:** see task 2's. Task 2 took Technitium out of the shared module, so this pull request can no longer be reverted alone.

### Task 2: Knot on resolver-01, Technitium's module out

One pull request, nix-config, after task 1's checks.

**Files:** `nixos/modules/resolver.nix`, both resolver hosts.

- [x] Remove the option `resolver.knot` and everything under its false branch, `technitiumSettings` included. Rewrite the module's comments: it is Knot now.
  2026-12-31: resolver-02's `toplevel.drvPath` is the same as on `main` (`yhm7ygya…`), so only resolver-01 changes; its agent secrets no longer have `technitium-admin`.
- [x] `resolver-01.greyrock.io` leaves the generated DNSEndpoint; nothing else does. 2026-12-31: `scripts/dns-records.sh`, `git diff` shows that one name.
- [x] Docs as in task 1.
- [x] Merge; wait for `comin_deployment_info` of both hosts (resolver-01 30 minutes after resolver-02).
  2026-12-31: #53 merged at 14:56 (`ff64592e`). The owner had the 30 minutes ended with `comin confirmation accept` at 14:57:45; `done` at 14:58, Knot active since 14:57:55.
- [x] The checks of task 1 against `10.254.53.2`, from outside against `192.210.150.84`.
  2026-12-31 14:59: all as in task 1, with `192.210.150.84` for whoami; both digs from public-edge timed out; `/knot/metrics` 200 by both names, `/` EOF, 8453 a timeout; all probes 1,
  Gatus green; no restart, 121 MB.
- [x] Both VPSs are in use: Knot's request counters rise on both, since Technitium asks both for each query.
  2026-12-31: 200 fresh names through dns-01 raised the answers by 400 on each VPS, and 200 through dns-02 by 534 and 542; idle, with the probes, it is 26 in about ten seconds.
- [x] One VPS is enough for either dns host. The switches of tasks 1 and 2 are the test, since each stops one VPS's DNS for a moment: from before the merge until it is live, a loop on
  dns-01 asks the VPS itself, and a fresh name that nobody has cached through dns-01 and through dns-02, every second. Proven for a VPS when it failed at least once and every fresh name
  still got its answer in that time. If the switch was too short to see, the owner cuts it off for one dns host at a time, the other untouched:
  `sudo ip route add blackhole <VPS>/32`, twenty fresh names, `sudo ip route del blackhole <VPS>/32`, with `10.254.53.6` for resolver-02 and `10.254.53.2` for resolver-01.
  This box is not ticked without one of the two for each VPS.
  2026-12-31: resolver-02 failed for 11 s (14:44:37 to 14:44:47), and 832 fresh names each through dns-01 and dns-02 all got an answer; resolver-01 for 8 s (14:57:47 to 14:57:55), and
  all 159 each did. No blackhole route was needed.

**Rollback**, one VPS at a time, so that the other serves home. Technitium's state is still in `/var/lib/private/technitium-dns-server`.

1. Undelete that VPS's login first, whichever way follows: `bao kv undelete -versions=1 kv/hosts/<host>/technitium`. Possible until the purge 30 days after 2026-12-31.
2. resolver-01, or both: revert the code of task 2 (#53), which puts resolver-01 on Technitium; for both, then revert the code of task 1 (#52). resolver-02 alone: a new pull request that brings
   back the option `resolver.knot` with the Technitium branch and sets it for resolver-01 only.
3. After each VPS, before the next: `technitium-settings.service` succeeded, the public-name, DNSSEC and TCP checks of task 1 pass against it, and the blackbox probes are 1. The check name and
   `/knot/metrics` exist on Knot only.

### Task 3: home-ops, and the two logins

One pull request, home-ops, right after task 2 is live.

- [x] `docs/network/upstream-dns.md`: Knot in place of Technitium on the VPSs, no console, the check name, metrics. `docs/overview.md`, `docs/monitoring/alerting.md`,
  `docs/monitoring/README.md`, `docs/network/router-baseline.md` where they call the VPSs Technitium (`git grep -n -i technitium docs`). What they say about home stays.
  2026-12-31: greyrock-labs/home-ops#116. `router-baseline.md` names only the Technitium at home, so it did not change.
- [x] A ScrapeConfig `knot-upstream` in `kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/` (and its `kustomization.yaml`), modelled on
  `node-exporter.yaml`: targets
  `resolver-01.internal.greyrock.io:9153` and `resolver-02…`, `metricsPath: /knot/metrics`. After the merge `up{job="knot-upstream"}` is 1 twice.
  2026-12-31 15:05: applied at `3f9eed37`, `up{job="knot-upstream"}` 1 for both.
- [x] No reader is left: on both hosts' deployed commit, `nix eval` of `mySystem.openbaoAgent.secrets` has no `technitium-admin` and there is no unit
  `technitium-settings`; `git grep -n 'technitium' -- nixos` in nix-config and a search for `resolver-0[12]/technitium` in home-ops show no other reader (what is left in
  `docs/` is history). Then soft-delete
  `kv/hosts/resolver-01/technitium` and `kv/hosts/resolver-02/technitium`. The login was the admin of a server that no longer runs, so there is nothing to revoke.
  2026-12-31, on `ff64592e`: the secrets of both are `caddy-desec-env`, `crowdsec-bouncer`, `crowdsec-lapi` and `gatus-env`; no unit `technitium*` on either; no reader in either repository.
  Version 1 of both paths soft-deleted at 15:00:50.
- [x] The agent does not remove what it rendered before, so the password is still in `/run`, root-only, until each VPS restarts. The owner deletes
  `/run/secrets/technitium-admin` and `/run/openbao-agent/staging/technitium-admin` on both, or both have restarted since task 2.
  2026-12-31: the owner removed them. `ls` finds no `/run/secrets/technitium-admin` on either; the staging directory is root-only and was not looked into.
- [x] After it: both hosts' `openbao-agent-host` log no error for five minutes, and `up` of both hosts' exporters is 1.
  2026-12-31, 15:00:50 to 15:06: no ERROR or WARN line on either, both `active`; `up` 1 for node-exporter, comin and Knot on both.

Technitium's state directory on both VPSs stays until step 9.

### Record

- [x] Any setting that differed from the above: none in Knot. Around it, `Restart=always` for the unit, and a Caddy site without a host name, since Prometheus scrapes by name (both in task 1).
- [x] How long Knot takes to answer an uncached name (`dig` query time for ten names, median), for step 4.
  2026-12-31, from dns-01, 30 names nobody had asked for, one after the other: resolver-02's Knot 133 ms (90th percentile 297), resolver-01's Technitium 122 ms (282). A cached name takes 53
  and 46 ms, which is the way there. In its first minutes, with an empty cache, Knot took 505 ms for ten names.
- SERVFAIL, 2026-12-31: a burst of about 30 on each VPS in the first quarter of an hour, then almost none. The failing names and the cause were not identified.

## Kea and BIND for the names of the house

### Task 1: Addresses and OpenBao access

One pull request, home-ops. No secret is made here, only who may read which path.

**Files:** `scripts/openbao/host_policies.py`, its test if there is one, `nixos_hosts.yaml`, `roles/approle/{dhcp-01,dhcp-02}.json`, `README.md`.

- [x] Four addresses in NetBox: dhcp-01 `10.1.20.27`, dhcp-02 `10.1.20.28`, dns-03 `10.1.20.34`, util-01 `10.1.20.35`; each with its `dns_name`
  `<host>.internal.greyrock.io`, active (reserved for the two that come later), without the tag `dhcp-reservation`. Before: free in NetBox and below the pool
  (`.100`), no answer to `ping` from the desktops' network or from dns-02, no PTR, not in seven days of either Kea's log. After: all four names resolve through
  Technitium. `10.1.20.29` and `.30` stay as they are until task 5.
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
- Applying it is no longer needed: the two hosts do not come, and task 4's home-ops B takes their roles and policies out.

**Rollback:** revert and apply again; nothing reads the paths yet.

### Task 2: Kea on its own, and starting without anything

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

### Task 3: The module of a DHCP node and its VM test

One pull request, nix-config B. No host uses it yet, so nothing live changes. Build it test first, one subtest at a time.

| Create | For |
|---|---|
| `nixos/modules/dhcp-node/default.nix` | Trait `dhcpNode`: sets `kea` and `mySystem.bind`, `kea-dhcp-ddns`, the metrics, the reboot check |
| `nixos/modules/bind/default.nix`, `internal-zones.nix`, `bind-zones.sh` | BIND, also for the DNS nodes of step 3 |
| `nixos/modules/bind/static-records.nix`, `static-records.py`; `nixos/dns-static.nix` | The static list and its service |
| `scripts/test-dns-static.py`, `scripts/compare-kea-leases.py`, `scripts/test-compare-kea-leases.py` | Called from `nixos/tests/lint.nix` like `test-netbox-sync.py` |
| `nixos/modules/kea/ddns.nix` | What `kea-base.json` gets when `ddns` is on; written here, used in task 6 |
| `nixos/tests/dhcp.nix`, `dhcp.py`, `dhcp-names.py`, `dhcp-move.py` | The VM test, in two parts that run side by side |

Modify: `flake.nix` (checks `dhcp` and `dhcp-move`), `scripts/flake-vm-tests.sh`, `docs/ci.md`, `AGENTS.md` ("Validation"), `nixos/modules/server.nix`.

#### 3a. Options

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
mySystem.kea.ddns         # bool, default false: Kea sends names (task 6)
mySystem.kea.hostnames    # which reserved devices get their NetBox name: "all", the default, or a list of short names; only with ddns
mySystem.dhcpNode.partner # the other DHCP node
```

#### 3b. BIND, the shared part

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

#### 3c. The static list

`nixos/dns-static.nix`: `{ addresses }: { "<name>" = "<address>"; … }`, 28 names without the domain, as the design had them on 2026-12-31; addresses from `addresses.nix` where
they are. Take the others from NetBox (`dns_name` ending in `.internal.greyrock.io`) and check each against that list: 28, none more. dns-03 and util-01 are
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

#### 3d. The rest of the node

- The Kea address on a DHCP node gets `DuplicateAddressDetection = "ipv4"`: systemd-networkd then probes before it uses the address, and gives it up on a conflict
  (systemd.network(5), RFC 5227). It is the second guard against two machines with one address; the first is the order of task 5.
  `network.static.probeExtraAddresses`, default false, so no other host's file changes.
- Reboot checks: `kea-ha-check.py` comes with the Kea module, and `bind-peer` asks the partner's BIND for the SOA of each internal zone on port 5301.
- `kea-dhcp-ddns` when `ddns` is on; its settings are in [task 6](step-04-dhcp.md#task-2-kea-writes-names). The Kea exporter (`services.prometheus.exporters.kea`, 9547) listens on the own address,
  through `mySystem.monitoring.ports`, while Kea is active. It reads `kea-dhcp4`'s socket only: version 0.7.1 exits when it is given the one of `kea-dhcp-ddns`.
- **No Caddy**, no certificate and no console name. `syncListen` is the own address, and 8090 is open to the three cluster nodes only, since NetBox's requests leave from its
  node's address. The path is `/hook`; anything unsigned gets 403 (`kea-sync.py` does that today). Subtest `webhook`: a signed request from an allowed address starts a sync, an
  unsigned one gets 403, one from another address no connection.

#### 3e. `compare-kea-leases.py`

`compare-kea-leases.py A.json B.json`: two answers of `lease4-get-all`. It compares, by address, `hw-address`, `client-id`, `subnet-id`, `hostname`, `state` and the
end of the lease (`cltt` + `valid-lft`), and prints both counts, how many are only in A, only in B, and different, and exits 1 if any are. It prints addresses, no
MAC and no name. A lease renewed between the two reads differs once; the second run shows whether it still does. Tests: one per kind, and `test_equal_is_silent`.

#### 3f. The VM test

`nixos/tests/dhcp.nix`, six machines in the style of `nas.nix`: `dns1` and `dns2` (trait `kea` only, slots `dns-01` and `dns-02`), `dhcp1` and `dhcp2` (trait
`dhcpNode`), `services` (a fake NetBox, a DHCP relay for a second network) and `client`. There is no OpenBao: the test writes the key files. It uses the real
`kea-base.json` with only the addresses changed. The rows from `move` to `conflict` are the check `dhcp-move`, the others `dhcp`.

| Subtest | Asserts |
|---|---|
| `move` | The whole of task 5, by switching each machine between two built configurations: after each part `client` keeps its address, both new servers have every lease, and `client` never waits longer than a retry. Every state named in task 5 is seen |
| `move-back` | In the first move from every point in the ways back planned then, in the second after the address was given up and while the new server copies: the pair is `hot-standby` again with all leases. The one that stays crashes while alone: it comes back by itself. Not tested: the moves backwards after both |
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
- [x] Every row of [Results](step-04-dhcp.md#results) that says "VM" is filled in.
- [x] Docs: `docs/ci.md`, `AGENTS.md`, a section "DHCP nodes" in `docs/servers/README.md`.
- [x] Merged with this page. No host changes: `config.system.build.toplevel.drvPath` of all 11 is the same as before.

## The DNS node, and BIND in the cluster

### Task 1: OpenBao access

One pull request, home-ops. No secret is made here, only who may read which path. The DHCP nodes' access, dns-03's transfer key included, is there since step 2. Task 4a changes the names.

**Files:** `scripts/openbao/nixos_hosts.yaml`, `roles/approle/dns-03.json`, `policies/host-dns-03.hcl`, `policies/external-secrets.hcl`, `README.md`.

- [x] NetBox: `10.1.25.22/32` (reserved, anycast) and AS 64517. A search before creating them found both free. dns-03's address is there since step 2, task 1.
- [x] `nixos_hosts.yaml`: `dns-03: []`; it reads only its own paths. `roles/approle/dns-03.json` is a copy of `dns-02.json` with policy `host-dns-03` and dns-03's address `/32` twice.
  `host_policies.py --check` passes.
- [x] `external-secrets.hcl`: `read` on `kv/data/hosts/<host>/bind-cluster-tsig` for dns-01, dns-02 and dns-03. `test_external_secrets_policy.py` passes, and fails on three deliberate mistakes.
- [x] The repository's offline tests and CI pass. Merged: [home-ops#122](https://github.com/greyrock-labs/home-ops/pull/122).
- [x] The owner applied it with `apply.py plan`, `policies` and `roles`. Changed: `external-secrets`, `host-dns-03` and the role `dns-03`, nothing else.

**Rollback:** revert and apply again; nothing reads the paths yet.

### Task 2: The node module and its VM test

One pull request, nix-config. No host uses it yet, so nothing live changes. Built test first. What the module does is in
[the servers' README](../README.md#dns-nodes); the code has the settings. Below: what the plan had wrong or left open, and what measuring gave.

**Files:** `nixos/modules/dns-node/` (`default.nix`, and one file for each part: `dnsdist.nix`, `blocky.nix`, `knot.nix`, `greyrock-zone.nix`, `announce.nix` with
`shared-address.sh`, `query-log.nix`, `metrics.nix`), `nixos/tests/dns.nix` and `dns.py`. Changed: `nixos/modules/bind/` (`recursion`, `keys` for a second zone, the
empty private reverse zones), `nixos/modules/nas/bgp.nix`, now `nixos/modules/bgp.nix` (`importCheck`, `timers`), `nixos/addresses.nix` (`dnsShared`, `clusterDns`, `bgpNeighbors`).

#### 2a. Options

`mySystem.dnsNode.{address,announce,clusterServers,fallback,peers}`, described in `default.nix`. `peers` is the list of the reboot check: the other DNS nodes that are
there already, empty for dns-03 until step 6. Each must answer an internal name, `bao.greyrock.io`, a public name, and through its Blocky and its Knot; dnsdist sends the check names of those
two to them, for everyone. `fallback` has no `tls`: it is always TLS.

#### 2b. dnsdist

- Three things that were not verified work in 2.1.3: `LuaRule` sees `pool` on a response, one server may be listed twice, `NetmaskGroupRule` takes a table.
- After `dr:restart()` the response action must return `DNSResponseAction.Allow`. With `None` the later rules look at a response that is gone, and a question over TCP loses
  its connection.
- The server `knot` needs `udpTimeout=6`. Knot waits two seconds for a VPS before it asks the other one, and dnsdist's own limit is two seconds.
- `knot` is down after three failed checks, not one, and the fallbacks are checked every five seconds.

#### 2c. Knot

- **Old answers come from a second port, `127.0.0.1:5305`, at once.** With `serve-stale` alone Knot tries the upstreams for 2.0 to 4 seconds for each question, not only the
  first. Blocky's client gives up after a fixed two seconds whatever `upstreams.timeout` says, so a filtered client got nothing in ten seconds, at no try. On port 5305, which
  only dnsdist's last server `knot-stale` uses, a few lines of Lua let Knot use the old answer without trying first. Knot calls its Lua interface internal, so an update can
  break this; `internet-down` fails then.

#### 2d. Blocky

- All lists were fetched on 2026-12-31 (HTTP 200). Every line of HaGeZi's wildcard files starts with `*.`. `dga7`, ShadowWhisperer's `Typo` and StevenBlack's file name single
  hosts, and block only those.
- Blocky answers `test.` itself (RFC 6761), so the test's public names are under `public.example`.
- The console log's fields: `client_ip`, `client_names`, `question_name` (with a trailing dot), `question_type`, `answer`, `response_code`, `response_type`, `response_reason`,
  `duration_ms`, `instance`. `queryLog.ignore.domains` leaves out the health checks' name.

#### 2e. BIND

Forwards to dnsdist's recursion port `127.0.0.1:5304`, not to Knot itself as first planned: an alias to a public name would have had neither the fallback nor an old answer. Recursion for loopback only, secondary of the internal zones and `greyrock.io`, primary of an empty zone for every other private address: `privateReverse` in `nixos/modules/bind/internal-zones.nix` for both BIND and dnsdist.

#### 2f. Starting alone

As planned.

#### 2g. The shared address

As planned. The NAS's system is the same as before.

#### 2h. The rest

- **Metrics:** Blocky and the BIND exporter both have Go's own metrics, so Vector gives each part's metrics the label `part` (`dnsdist`, `blocky`, `knot`, `bind`). Names to
  use: `dnsdist_queries`, `blocky_query_total`, `resolver_request_total`, `bind_up`, `vector_*`. Histograms come through unchanged. A stopped part's metrics are gone after 44 to 52 s in the VM, 85 s at the latest.
- Now and then (1 query in 25 in the VM) Vector sends the newest log entry only together with the next one
  ([vectordotdev/vector#26523](https://github.com/vectordotdev/vector/issues/26523), open). Nothing is lost, and on a real node the next query is never far.
- Vector does not start when its disk buffer (1 GiB) is larger than the free disk.

#### 2i. The VM test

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
- [x] Every row of [Results](step-05-ns-01.md#results) that says "VM" is filled in, but for the part of `nas` (task 3).
- [x] Docs: `docs/ci.md`, `AGENTS.md`, a section "DNS nodes" in `docs/servers/README.md`. Renovate has nothing new to read: every package is from nixpkgs.
- [x] Merged with this page. No host changes: `config.system.build.toplevel.drvPath` of all 11 is the same as before, the NAS included.

**If a proof fails**, the plan says what replaces it. Do that only for the two it names (Knot takes over the split; external-dns writes addresses); for anything
else stop and report.

### Task 4: BIND in the cluster and the two external-dns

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
  of envoy-external (`10.1.25.41`) and by the DNSEndpoint `public-edge` (`104.168.59.58`): at home it is the first, in public DNS the second, live since 2026-12-31 (home-ops [#126](https://github.com/greyrock-labs/home-ops/pull/126), [#128](https://github.com/greyrock-labs/home-ops/pull/128), [#130](https://github.com/greyrock-labs/home-ops/pull/130)).
- [x] `nix-config-source.yaml` and `nix-config-webhook.yaml` are unchanged. Step 8 moves them.
- [x] Serials: 4 on `10.1.25.45`, `10.1.25.46` and the primary. Names: a transfer compared as a set with the Technitium records of external-dns, 65 and 65, no difference; 46 of owner `main`, 19 of
  `main-crd`, none with two. A second pass of both changes nothing, and neither logs an error.
- [x] A rebuilt cluster: home-ops `docs/cluster-rebuild.md`. The earlier plan would have added the DNS nodes to `copies`; now only the cluster's secondaries stay there ([step 2](step-02-adapt.md)).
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

## Results of 2026-12-31

They are kept in the tables of the steps that still need the live half: [step 4](step-04-dhcp.md#results) for Kea, [step 5](step-05-ns-01.md#results) for the DNS node.
