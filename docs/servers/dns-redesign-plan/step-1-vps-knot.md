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

**Files:** create `nixos/modules/knot-resolver.nix` and `nixos/modules/metrics-proxy.nix`; modify `nixos/modules/resolver.nix`, `nixos/modules/default.nix`,
`nixos/hosts/resolver-02/default.nix`.

- [ ] `nixos/modules/resolver.nix`: option `mySystem.resolver.knot = lib.mkEnableOption "Knot Resolver instead of Technitium"`. Everything that is Technitium's (service,
  `technitium-settings`, the site `${host}`, the secret `technitium-admin`) goes under `lib.mkIf (!cfg.knot)`; Gatus, `status-${host}`, the firewall and the tunnel stay.
- [ ] `nixos/modules/knot-resolver.nix`: what both kinds of host share.

  ```nix
  options.mySystem.knot = {
    enable = lib.mkEnableOption "Knot Resolver";
    settings = lib.mkOption { type = lib.types.attrs; default = { }; };
    metricsAddress = lib.mkOption { type = lib.types.str; };   # Caddy listens here, port 9153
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
    # The module would make Knot the host's own resolver.
    networking.resolvconf.useLocalResolver = false;
    # The management API can also change the configuration, so only its metrics leave the host.
    services.caddy = {
      enable = true;
      virtualHosts."http://${cfg.metricsAddress}:9153".extraConfig = ''
        bind ${cfg.metricsAddress}
        handle /knot/metrics {
          rewrite * /metrics/prometheus
          reverse_proxy 127.0.0.1:8453
        }
        handle {
          abort
        }
      '';
    };
    mySystem.monitoring.ports = [ 9153 ];
  };
  ```

  Steps 2 and 3 add more paths to that site on other hosts, so it is a module of its own, `nixos/modules/metrics-proxy.nix`: `mySystem.metricsProxy.address` and
  `mySystem.metricsProxy.paths.<name>.{upstream,path}`, one `handle` block per name. Step 2 may run beside this one; whichever comes first makes the module, exactly like this.
- [ ] The resolver's settings, in `resolver.nix` under `lib.mkIf cfg.knot`:

  ```nix
  mySystem.knot = {
    enable = true;
    metricsAddress = address;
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
- [ ] `nixos/hosts/resolver-02/default.nix`: `resolver.knot = true;`.
- [ ] Local: `scripts/flake-lint.sh` and `scripts/flake-check.sh` pass (the module validates Knot's settings at build; CI does that part).
- [ ] The console name `resolver-02.greyrock.io` leaves `kubernetes/dns/dnsendpoint.yaml` (`scripts/dns-records.sh`, or CI commits it). Nothing else may leave: `git diff` shows
  one name.
- [ ] Docs in the pull request: `docs/servers/README.md` (the table "What runs where", the resolver's section, the secret `technitium`), `docs/dns-records.md` if it names the console.
- [ ] Before the merge, from dns-02 or a cluster pod: save the answers of the check below against `10.254.53.6`, for comparison.
- [ ] Merge. `comin_deployment_info{instance=~"resolver-02.*"}` shows the new commit with status `done`.

**Checks**, from an allowed client. The workstation is not one: use `tssh dns-01`, which has no `dig`; `nix shell nixpkgs#dig -c dig …` works there.

- [ ] `dig @10.254.53.6 cloudflare.com +dnssec`: NOERROR, flag `ad`.
- [ ] `dig @10.254.53.6 dnssec-failed.org`: SERVFAIL. With `+cd`: NOERROR.
- [ ] `dig @10.254.53.6 abc123.upstream-check.internal.greyrock.io +short`: `192.0.2.53`.
- [ ] `dig @10.254.53.6 example.org +tcp`: NOERROR.
- [ ] `dig @10.254.53.6 whoami.akamai.net +short`: the VPS's own public address, so nothing forwards.
- [ ] From public-edge, `dig @64.188.8.13 example.org`: no answer, on UDP and TCP. `10.254.53.6:8453` refuses a connection from a cluster node, and
  `curl http://10.254.53.6:9153/` is cut off while `/knot/metrics` answers from kerfuffle.
- [ ] Home still resolves: blackbox `dns_upstream` and `dns_home_public` are 1 for every target; `status-resolver-02.greyrock.io` shows green.
- [ ] Half a day later: no restart of `knot-resolver`, memory below 600 MB, and dns-01's Technitium shows no more SERVFAIL than the day before.

**Rollback:** revert the pull request. Technitium's state is still in `/var/lib/private/technitium-dns-server` and its login in OpenBao.

## Task 2: Knot on resolver-01, Technitium's module out

One pull request, nix-config, at the earliest half a day after task 1.

**Files:** `nixos/modules/resolver.nix`, both resolver hosts.

- [ ] Remove the option `resolver.knot` and everything under its false branch, `technitiumSettings` included. Rewrite the module's comments: it is Knot now.
- [ ] `resolver-01.greyrock.io` leaves the generated DNSEndpoint; nothing else does.
- [ ] Docs as in task 1.
- [ ] Merge; wait for `comin_deployment_info` of both hosts (resolver-01 30 minutes after resolver-02).
- [ ] The checks of task 1 against `10.254.53.2`, from outside against `192.210.150.84`.
- [ ] Both dns hosts still get answers when one VPS does not answer. Do not stop one for it: compare Knot's request counters on both; Technitium asks both for each query, so
  both rise.

**Rollback:** revert. If only resolver-01 is bad, home goes on with resolver-02 meanwhile.

## Task 3: home-ops, and the two logins

One pull request, home-ops, right after task 2 is live.

- [ ] `docs/network/upstream-dns.md`: Knot in place of Technitium on the VPSs, no console, the check name, metrics. `docs/overview.md`, `docs/monitoring/alerting.md`,
  `docs/monitoring/README.md`, `docs/network/router-baseline.md` where they call the VPSs Technitium (`git grep -n -i technitium docs`). What they say about home stays.
- [ ] A ScrapeConfig `knot-upstream` in `kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/` (and its `kustomization.yaml`), modelled on
  `node-exporter.yaml`: targets
  `resolver-01.internal.greyrock.io:9153` and `resolver-02…`, `metricsPath: /knot/metrics`. After the merge `up{job="knot-upstream"}` is 1 twice.
- [ ] No reader is left: `git grep -n 'resolver-0[12]/technitium'` finds nothing in either repository but this plan and the design. Then soft-delete
  `kv/hosts/resolver-01/technitium` and `kv/hosts/resolver-02/technitium`. The login was the admin of a server that no longer runs, so there is nothing to revoke.
- [ ] After it: both hosts' `openbao-agent-host` log no error for five minutes, and `up` of both hosts' exporters is 1.

Technitium's state directory on both VPSs stays until step 9.

## Record

- [ ] Name and form of the metrics proxy option, and any setting that differed from the above.
- [ ] How long Knot takes to answer an uncached name (`dig` query time for ten names, median), for step 4.
