# Step 8: dns-01, and the end of Technitium

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "Order" 8, "Secrets".

**Needs the owner's go.** The request states: this is the last easy way back; after it, going back means a revert and a restore of the last Technitium backup, up to
30 days. `dns-sync`, the Technitium external-dns and the backup stop.

**Result:** three nodes that are the same but for name, address and keys. dns-01 has nothing but the DNS node's role.

**Start only when** [step 7](step-7-everyone.md), task 6 is ticked, nobody has asked dns-01's Technitium since but the allowed, and [step U](step-u-utility-node.md)
is live.

## Task 1: the other ends of dns-01's keys

- [ ] Make `kv/hosts/dns-01/bind-cluster-tsig` and `kv/hosts/dns-01/bind-transfer-tsig`.
- [ ] home-ops A: `cluster-dns-01` on the secondaries, transfer and notify for `10.1.20.23` port 5301; the primary gets the same key as a file of its own, `10.1.20.23 5301 /keys/cluster-dns-01.conf` in `bind/primary/resources/copies`, and egress to port 5301 of dns-01. **In the same pull request** the annotation
  `kustomize.toolkit.fluxcd.io/prune: disabled` on every object of `nix-config-source.yaml` and `nix-config-webhook.yaml`, for task 4. Merge; check that the live
  objects carry it.
- [ ] nix-config A: dns-01 joins `bind.internal.secondaries` on dhcp-01 and dhcp-02. Merge. It has to be live on both (dhcp-01 30 minutes after the merge) before task 3,
  or dns-01 is refused.

## Task 2: the last backup

- [ ] The owner: `sudo systemctl start technitium-backup.service`. The object of today is in B2 with a plausible size, compared with yesterday's.
- [ ] It opens: the owner decrypts it to tmpfs, `unzip -t` finds no error, and `unzip -l` lists the zones and `dns.config`. Delete the copy.
- [ ] Write its name and date in [Record](#record). A lifecycle rule hides files 23 days after upload and deletes them 7 days later, so the last one lasts 30 days by
  itself: say in the request that the way back ends then.
- [ ] `scripts/compare-dns.py --old 10.1.20.23 --new 10.1.25.22` one last time: only explained differences. After this there is nothing to compare with.

## Task 3: dns-01 switches

- [ ] nix-config B: traits `dns`, `dnsSync` and `technitiumBackup` off, `dnsNode` on with `announce = true`; the host's own `network.static.dns` goes; dns-01 joins the
  reboot checks of the other two (`peers`), and has both of them in its own. dns-02 and dns-03 have each other since step 6. The Technitium modules stay in the repository until step 9, so that a revert is enough. dns-01's host then sets what dns-02's
  sets: compare the two files, only name, address, MAC, disk, `comin.deployDelay` and the reboot night differ.
- [ ] Gone from the DNSEndpoint: `dns-01` and `dns-01-dns-sync`. Nothing else goes.
- [ ] Docs: `docs/servers/README.md`, `docs/dns-records.md`.
- [ ] Owner's go. Merge. dns-02 and dns-03 change only their checks. dns-01 follows after 30 minutes; watch `comin_deployment_info`.
- [ ] `10.1.20.23` passes step 5's table. Serials equal on all three nodes, both DHCP nodes and the cluster. Three next hops on both routers. A name Kea writes now arrives.

**Rollback:** revert nix-config B. Technitium's state is on dns-01's disk and is as old as the switch; the revert of task 4 lets external-dns and `dns-sync` bring
it up to date. Point DHCP and the redirect at it only after that. If the disk's state is unusable: the backup of task 2, by home-ops `docs/network/dns-dhcp.md`,
"Backups".

## Task 4: the Technitium external-dns

One pull request, home-ops B, the same day. Until then it logs errors, since its server is gone.

`nix-config-dns` applies the DNSEndpoint with all the NixOS hosts' names, `bao.greyrock.io` too. If Flux prunes it, `externaldns-bind-crd` deletes those records
everywhere. Therefore the annotation of task 1, and:

- [ ] Move `nix-config-source.yaml` and `nix-config-webhook.yaml` to `external-dns/bind-crd/` with their annotations, and add them to its `kustomization.yaml`.
  Remove `external-dns/technitium/` and its Kustomization `externaldns-technitium`.
- [ ] Before the merge: `kubectl get kustomization nix-config-dns -o yaml` has the annotation, live. Do not merge otherwise.
- [ ] Merge. During it, once a second: `dig @10.1.25.45 bao.greyrock.io +short`. It never changes.
- [ ] After it: `nix-config-dns` is Ready and belongs to `externaldns-bind-crd`; the DNSEndpoint is as old as before; the serial did not jump; a push to nix-config
  still arrives (the Receiver's last event).
- [ ] The annotation comes off in step 9.
- [ ] home-ops' cluster rebuild writes the NixOS hosts' records into Technitium (the `dns` stage of `just k8s-bootstrap`) and restarts `dns-sync`: both change to the new stack in this pull
  request, with `docs/cluster-rebuild.md`. The DNS nodes answer from their copies meanwhile, so the stage may turn out to be unnecessary; check before removing it.
- [ ] In the same pull request: `prometheusrules/technitium-backup.yaml` and its entry go; the blackbox jobs `dns_home` and `dns_home_public` with `HomeDns*` go,
  because the `dns_node_*` jobs get dns-01 and dns-02; `.github/scripts/dns_conflict_check.py` and `docs/platform.md` name the new instances;
  `docs/monitoring/alerting.md`, `docs/apps.md`.
- [ ] The names of Gatus's checks on the VPSs and what `docs/monitoring/alerting.md` says of them still fit.

## Task 5: what lost its reader

Only when tasks 3 and 4 are good. The first group now; the second is needed for the way back and goes in step 9, 30 days later.

- [ ] | Path | Revoke | When |
  |---|---|---|
  | `kv/hosts/dns-01/netbox-dns-sync` | the NetBox token, by its recorded name | now |
  | `kv/hosts/dns-01/technitium-dns-sync`, `kv/hosts/dns-01/technitium-backup` | sessions of a server that no longer runs | now |
  | `kv/cluster/technitium-external-dns` | the same | now |
  | `kv/hosts/dns-01/desec-caddy` | the token `caddy - dns-01` at deSEC, by the owner; its entry in home-ops `desec_tokens.py` goes | now |
  | `kv/hosts/dns-01/google-trust-services-eab-caddy` | nothing by itself | now |
  | `kv/shared/technitium` | the same as for `technitium-dns-sync` | step 9 |
  | `kv/hosts/dns-01/technitium-backups-age` | nothing to revoke | step 9 |
  | `kv/hosts/dns-01/backblaze-b2-technitium-backups` | the B2 key, by the owner | step 9 |

- [ ] The owner deletes Caddy's state on dns-01, `sudo rm -r /var/lib/caddy`, once the unit is gone: the private key of `*.greyrock.io` and the ACME account's key are in it.
- [ ] For each: `git grep` finds no reader in either repository; then soft-delete. A revert of task 3 or 4 needs them back: `bao kv undelete`, possible until the
  purge after 30 days, and a new NetBox token and, for the console, a new deSEC token.
- [ ] NetBox: delete the webhook `dns-sync dns-01` and take it out of the event rule. `kea-sync`'s two webhooks, of dhcp-01 and dhcp-02, stay: change a description
  on a reservation and both hosts log a sync.
- [ ] An hour later: no failing ExternalSecret, `openbao-agent-host` quiet on dns-01, no DNS alert.

## Record

- [ ] Date of the switch, which starts the 30 days; name of the last backup.
