# Step 8: clean-up

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "Order" 8.

**Needs the owner's go**, twice: for tasks 1 to 3 once step 7 has been good for a week, and for task 4, which cannot be undone, 30 days after step 7.

**Result:** nothing of Technitium is left but history, and the documentation describes what runs.

## Task 1: nix-config

One pull request.

- [ ] Delete `nixos/modules/dns/{technitium.nix,dns-sync.nix,dns-sync.py,technitium-backup.nix}`, their traits and options, the parts of `scripts/test-netbox-sync.py` that test `dns-sync`, and the exporter's textfile directory of
  the backup. `nixos/modules/dns/` then holds Kea, netboot and the unlocker; rename the trait-less options only if it makes nothing else change.
- [ ] `git grep -n -i technitium` finds: history in `docs/servers/README.md`, the design, this plan. Comments that explain today's code by Technitium are rewritten.
- [ ] `docs/servers/README.md` gets what stays true from the design and this plan: the nodes, the zones and who writes them, the start after a power cut, reinstalling a node (dns-03: it takes the zones from a secondary;
  never set `firstInstall` for a reinstall while another node lives), adding a static name, the two NixOS options that are only for a first install.
- [ ] `docs/README.md` and `AGENTS.md`: nine servers, no open plan for DNS. The design and the plan stay as the record, with their status changed.
- [ ] `scripts/flake-diff.sh`: no host changes by more than comments and the textfile flag.
- [ ] `scripts/compare-dns.py` goes, with its test: it has nothing to compare.

## Task 2: home-ops

One pull request.

- [ ] The prune annotation of step 7 comes off both files. `nix-config-dns` stays Ready.
- [ ] `docs/network/dns-dhcp.md` is written new for the three nodes: services, Kea and its names, zones and keys (each key's record), blocking, query logs with a LogsQL example, the runbook links. `docs/network/upstream-dns.md`,
  `docs/network/netbox.md` (NetBox → Kea → DNS; no `dns-sync`), `docs/{overview,operations,README,apps,platform,runbooks}.md`, `docs/nas/README.md`, `docs/backups/{README,restore-from-b2}.md`, `docs/monitoring/*`,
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

## Task 4: 30 days after step 7

The request states the date of the switch and that there is no way back to Technitium after this.

- [ ] No difference has been found since that Technitium's data would answer.
- [ ] The owner, on dns-01: the same two commands as in task 3.
- [ ] The owner, in Backblaze: delete the bucket `home-ops-technitium-backups` with all its versions, and the application key recorded for `kv/hosts/dns-01/backblaze-b2-technitium-backups`.
- [ ] Soft-delete `kv/hosts/dns-01/backblaze-b2-technitium-backups`, `kv/hosts/dns-01/technitium-backups-age` and `kv/shared/technitium`. The owner deletes the age key's copy in 1Password if there is one.
- [ ] The bucket's rows in home-ops `docs/backups/README.md` go. If tasks 1 and 2 are merged by then, this is a small pull request with only documentation.
- [ ] After an hour: no agent and no ExternalSecret fails, the other backups ran in the night.

## Done when

- [ ] All of the design's goals, each with where it was seen: any node can fail (step 5), no Technitium (`git grep`, five hosts), names from Kea (step 2), configuration only here, blocking and query history (steps 3 and 4).
- [ ] None of "It has failed if" happened: internal names through a cluster outage and an internet outage (step 2's results), DNS during the change (blackbox history of the shared address and of `dns_home`), names lost (step 3's table).
