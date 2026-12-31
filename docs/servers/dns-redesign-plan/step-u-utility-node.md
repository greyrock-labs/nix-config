# Step U: util-01, netboot and the OpenBao unlocker

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md), "The utility node", "Order". A side step: it belongs to none of the nine, but
[step 8](step-8-dns-01.md) waits for it.

**Needs the owner's go** before task 7, [as written there](#the-request). The owner also runs the install, and handles every key file and 1Password. **No agent reads the
vault `OpenBao`**, nor a key file on a host.

**Result:** util-01 serves the boot file and unseals the NAS's OpenBao. dns-01 does neither, and has no key or data of the unlocker.

**Start only when** the addresses of [step 2](step-2-dhcp-nodes.md), task 1 are in NetBox and its task 2 is live. After that at any time before step 8, except:

- not task 3 while step 2's Kea move is under way: from its task 5 to the end of its task 6. The change of `next-server` gives both Keas a new configuration, and a Kea
  that is alone then serves nobody for a minute;
- not tasks 5 to 8 while the NAS's change to DHCP (step 3, task 3) or a change to dns-01 is under way.

| Part | Task | Pull requests | After |
|---|---|---|---|
| Netboot | 1 The modules and the host | nix-config A, home-ops A | |
| | 2 The install | nix-config B | 1 |
| | 3 `next-server`, then off on dns-01 | nix-config C, D | 2 |
| Unlocker | 4 Module and VM test | nix-config E | 1 |
| | 5 The data and the keys | nix-config F, G | 2, 4 |
| | 6 Proof beside the running one | home-ops B | 5 |
| | 7 The NAS changes over | nix-config H, home-ops C | 6, the owner's go |
| | 8 dns-01 loses it | nix-config I | 7, with the NAS's full reboot |

---

# Part 1: netboot

## Task 1: the modules and the host

**Files:** `nixos/modules/dns/netboot.nix` and `openbao-unseal.nix` move to `nixos/modules/utility/`; `nixos/hosts/util-01/{default,hardware,disko}.nix`;
`nixos/hosts/dns-01/default.nix`; `flake.nix`; docs.

- [ ] The machine is an M720q, bought together with the second DHCP node's. The owner boots it with any Linux. Read there and write into [Record](#record): model, `ip -br link`, `lsblk -o NAME,SIZE,MODEL,SERIAL` and
  the disk's `/dev/disk/by-id/` name, UEFI, memory, `systemd-analyze has-tpm2` and `cat /sys/class/tpm/tpm0/tpm_version_major`. MAC and serial go in NetBox.
- [ ] The TPM version read is `2`, as the owner says. If not, stop and tell the owner.
- [ ] Neither module needs the trait `dns` or `mySystem.dns.address` any more: `mySystem.netboot.address` and `mySystem.openbaoUnseal.address`, both without a
  default. dns-01 sets both to its own address. Its generated units are the same as before, byte for byte: compare `netboot-tftp.service` and `openbao.service` in
  `nix eval`.
- [ ] util-01: traits `server`, `sshServer`, `comin`, `nodeExporter`, `smartctlExporter`, `netboot`. **No `openbaoAgent`**: what unseals OpenBao must not need it.
  If a module insists on the agent, change that module. `network.static` with the address from step 2, gateway `10.1.20.1`, `dns` dns-01 and dns-02, or `10.1.25.22` and dns-03 if
  step 7 is live by then, the four NTP servers. The disk as dns-02's, LUKS2 with `tpm2-device=auto`.
- [ ] `comin.deployDelay = 1800`, half an hour before the NAS. `autoReboot.schedule = "*-*-01/2 06:00:00"`. The NAS does not reboot by itself. From task 5 on,
  util-01 has the check `nas-openbao` of the unlocker's module: it reboots only while the NAS's OpenBao is up and unsealed.
