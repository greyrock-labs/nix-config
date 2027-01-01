# Step 12: OpenBao goes

Part of the [plan](../dns-redesign-plan.md). What exists already is in its ["Where we are"](../dns-redesign-plan.md#where-we-are) and in the [record](built.md).

**Now:** OpenBao on the NAS holds every secret, and dns-01 unlocks it after a restart. From step 1 on sops and 1Password work beside it.

**After it:** no OpenBao, no unlocker, and dns-01 is a spare. This ends the plan.

**Start when** step 1 is done, for tasks 1 to 3: they may run beside steps 2 to 11, never on a day one of those changes the same host. Task 4 comes last, after step 11, tasks 4 and 6.

**Needs the owner's go** for task 4.

## Task 1: The hosts of today

- [ ] Before each host's pull request: its key is made as the [secrets page](../secrets-plan.md#the-age-keys) and is in the owner's 1Password, and the owner puts it at `/var/lib/sops-nix/key.txt`, root, 0400. Its public part (`age-keygen -y`) is the one in `.sops.yaml`. These hosts are not reinstalled, so nothing else brings the key, and without it the host loses all its secrets at the switch.
- [ ] One pull request per host or pair, in this order: tailscale-exit-01 if it reads any, resolver-02, resolver-01, fluxer, public-edge, the NAS. dns-01 and dns-02 do not move: their secrets end with Technitium, in steps 10 and 11, which is why OpenBao runs until then.
- [ ] For each: the file's value equals OpenBao's by hash, compared without printing either; the host runs a day on it; then its OpenBao path is soft-deleted, and its AppRole and policy go.
- [ ] What the cluster writes for the NAS today (`kv/cluster-push/pocket-id-rustfs` and `pocket-id-zot`, two of the six PushSecrets, made by Pocket ID) needs another way, because nothing writes into this repository by itself. Decide it when reading how those two are made.
- [ ] What hosts and the cluster both read (`kv/cluster/{crowdsec,gatus,pushover,pushover-gatus,gatus-fluxer-backup-heartbeat}`), and what two hosts share (`kv/shared/public-edge-acme`, public-edge and fluxer): each is looked at, and is either one of the accepted exceptions in two places, or gets a credential of its own.
- [ ] The VPSs' way to OpenBao through the tunnel goes: the entry in `/etc/hosts` and the address in `AllowedIPs` (`nixos/modules/wg-home.nix`), and the gateway's four rules that let the tunnels reach `10.1.25.21` on 443. Without the last a VPS that is broken into still reaches everything the NAS serves there.

## Task 2: The cluster

- [ ] home-ops, 43 files with an ExternalSecret and 21 HelmReleases with `externalSecrets:` in their values on 2027-01-01, in groups, the least important first. The values by hash, as above.
- [ ] The other four PushSecrets: agentgateway's two clients, `recyclarr` and `bookorbit`. The last two make a value, store it only if there is none, and read it back: in an empty vault they would make new ones, for BookOrbit another key for its logins. So their values are copied first. Connect's token may write to the vault Kubernetes for them.
- [ ] Talos's rendering, which reads `kv/admin/talos`: the recipe `template` in `.justfile` sends every template through `scripts/openbao/inject.py`, which needs a successor.
- [ ] **Scripts and runbooks that read OpenBao themselves** move with the paths they read, before those are soft-deleted: `git grep -E 'bao kv|bao\.greyrock|openbao'` in both repositories. Among them here `scripts/rustfs-setup.sh`, which would take a missing path for a new app and make a new key, and `docs/backup.md`; in home-ops `docs/backups/restore-from-b2.md`, `docs/network/tools/desec_tokens.py` and `docs/fluxer.md`.
- [ ] A day after each group: no ExternalSecret fails, and 1Password shows no refused request.
- [ ] After the last group the ClusterSecretStore `openbao` goes: it logs in to check itself, and task 4 waits for two weeks without logins.

## Task 3: The workstations and the agent

- [ ] `nixos/home/private.nix`, `home-secrets-sync.sh`, `claude-tank-setup` and mise's `credential_command` read 1Password. The agent's GitHub token, SSH key and its key for the reservations are in its vault.
- [ ] `AGENTS.md` in both repositories, home-ops `.agents/instructions/openbao.instructions.md` and the owner's own instructions for agents say where secrets are now. `AGENTS.md` here lists the agent's one service account among the accepted exceptions.

## Task 4: OpenBao goes

**Needs the owner's go.** After [step 11, task 4](step-11-clean-up.md#task-4-a-week-after-step-10), and after its [task 6](step-11-clean-up.md#task-6-what-is-not-in-the-cluster-leaves-greyrockio): this step deletes the DNSEndpoint, and external-dns with it every name that is still in there, `s3` too.

- [ ] **Every path that is left is on a list**, with its new place or "revoked". Some have no machine that reads them, so tasks 1 to 3 do not meet them: the VPSs' WireGuard keys (`kv/ansible/<host>/wireguard-mikrotik`), `kv/workstation/fluxer-backups-age`, the keys of the desktops' backups (`kv/workstation/rustfs-s3-restic-*`, `backup-*`),
  `kv/hosts/home-assistant/desec-letsencrypt`, `kv/admin/*`. Without an age key its backups cannot be opened again. Nothing is stopped before the list is done and the owner has read it.
- [ ] For two weeks nothing but the owner, its backup and the CronJob `openbao-kv-purge` has logged in (the audit log, or its request metrics).
- [ ] home-ops, first: everything that would fail only because OpenBao is off goes, or a real failure is lost among it: the NAS's target in the scrape job `openbao`, `OpenBaoSnapshotMissing` and `OpenBaoUnlockerCertExpiring`, which both read what the NAS's backup writes, `openbao-kv-purge` with its rule, and `https://bao.greyrock.io` in blackbox's `probes.yaml`. `OpenBaoSealed`, `OpenBaoDown` and `OpenBaoAuditFailing` stay for the unlocker's target, until dns-01 goes.
- [ ] When OpenBao is turned off (the next box), its site `bao` goes, and with it the last name in the DNSEndpoint `nix-config` (`s3` has one in home-ops since [step 11, task 6](step-11-clean-up.md#task-6-what-is-not-in-the-cluster-leaves-greyrockio)), and all that carries it goes. home-ops **before** OpenBao is turned off, because the check there refuses an empty file, and its CI would fail on every pull request: `dns_conflict_check.py` with its job `dns-conflicts` in `ci.yaml`, which compares with this file and nothing else; the Flux source `nix-config`, `nix-config-dns` and the Receiver; `docs/platform.md`, `docs/apps.md` and `docs/operations.md`.
  Its secret `nix-config-webhook` then has no reader: the owner deletes the push webhook on `greyrock-labs/nix-config` at GitHub, and its item in 1Password goes. Here, in the pull request of the next box or right after it: `kubernetes/dns/`, `nixos/dns-endpoint.nix`, `mySystem.dnsRecords` and the option `dns` of `internal-caddy.nix`, which sets it, `scripts/dns-records.sh`, `scripts/ci-dns-records.sh` with its step in `ci.yaml`, `lib.dnsEndpoint` and the check `dns-records` in `flake.nix`, and `docs/dns-records.md`, whose readers learn of the static list; `docs/README.md`, `docs/ci.md` and `docs/dependencies.md` point at it.
- [ ] While OpenBao still runs, because afterwards nothing can: dns-01's `secret_id` is revoked, `kv/admin/approle/dns-01` soft-deleted, and its role, policy and entry in `nixos_hosts.yaml` go. Its agent is off since step 10, and the unlocker does not use them.
- [ ] nix-config: OpenBao and its backup are turned off on the NAS, its data stays. By pull request, because the next deployment would start a service that was only stopped. Another week: nothing failed.
- [ ] Then off for good, in both repositories: the NAS's `openbaoServer` and its backup, the unlocker on dns-01 and then that host (`nixos/hosts/dns-01`, `addresses.nix`, the static list), the agent module, `bao.greyrock.io` in `/etc/hosts`, dns-01's scrape targets and probes in home-ops before it is switched off, the login at Pocket ID, `scripts/openbao/` with its job `openbao-host-policies` in `ci.yaml` and that job's entry under `build-success`, and the documents.
- [ ] dns-01 is switched off; if its JetKVM loses power with it, `kvm-dns-01` leaves `jetkvm-cert-updater` first.
- [ ] 30 days later, all at once and by the owner, because one part cannot be read without the others: OpenBao's data on the NAS (`/mnt/tank/apps/openbao`, `/var/lib/openbao-seal`, and the ZFS snapshots that hold them), the backup's B2 key and bucket, dns-01's disk with the unlocker's data, and the items in the vault `OpenBao`. dns-01 is a spare from then on.
- [ ] home-ops' bootstrap and `docs/cluster-rebuild.md` are brought to the finished setup, once, here: in `kubernetes/bootstrap/`, the hook in `helmfile/apps.yaml` applies the 1Password store and Connect's login in place of OpenBao's store; in `mod.just` the stage `dns` loses Technitium, `dns-sync` and the download of the DNSEndpoint, and `network_apps` loses NetBox.
- [ ] The plan is closed, once step 11 is done too: every sentence of the [design](../dns-redesign.md), the [router](../gateway.md) and the [secrets](../secrets-plan.md) page is read against what runs, and corrected. `AGENTS.md`, `docs/README.md` and `docs/servers/README.md` lose dns-01 and the open plan.
