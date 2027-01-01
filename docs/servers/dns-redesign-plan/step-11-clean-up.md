# Step 11: clean-up

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md).

**Needs the owner's go**, once for tasks 1 to 4 (task 5 is their wish already), when step 10 has been good for a week.

**Now:** everything is on the new DNS. Left over are Technitium's code, backups and state, NetBox, and services outside the cluster that still have `greyrock.io` names.

**After it:** nothing of Technitium is left but history, and the documentation describes what runs.

## Task 1: nix-config, a week after step 10

One pull request, before task 4.

- [ ] The host dns-02 goes: `nixos/hosts/`, `flake.nix`, `addresses.nix`, the static list. The machine becomes a spare. It has been off since step 10. dns-01 goes the same way with OpenBao ([step 12, task 4](step-12-openbao-off.md#task-4-openbao-goes)).
- [ ] Delete `nixos/modules/dns/{default.nix,dns-sync.nix,dns-sync.py,technitium-backup.nix}` and their imports in `nixos/modules/default.nix`, which imports the unlocker by itself (Technitium is in `dns/default.nix`), their traits and options, the parts of `scripts/test-netbox-sync.py` that test `dns-sync`, and the exporter's textfile directory of
  the backup. Of `nixos/modules/dns/` only the unlocker is left, until OpenBao goes.
- [ ] `git grep -n -i technitium` finds: history in `docs/servers/README.md`, the design, this plan. Comments that explain today's code by Technitium are rewritten.
- [ ] `docs/servers/README.md` gets what stays true from the design and this plan: the nodes, the zones and who writes them, the start after a power cut, reinstalling a DNS node (from
  nothing), the gateway (BIND takes the zones from a DNS node, the leases come from the clients; never set `newZones` for a reinstall while another copy lives), and adding a static name or a reservation.
- [ ] `docs/README.md` and `AGENTS.md`: the servers that are left, only [step 12](step-12-openbao-off.md) is still open. The design stays as the description; the plan stays until step 12 is done.
- [ ] `scripts/flake-diff.sh`: no host changes by more than comments and the textfile flag, but the gateway, whose static list loses dns-02.
- [ ] `scripts/compare-dns.py` goes, with its test: it has nothing to compare.

## Task 2: home-ops

One pull request.

- [ ] The prune annotation of step 10 comes off both files. `nix-config-dns` stays Ready.
- [ ] `docs/network/dns-dhcp.md` is written new, without "Backups", for the three DNS nodes, the gateway: services, Kea and its names, zones and keys (each key's record),
  blocking, query logs with a LogsQL example, the runbook links. `docs/network/upstream-dns.md`,
  `docs/network/netbox.md` (gone with task 7), `docs/{overview,operations,README,apps,platform,runbooks}.md`, `docs/nas/README.md`,
  `docs/backups/{README,restore-from-b2}.md`, `docs/monitoring/*`,
  `scripts/openbao/README.md`.
- [ ] `AGENTS.md`: the accepted exception "the Technitium login that dns-01 and dns-02 share" goes.
- [ ] `alert-tests.yaml` and `prometheusrules/openbao.yaml` where they name Technitium or its paths.
- [ ] No temporary thing of this plan is left: `FIRST_INSTALL`, `dns_home` jobs, the pilot variable.

## Task 3: Technitium's state on the VPSs

- [ ] The owner, on resolver-01 and resolver-02. Before it: `systemctl status technitium-dns-server` says there is no such unit.

  ```fish
  sudo rm -r /var/lib/private/technitium-dns-server
  test -L /var/lib/technitium-dns-server; and sudo rm /var/lib/technitium-dns-server
  ```

- [ ] An hour later every DNS probe is 1.

## Task 4: a week after step 10

- [ ] No difference has been found since that Technitium's data would answer.
- [ ] The owner deletes Technitium's state on dns-01 with the same commands as in [task 3](#task-3-technitiums-state-on-the-vpss): that machine runs on for the unlocker.
- [ ] The owner wipes dns-02's disk. dns-01's is wiped in step 12, task 4.
- [ ] The owner, in Backblaze: delete the bucket `home-ops-technitium-backups` with all its versions, and the application key recorded for `kv/hosts/dns-01/backblaze-b2-technitium-backups`.
- [ ] Soft-delete `kv/hosts/dns-01/backblaze-b2-technitium-backups` and `kv/hosts/dns-01/technitium-backups-age`. The owner deletes the age key's copy in 1Password if there is one.
- [ ] dns-02's login at OpenBao: its `secret_id` revoked, `kv/admin/approle/dns-02` soft-deleted, its role, its policy and its entry in `nixos_hosts.yaml` out of home-ops `scripts/openbao/`; the owner applies it. dns-01's stays until [step 12, task 4](step-12-openbao-off.md#task-4-openbao-goes).
- [ ] The bucket's rows in home-ops `docs/backups/README.md` go. A small pull request with only documentation. After it `git grep -n -i technitium` there finds only history.
- [ ] After an hour: no agent and no ExternalSecret fails, the other backups ran in the night.

## Task 5: cadshosting.com at home

The owner's wish of 2026-12-31: nothing at home goes out to the internet and back in. It can start as soon as all clients use the new DNS and Technitium is off (step 10), does not wait for the
week, and is done before this plan is closed. One pull request in nix-config (dnsdist) and two in home-ops (the zone, then
the filters and labels).

- [ ] home-ops: the zone `cadshosting.com` on the cluster's primary and both secondaries, with the same keys, transfers and notifies; `zone-init.sh` and its test, which know one zone: each zone is looked at by itself, and a new one starts from a seed of its own, once, while `greyrock.io` keeps its file and journal (without that the script refuses to start, and BIND with it); the domain filter and
  `--rfc2136-zone` of both BIND external-dns; `enableGatewayListenerSets: true` on `externaldns-bind`, as zariel's has, without which `status.cadshosting.com` is not published at home; `fluxer`, `status` and `trusttracker` relabelled `dns-scope: shared`. `ingress-ext.cadshosting.com` shares a DNSEndpoint with `fluxer` today: it gets one of its own that stays `external`, with its replacement in `desec/kustomization.yaml`, and the name joins envoy-external's Service, which makes it `10.1.25.41` at home, as `ingress-ext.greyrock.io` is done. With `shared` both external-dns would write it.
- [ ] Then nix-config: `cadshosting.com` joins `greyrock.io` in the pool `cluster` of `dnsdist.nix`, the name itself to recursion. Not before the primary and both secondaries, each asked by itself, have the zone with the same serial and the names of the next box: `10.1.25.45` shows only the one that happens to answer. The VM test `dns` gets the second domain.
- [ ] From a filtered client and from a server, at each node: `ingress-ext`, `status` and `trusttracker.cadshosting.com` are `10.1.25.41`. `fluxer.cadshosting.com` stays its VPS, `192.3.55.67`, and the domain's MX is as in public DNS.

## Task 6: what is not in the cluster leaves greyrock.io

The owner's decision of 2027-01-01: as zariel splits names. After step 10. `bao` is not among them: it ends with OpenBao. Until then the hosts that read it have it in `/etc/hosts`.

**`s3.greyrock.io` stays, as the only name of S3, for everyone** (owner, 2027-01-01: no two names for one thing). Silo signs its artwork links with it, and apps away from home open them through the cluster's public route, so a name that exists only at home would not do. At home external-dns writes it into the cluster's BIND, as today.

**The VPSs' public names stay too**: `status-public-edge.greyrock.io` and `<host>.vps.greyrock.io`. They are used from the internet, where `internal.greyrock.io` does not exist.

| Now, under `greyrock.io` | New, under `internal.greyrock.io` | Used by |
|---|---|---|
| `rustfs` | the same | the login of the console at Pocket ID |
| `registry` | the same | the Talos mirrors, image names, `zot.json`, its login at Pocket ID |
| `coolercontrol` | the same | the owner |
| `status-resolver-01`, `status-resolver-02` | the same | the owner, the checks of both VPSs |

- [ ] A site of `mySystem.internalCaddy` can have a name under `internal.greyrock.io` as well: Caddy answers it, and it goes into the static list on the gateway. Set for the five of the table, not for `s3` and `bao`. `mySystem.dnsRecords` and the DNSEndpoint made from it stay as they are, or external-dns would delete `s3`, `bao` and every old name. The new names are A records without a PTR: three of them are `10.1.25.21`, and `static-records.py` wants one name per PTR, so it would change it at every run for ever. Its test gets two names on one address. The new names exist **beside** the old ones, and both work for as long as anything uses an old one.
- [ ] Caddy on the NAS and both resolvers gets a certificate for `*.internal.greyrock.io` too. Their deSEC tokens may write only `_acme-challenge.greyrock.io` today; the owner adds `_acme-challenge.internal` (home-ops `docs/network/tools/desec_tokens.py`).
- [ ] The record `s3.greyrock.io`, `10.1.25.21`, moves from `kubernetes/dns/dnsendpoint.yaml` to a DNSEndpoint in home-ops with `dns-scope: internal`, first there. Then `mySystem.internalCaddy.sites.s3.dns = false` here, which takes it out of the generated file; the file itself is never edited. Silo's artwork still loads at home and on a phone without Wi-Fi.
- [ ] `git grep` finds no old name in either repository, and every Talos node has the configuration with the new `registry` applied. Then the old names go: the five sites answer under `internal.greyrock.io` alone. What makes and carries the DNSEndpoint goes with the last name in it, which is `bao`, so in [step 12, task 4](step-12-openbao-off.md#task-4-openbao-goes).

## Task 7: NetBox

**It goes, as the last task for DNS** (owner, 2027-01-01), so no step before it tidies its records. Looked up that day: once `kea-sync` and `dns-sync` are gone, no machine reads it. It is then a record of devices, ports and cables that agents and an hourly job fill in, for five pods that hold about 800 MB of memory. zariel has one, as the record of their management network, and keeps DHCP reservations in a file (`reservations.nix`).

- [ ] What only NetBox knows is written into home-ops `docs/network/` first: cables, which port each device is on, serial numbers, free addresses.
- [ ] home-ops: `netbox`, `netbox-inbound`, `netbox-mcp` and its part of agentgateway, its login at Pocket ID, its database's backup; the rule in `AGENTS.md` that NetBox is the source of truth, and every document that says so. In nix-config the comments that name it. `git grep -i netbox` in both finds only history.
- [ ] Its secrets, each revoked and removed: the tokens of every reader and writer, among them NetBox's token `nix-config-ci` (not the GitHub App `greyrock-nix-config-ci`, which stays), and the router, switch and Unleashed logins that only `netbox-inbound` uses.
- [ ] The last database backup is kept for 30 days. Then, with the owner's go, NetBox's prefix in the bucket `cnpg` and the snapshots of its volume are deleted: with the app gone, nothing else does it.

## Done when

- [ ] Every row of [Secrets that end](../dns-redesign-plan.md#secrets-that-end) is done, but dns-01's AppRole, which step 12 ends. `bao kv list` of `kv/hosts/` for all of these hosts, `kv/shared` and `kv/cluster` names no live path without
  a reader (`git grep` in both repositories), and deSEC's token list has none of the retired names.
- [ ] The design holds, each part with where it was seen: any node can fail (step 8), no Technitium (`git grep`, four hosts), names from Kea (step 4), configuration
  only here, blocking and query history (steps 6 and 7).
- [ ] What must not have happened did not: internal names lost through a cluster outage and an internet outage (step 5's results), DNS during the change (blackbox history of
  the shared address and of `dns_home`), names lost (step 6's table).