- [ ] home-ops A: targets in `node-exporter`, `smartctl-exporter`, `comin`; `docs/overview.md`.
- [ ] Docs: `AGENTS.md` (the count of servers, the list), `docs/servers/README.md` (Hosts, deployment order, install, the table of roles), `docs/README.md`.
- [ ] Merge A. dns-01 does not change.

## Task 2: the install

The owner runs it. The agent writes the block from [Install (step 23)](../README.md#install-step-23), step 7: no AppRole, no `--extra-files`, every value filled in.

- [ ] A disk passphrase, `util-01 - Disk Recovery Key` in the owner's 1Password, given with `--disk-encryption-keys`; recorded in the table of
  [disk-encryption.md](../../migration/disk-encryption.md#what-it-gives).
- [ ] nixos-anywhere for `.#util-01`. It wipes the disk named in task 1: the agent states its model and serial again when asking.
- [ ] First boot; the Secure Boot keys; pull request B with `boot.secureBoot.enable`; then the rest of [secure-boot.md](../../migration/secure-boot.md#turning-it-on) and the TPM by
  [disk-encryption.md](../../migration/disk-encryption.md#4-first-boot-and-the-tpm).
- [ ] `comin_deployment_info` is `done`, no failed unit, a reboot needs no passphrase.

## Task 3: `next-server`, then off on dns-01

- [ ] The file from util-01, from a host on VLAN 10 **and** one on VLAN 20: `nix shell nixpkgs#tftp-hpa -c tftp -m binary <util-01> -c get netboot.xyz-snponly.efi`.
  Its SHA-256 equals that of the file from `10.1.20.23`, fetched the same way. office-crs309 routes both VLANs, so the router's rules do not
  apply (home-ops `docs/network/router-baseline.md`): if only VLAN 10 fails, look at util-01's firewall and at office-crs309.
- [ ] nix-config C: `next-server` in `kea-base.json`, subnets 10 and 20, is util-01's address. Merge when **both Keas are in `hot-standby`** and step 2's move is
  not under way. Each takes it by `config-set`, dhcp-02 (or dns-02, if Kea is still there) first; `hot-standby` again after each.
- [ ] A real machine on VLAN 10 or 20 boots over PXE to netboot.xyz's menu. The owner; no agent can see it. UEFI HTTP boot does not use this file.
- [ ] Two days later at the earliest, since a client may keep an old answer: nix-config D, trait `netboot` off on dns-01, UDP 69 closed there. The file no longer
  comes from `10.1.20.23`.
- [ ] Docs: home-ops `docs/network/dns-dhcp.md` ("Network boot", with the test's new address), `docs/network/router-baseline.md` ("Network boot"), `docs/overview.md`.

**Rollback:** before D, revert C. After it, revert D first.

---

# Part 2: the unlocker

## What can go wrong

**The dangerous state is a sealed OpenBao on the NAS and no unlocker that works.** Then nothing at home reads a new secret, and the owner has to rebuild an unlocker
from the break-glass copy. What follows from OpenBao 2.7.4's documentation and source:

| Fact | So |
|---|---|
| A running OpenBao on the NAS does not need the unlocker; a starting one does. When it cannot reach it, it exits and tries again every 5 seconds | The unlocker may stop for a moment as long as the NAS does not restart |
| Its snapshots, the ones in B2 too, are sealed with the transit key `nas-unseal` | The key moves with the data. It is never replaced or rotated here |
| nixpkgs sets `restartIfChanged = false` for `openbao` | A merge changes a file; the change happens at a restart, of the unit **or the machine**. After the merge of H any restart of the NAS uses util-01 |
| Raft knows its node by `node_id`, and the copied data knows only `dns-01`. `raft/peers.json` in the data directory, read once at the start and then deleted, replaces the members (documented as the manual recovery) | util-01 starts the first time with that file |
| The static seal takes a `previous_key` beside the `current_key`, and seals again with the current one | util-01's first start needs dns-01's static key once, encrypted to util-01's TPM |
| The NAS trusts the unseal CA, not one certificate, and its token is in the unlocker's data | Only the address changes on the NAS. Token file and CA file stay |
| The token is periodic, 768 hours, and is renewed only at the unlocker in use | util-01's copy of it lapses 32 days after dns-01's last renewal. Tasks 5 to 7 fit in two weeks, or the data is copied again |

| From | NAS's OpenBao unseals through | Must not restart | Way back |
|---|---|---|---|
| start to task 5 | dns-01 | nothing special | |
| task 5, while dns-01's `openbao` is stopped for the copy | **nobody** | **the NAS**, its `openbao` | start `openbao` on dns-01 |
| task 5 after it, and task 6 | dns-01 | nothing special | turn util-01's off; it has no user |
| H live, before the restart | util-01, already proven by task 6 | util-01 | revert H |
| the restart of the NAS's `openbao` | util-01 | util-01, dns-01 | the NAS's previous system, and restart `openbao`: dns-01 still runs |
| the NAS's full reboot | util-01 | util-01, dns-01 | the same |
| task 8 done | util-01 only | util-01 and the NAS together, as before with dns-01 | the break-glass backup of `nas-unseal` (home-ops `scripts/openbao/README.md`, "Restore check") |

## Task 4: module and VM test

nix-config E; nothing live changes.

- [ ] `mySystem.openbaoUnseal = { address; staticKey; previous; }`. `staticKey` is the number in the key's id, `<host>-<number>`; dns-01 sets `"2"`, so its unit
  stays the same. `previous` is null, or `{ id = "dns-01-2"; }`: then `previous_key_id` is that and `previous_key` the credential `previous.key`, from
  `/var/lib/openbao-unseal/previous.key.cred`.
- [ ] In `nixos/tests/nas.nix`, a third machine `util` beside `peer`, which is today's unlocker with `node_id` `dns-01`. A subtest `unlocker-move`, last in the file:
  - `peer`'s data is copied while it is stopped, `util` starts with `peers.json`, its own current key and `peer`'s as the previous one, and is unsealed; `peers.json` is
    gone; the log has `core.autoseal: upgrading`.
  - `util` without the previous key, restarted: unsealed.
  - The NAS's OpenBao pointed at `util`, `peer` off, the NAS rebooted: unsealed, and a value written before is there.
  - A snapshot taken before the move opens in a new instance that unseals through `util`.
  - The other way: the NAS pointed at `peer` again, unsealed.
  - Ownership: the module's `DynamicUser` can read the copied directory.
- [ ] If `peers.json` does not do it: a new, empty unlocker on util-01, `transit/restore/nas-unseal` from the break-glass backup, and a new token (home-ops
  `scripts/openbao/README.md`). That changes the NAS's token file too, so stop and tell the owner before going that way.
- [ ] Merge.

## Task 5: the data and the keys

All of it is the owner's; the agent writes each block with the values filled in and never sees a key. Files on the desktop are on tmpfs and deleted at the end.

- [ ] New, from home-ops `scripts/openbao/unlocker-keys.sh`: `static-key util-01`, and `cert util-01 <address>` with the unseal CA from 1Password. Stored in the
  vault as `Unlocker util-01 - static key`, `- TLS key` and `- TLS certificate` **before** they are used.
- [ ] On util-01 in `/var/lib/openbao-unseal` (0700): `tls.crt`; and with `systemd-creds encrypt --with-key=tpm2 --tpm2-pcrs= --name=<name>`, checked by
  `decrypt | cmp`, as in [OpenBao unlocker keys](../README.md#openbao-unlocker-keys): `tls.key.cred`, `static-1.key.cred`, and dns-01's static key as
  `previous.key.cred`. No trailing newline in a static key.
- [ ] The copy. The NAS's OpenBao is unsealed, no deployment is waiting on the NAS or dns-01, nobody restarts the NAS. One block: stop `openbao` on dns-01; `tar` of
  `/var/lib/private/openbao` over SSH to a file on util-01's tmpfs; SHA-256 of both ends equal; start `openbao` on dns-01. It took: write it down.
- [ ] dns-01's unlocker is unsealed (`vault_core_unsealed{openbao="unlocker"}` is 1), and `openbao-backup` on the NAS, started by hand, logs
  `unlocker certificate valid until`. **Only now** may the NAS restart again.
- [ ] On util-01: unpack to `/var/lib/private/openbao`, and write `raft/peers.json` there: `[{"id": "util-01", "address": "<util-01>:8201", "non_voter": false}]`.
- [ ] nix-config F: trait `openbaoUnseal` on util-01, `staticKey = "1"`, `previous.id = "dns-01-2"`. Merge. After util-01's deployment: `sys/seal-status` says
  `sealed false`; the log has the recovery of `peers.json` and `core.autoseal: upgrading` for the recovery and the stored keys; the file is gone.
- [ ] nix-config G: `previous` null. Merge, then the owner restarts `openbao` on util-01: unsealed with its own key alone. The owner deletes `previous.key.cred` and the archive.
- [ ] A full reboot of util-01: unsealed by itself.
- [ ] Port 8200 on util-01 answers the NAS and nobody else; 9201 answers the cluster.

**Rollback:** `openbaoUnseal` off on util-01, delete its data and files. The NAS never knew it.

## Task 6: proof beside the running one

The restore drill does just what a restarting NAS would do, with a throwaway OpenBao on the NAS: it unseals through the unlocker, restores a real snapshot, and unseals
again with the root key in it.

- [ ] home-ops B: `scripts/openbao/nas-restore-check.sh` takes `SEAL_ADDRESS`; when it is set it replaces `.seal.transit.address`, otherwise nothing changes.
  Documented in `scripts/openbao/README.md`, "Restore drill".
- [ ] From the NAS: `openssl s_client -connect <util-01>:8200` with `/var/lib/openbao-seal/unseal-ca.crt` and `-verify_return_error` succeeds, and with `-verify_ip <util-01>` too.
- [ ] The owner fetches the **oldest** snapshot in B2, made before the move, decrypts it to `/run/openbao-restore.snap` on the NAS, and runs the drill with
  `SEAL_ADDRESS=https://<util-01>:8200`. It ends `restore check passed`. While it runs, util-01's unlocker logs the requests, or its request metric rises; so it was
  not dns-01 that answered.
- [ ] The same with last night's snapshot.

The first drill also renewed the token in util-01's copy. **If one fails:** the NAS stays with dns-01. Find out why; nothing is in danger.

## Task 7: the NAS changes over

### The request

> The NAS's OpenBao will unseal through util-01 instead of dns-01. util-01 has already opened snapshots of *dates* on the NAS. The agent merges the change; you run a
> restart of `openbao` on the NAS, some seconds in which no secret can be read, and a day later a full reboot of the NAS, with everything on it away for some minutes:
> S3, NFS, the registry, `bao.greyrock.io`. During both, dns-01 and util-01 stay up. If it stays sealed, you go back to the previous system with one command, and
> dns-01 unseals it. `OpenBaoDown` fires after ten minutes, `OpenBaoSealed` after five; the reboot fires the NAS's own alerts.

- [ ] The owner's go, with the time of both. Not between 03:00 and 09:00 UTC, when the NAS's night jobs run.
- [ ] Just before: both unlockers `sealed false`; last night's snapshot is in B2; no reboot or deployment is due on dns-01, util-01 or the NAS in the next two hours.
- [ ] nix-config H: `unlocker` in `nixos/modules/nas/openbao.nix` is `addresses.util-01.address`, which the seal and the backup's certificate check both use; the
  comments and the names of the 1Password items there. Merge. The NAS deploys after an hour, or at the owner's `sudo comin confirmation accept`. OpenBao does not
  restart.
- [ ] The configuration on disk has util-01's address. The owner: `sudo systemctl restart openbao` on the NAS. `bao.greyrock.io/v1/sys/seal-status` is
  `sealed false`, type `transit`, within a minute.
- [ ] **If not, within two minutes:** the owner goes back to the NAS's previous system, also as the one that boots, and restarts `openbao`:

  ```fish
  sudo nix-env --profile /nix/var/nix/profiles/system --set <previous system>
  and sudo <previous system>/bin/switch-to-configuration switch
  and sudo systemctl restart openbao
  readlink -f /run/current-system /nix/var/nix/profiles/system
  ```

  `test` alone would not do: comin has made H the default at boot (`nixos/modules/comin.nix`). Both links must show the previous system. Then revert H at once, and **no reboot of the NAS until
  the revert is deployed**, because comin may deploy H again when it starts. An agent writes these commands, with the path filled in, **before** the restart.
- [ ] A secret is read through it (an ExternalSecret synced now), `openbao-backup` started by hand ends well and logs `unlocker certificate valid until`, with the new
  certificate's date.
- [ ] home-ops C: `scrapeconfigs/openbao.yaml` (the target of `openbao="unlocker"`), the texts in `prometheusrules/openbao.yaml`, the instance in
  `scripts/openbao/alert-tests.yaml`, `docs/network/dns-dhcp.md` ("OpenBao unlocker"), `docs/nas/README.md`, `docs/monitoring/{README,alerting}.md`,
  `docs/backups/restore-from-b2.md`, `docs/overview.md`, `scripts/openbao/README.md` (host, address and item names in every command). The rule for reboots reads:
  **util-01 and the NAS never restart together.**
- [ ] After a night: the owner reboots the NAS, with dns-01's unlocker **stopped but in place** (`systemctl stop openbao` there), so that only util-01 can have done it.
  Unsealed by itself. If not: start dns-01's, and go back as above.

## Task 8: dns-01 loses it

Only after the reboot in task 7.

- [ ] nix-config I: trait `openbaoUnseal` off on dns-01, and its address option; the user, port 8200 and 9201 and the check `nas-openbao` go with it.
  `docs/servers/README.md` (roles, "OpenBao unlocker keys", dns-01's install notes), `docs/servers/nas.md`, `AGENTS.md` if it names it. Merge.
- [ ] dns-01 has deployed I (`comin_deployment_info` has its commit and `done`), and `systemctl status openbao` there says there is no such unit. Not before that:
- [ ] The owner, on dns-01: delete `/var/lib/private/openbao` and `/var/lib/openbao-unseal`. State once more before it: util-01 unsealed the NAS after a full reboot
  on *date*, and the break-glass backup of `nas-unseal` is in the vault.
- [ ] The owner, in the vault `OpenBao`: delete `Unlocker dns-01 - static key`, `- TLS key` and `- TLS certificate`; rename `- init`, `- nas-unseal backup` and
  `- seal token` to `Unlocker util-01 - …`, because their contents moved with the data. The names in home-ops' "Break-glass items" and in this repository follow,
  which task 7's pull requests may already have.
- [ ] `git grep -n -i -E 'unlocker|10\.1\.20\.23:(8200|9201)'` in both repositories: nothing still puts it on dns-01.
- [ ] An hour later: no alert, `vault_core_unsealed` is 1 for both.

**Rollback:** none by revert, the data is gone. A lost unlocker is rebuilt from the break-glass backup.

## Results

| What | Where | Blocks | Result |
|---|---|---|---|
| TPM 2.0 on util-01 | the machine | the install | |
| The boot file from VLAN 10 and VLAN 20; a machine boots | live | task 3, D | |
| The copied data starts as node `util-01`; the static key is replaced | VM; util-01 | task 6 | |
| An old and a new snapshot open through util-01 | live | task 7 | |
| The NAS unseals after a restart of `openbao`, and after a full reboot with dns-01's stopped | live | task 8 | |

## Record

- [ ] util-01: address, model, interface, MAC, disk, TPM.
- [ ] The day the unlocker moved. Step 8 reads this line.
- [ ] The static key's id, the certificate's end, the day of the last copy. No value, hash or fingerprint.
