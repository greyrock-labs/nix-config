# Step 9: clean-up

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "Order" 9.

**Needs the owner's go**, twice (task 5 is their wish already): for tasks 2 and 3 once step 8 has been good for a week, and for tasks 1 and 4, 30 days after step 8. Task 4 cannot be undone. **Task 1 waits
too**: until then the way back is a revert of the dns-01 switch, and that needs Technitium's modules.

**Result:** nothing of Technitium is left but history, and the documentation describes what runs.

## Task 1: nix-config, 30 days after step 8

One pull request, after the go for task 4 and before it.

- [ ] Delete `nixos/modules/dns/{technitium.nix,dns-sync.nix,dns-sync.py,technitium-backup.nix}`, their traits and options, the parts of `scripts/test-netbox-sync.py` that test `dns-sync`, and the exporter's textfile directory of
  the backup. Nothing is left of `nixos/modules/dns/` and `mySystem.dns`: both go.
- [ ] `git grep -n -i technitium` finds: history in `docs/servers/README.md`, the design, this plan. Comments that explain today's code by Technitium are rewritten.
- [ ] `docs/servers/README.md` gets what stays true from the design and this plan: the nodes, the zones and who writes them, the start after a power cut, reinstalling a DNS node (from
  nothing), a DHCP node (dhcp-01 takes the zones from a secondary, and its leases from dhcp-02; never set `newZones` for a reinstall while another copy lives) and
  util-01, and adding a static name.
- [ ] `docs/README.md` and `AGENTS.md`: twelve servers, no open plan for DNS. The design and the plan stay as the record, with their status changed.
- [ ] `scripts/flake-diff.sh`: no host changes by more than comments and the textfile flag.
- [ ] `scripts/compare-dns.py` goes, with its test: it has nothing to compare.

## Task 2: home-ops

One pull request.

- [ ] The prune annotation of step 8 comes off both files. `nix-config-dns` stays Ready.
- [ ] `docs/network/dns-dhcp.md` is written new for the three DNS nodes, the two DHCP nodes and util-01: services, Kea and its names, zones and keys (each key's record),
  blocking, query logs with a LogsQL example, the runbook links. `docs/network/upstream-dns.md`,
  `docs/network/netbox.md` (NetBox → Kea → DNS; no `dns-sync`), `docs/{overview,operations,README,apps,platform,runbooks}.md`, `docs/nas/README.md`,
  `docs/backups/{README,restore-from-b2}.md`, `docs/monitoring/*`,
  `scripts/openbao/README.md`.
- [ ] `AGENTS.md`: the accepted exception "the Technitium login that dns-01 and dns-02 share" goes.
- [ ] `alert-tests.yaml` and `prometheusrules/openbao.yaml` where they name Technitium or its paths.
- [ ] `git grep -n -i technitium` finds only history.
- [ ] No temporary thing of this plan is left: `FIRST_INSTALL`, the prepared redirect, `dns_home` jobs, the pilot variable.

## Task 3: the state that is no way back

- [ ] The owner, on resolver-01, resolver-02 and dns-02. Before it: `systemctl status technitium-dns-server` says there is no such unit.

  ```fish
  sudo rm -r /var/lib/private/technitium-dns-server
  test -L /var/lib/technitium-dns-server; and sudo rm /var/lib/technitium-dns-server
  ```

- [ ] An hour later every DNS probe is 1.

## Task 4: 30 days after step 8

The request states the date of the switch and that there is no way back to Technitium after this.

- [ ] No difference has been found since that Technitium's data would answer.
- [ ] The owner, on dns-01: the same two commands as in task 3.
- [ ] The owner, in Backblaze: delete the bucket `home-ops-technitium-backups` with all its versions, and the application key recorded for `kv/hosts/dns-01/backblaze-b2-technitium-backups`.
- [ ] Soft-delete `kv/hosts/dns-01/backblaze-b2-technitium-backups`, `kv/hosts/dns-01/technitium-backups-age` and `kv/shared/technitium`. The owner deletes the age key's copy in 1Password if there is one.
- [ ] The bucket's rows in home-ops `docs/backups/README.md` go. A small pull request with only documentation.
- [ ] After an hour: no agent and no ExternalSecret fails, the other backups ran in the night.

## Task 5: cadshosting.com at home

The owner's wish of 2026-12-31: nothing at home goes out to the internet and back in. It can start as soon as all clients use the new DNS and dns-01 is switched (step 8), does not wait for the
30 days, and is done before this plan is closed. Two pull requests in nix-config (the zone, then dnsdist) and two in home-ops (the zone, then
the filters and labels).

- [ ] nix-config. The module knows one zone from the cluster, `greyrock.io`. Make that a list, `mySystem.dnsNode.clusterZones`, default `[ "greyrock.io" ]`, read by `greyrock-zone.nix` (the
  secondary, with the same key `cluster-<host>`), and in the second pull request by `dnsdist.nix` (`ours`, and the rule that sends the zone's own name to recursion). So names that only public DNS has still get their answer. The
  check for the shared address keeps asking for `greyrock.io` alone. The VM test `dns` gets the second zone in `split` and `reinstall`.
- [ ] home-ops: the zone `cadshosting.com` on the cluster's primary and both secondaries, with the same keys, transfers and notifies; `zone-init.sh` and its test, which know one zone; the domain filter and
  `--rfc2136-zone` of both BIND external-dns; its four names relabelled `dns-scope: shared`; `ingress-ext.cadshosting.com` is `10.1.25.41` at home.
- [ ] The order, because a node that sends queries to BIND before it has the zone answers every name below it with SERVFAIL, the public ones too: the zone on the cluster's BIND; then the nodes as its
  secondaries, with dnsdist unchanged; `dig @<node> -p 5301 cadshosting.com SOA` from a cluster node has `aa` and the cluster's serial on all three; then dnsdist; then the labels.
- [ ] From a filtered client and from a server, at each node: the four names and `ingress-ext.cadshosting.com` are `10.1.25.41`, the domain's MX and `fluxer.cadshosting.com` are as in public DNS.

## Done when

- [ ] Every row of [Secrets that end](../dns-redesign-plan.md#secrets-that-end) is done. `bao kv list` of `kv/hosts/` for all of these hosts, `kv/shared` and `kv/cluster` names no live path without
  a reader (`git grep` in both repositories), and NetBox's and deSEC's token lists have none of the retired names.
- [ ] All of the design's goals, each with where it was seen: any node can fail (step 6), no Technitium (`git grep`, four hosts), names from Kea (step 2), configuration
  only here, blocking and query history (steps 4 and 5).
- [ ] None of "It has failed if" happened: internal names through a cluster outage and an internet outage (step 3's results), DNS during the change (blackbox history of
  the shared address and of `dns_home`), names lost (step 4's table).
