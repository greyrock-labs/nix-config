# Step 1: the VPS resolvers run Knot

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "VPS resolvers". Read also `nixos/modules/resolver.nix`, `wg-home.nix` and home-ops
`docs/network/upstream-dns.md`.

**Result:** resolver-01 and resolver-02 answer home's queries with Knot Resolver, recursing from the root. Today's Technitium at home uses them unchanged.

**Interfaces**

- Consumes: `mySystem.wgHome.address` (`10.254.53.2`, `10.254.53.6`), `mySystem.resolver.dnsClients`.
- Produces: `nixos/modules/knot-resolver.nix` (trait-free helper used by step 3 too); the answer `192.0.2.53` for every name below
  `upstream-check.internal.greyrock.io`; metrics at `http://<tunnel address>:9153/knot/metrics`.

**Not here:** dns-03 joins the clients, tunnels and Gatus in step 3, when its address is known. The shared address joins in step 5. The DHCP nodes and util-01 never ask the VPSs.

## Task 1: Knot on resolver-02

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

## Task 2: Knot on resolver-01, Technitium's module out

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

## Task 3: home-ops, and the two logins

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

## Record

- [x] Any setting that differed from the above: none in Knot. Around it, `Restart=always` for the unit, and a Caddy site without a host name, since Prometheus scrapes by name (both in task 1).
- [x] How long Knot takes to answer an uncached name (`dig` query time for ten names, median), for step 4.
  2026-12-31, from dns-01, 30 names nobody had asked for, one after the other: resolver-02's Knot 133 ms (90th percentile 297), resolver-01's Technitium 122 ms (282). A cached name takes 53
  and 46 ms, which is the way there. In its first minutes, with an empty cache, Knot took 505 ms for ten names.
- SERVFAIL, 2026-12-31: a burst of about 30 on each VPS in the first quarter of an hour, then almost none. The failing names and the cause were not identified.
