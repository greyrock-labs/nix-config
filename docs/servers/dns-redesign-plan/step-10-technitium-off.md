# Step 10: the end of Technitium

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "Secrets".

**Needs the owner's go.** The request states: Technitium stops on dns-01 and dns-02, and dns-02 is switched off; dns-01 stays on for OpenBao's unlocker alone. What is left of it is deleted a week later, in step 11 (owner, 2027-01-01). `dns-sync`, the Technitium external-dns and the backup stop.

**Now:** nobody asks Technitium, which still runs on dns-01 and dns-02, complete and current.

**After it:** no Technitium runs. dns-02 is off, and dns-01 runs only the unlocker, until [OpenBao goes](step-12-openbao-off.md#task-4-openbao-goes).

**Start only when** [step 9](step-09-everyone.md), task 6 is ticked, nobody has asked either Technitium since but the allowed, and [step 4, task 5](step-04-dhcp.md) is done.

## Task 1: before it

- [ ] home-ops A: the annotation `kustomize.toolkit.fluxcd.io/prune: disabled` on every object of `nix-config-source.yaml` and `nix-config-webhook.yaml`, for task 4. Merge; check that the live
  objects carry it. In the same pull request the blackbox jobs `dns_home` and `dns_home_public` with `HomeDns*` go: nobody uses Technitium any more, the `dns_node_*` jobs have all three nodes, and they would alert when it stops.

## Task 2: the last comparison

- [ ] `scripts/compare-dns.py --old 10.1.20.23 --new 10.1.25.22 --names FILE` one last time, with the list made anew as in [step 6, task 2](step-06-compare.md#task-2-the-names) and deleted afterwards: only explained differences. After this there is nothing to compare with.

## Task 3: Technitium stops

- [ ] nix-config A: traits `dns`, `dnsSync`, `technitiumBackup` and `openbaoAgent` off on dns-01, and `dns` and `openbaoAgent` on dns-02: an agent without a secret to fetch does not start. Caddy goes with `dns`, which turns it on. The modules stay in the
  repository until step 11. `openbaoUnseal` stays on dns-01; its module demands the trait `dns` today (`openbao-unseal.nix`) and gets an address of its own instead. It reads nothing from OpenBao, so the agent can go; the AppRoles go with their hosts, in steps 11 and 12. `bao.greyrock.io` stays in `/etc/hosts`, for the check before a reboot.
- [ ] In the same pull request: dns-01 and dns-02 leave `dnsClients` and the `home-dns` checks of both VPSs' Gatus (`nixos/modules/resolver.nix`), or both would alert, and the gateway's address list for DNS.
- [ ] Gone from the DNSEndpoint: `dns-01`, `dns-01-dns-sync` and `dns-02`. Nothing else goes.
- [ ] Docs: `docs/servers/README.md`, `docs/dns-records.md`.
- [ ] Owner's go. Merge. Watch `comin_deployment_info`.
- [ ] No client notices: the blackbox history of `10.1.25.22` has no gap. Port 53 is closed on `10.1.20.23` and `.25`.
- [ ] After task 5 the owner switches dns-02 off. Both hosts stay in the repository until they go, dns-02 in step 11 and dns-01 in step 12; of their disks only Caddy's state goes now. If dns-02's JetKVM loses power with it, `kvm-dns-02` leaves `jetkvm-cert-updater` in home-ops in the same pull request as the targets. dns-02's targets leave home-ops first, in task 4's pull request, or `TargetDown` fires; dns-01 keeps those of the machine and the unlocker.

## Task 4: the Technitium external-dns

One pull request, home-ops B, the same day. Until then it logs errors, since its server is gone.

`nix-config-dns` applies the DNSEndpoint with all the NixOS hosts' names, `bao.greyrock.io` too. If Flux prunes it, `externaldns-bind-crd` deletes those records
everywhere. Therefore the annotation of task 1, and:

- [ ] Move `nix-config-source.yaml` and `nix-config-webhook.yaml` to `external-dns/bind-crd/` with their annotations, and add them to its `kustomization.yaml`.
  Remove `external-dns/technitium/` and its Kustomization `externaldns-technitium`.
- [ ] Before the merge: `kubectl get kustomization nix-config-dns -o yaml` has the annotation, live. Do not merge otherwise.
- [ ] Merge. During it, once a second, from a DNS node or a pod, because the workstation may not ask there: `dig @10.1.25.45 bao.greyrock.io +short`. It never changes.
- [ ] After it: `nix-config-dns` is Ready and belongs to `externaldns-bind-crd`; the DNSEndpoint is as old as before; the serial did not jump; a push to nix-config
  still arrives (the Receiver's last event).
- [ ] The annotation comes off in step 11.
- [ ] In the same pull request: `prometheusrules/technitium-backup.yaml` and its entry go; every DNS target of dns-01 and every target of dns-02 goes; `.github/scripts/dns_conflict_check.py` and `docs/platform.md` name the new instances;
  `docs/monitoring/alerting.md`, `docs/apps.md`.
- [ ] The names of Gatus's checks on the VPSs and what `docs/monitoring/alerting.md` says of them still fit.

## Task 5: what lost its reader

Only when tasks 3 and 4 are good. What the backup needs goes with it in step 11.

- [ ] | Path | Revoke | When |
  |---|---|---|
  | `kv/hosts/dns-01/netbox-dns-sync` | the NetBox token, by its recorded name | now |
  | `kv/hosts/dns-01/technitium-dns-sync`, `kv/hosts/dns-01/technitium-backup` | sessions of a server that no longer runs | now |
  | `kv/cluster/technitium-external-dns` | the same | now |
  | `kv/hosts/dns-01/desec-caddy` | the token `caddy - dns-01` at deSEC, by the owner; its entry in home-ops `desec_tokens.py` goes | now |
  | `kv/hosts/dns-01/google-trust-services-eab-caddy` | nothing by itself | now |
  | `kv/hosts/dns-02/desec-caddy` | the token `caddy - dns-02` at deSEC, by the owner; its entry in `desec_tokens.py` goes | now |
  | `kv/hosts/dns-02/google-trust-services-eab-caddy` | nothing by itself | now |
  | `kv/shared/technitium` | the same as for `technitium-dns-sync` | now |
  | `kv/hosts/dns-01/technitium-backups-age` | nothing to revoke | step 11 |
  | `kv/hosts/dns-01/backblaze-b2-technitium-backups` | the B2 key, by the owner | step 11 |

- [ ] The owner deletes Caddy's state on dns-01, and on dns-02 before it is switched off, `sudo rm -r /var/lib/caddy`, once the unit is gone: the private key of `*.greyrock.io` and the ACME account's key are in it.
- [ ] For each: `git grep` finds no reader in either repository; then soft-delete.
- [ ] NetBox: delete the webhook `dns-sync dns-01`, and the event rule with it: nothing is left that it could call.
- [ ] An hour later: no failing ExternalSecret, no DNS alert.

## Record

- [ ] Date of the switch, which starts the week.
