# Secrets: sops for the hosts, 1Password for the cluster

Where secrets are once [the plan](dns-redesign-plan.md) is done. The owner decided the direction on 2027-01-01. Until a host or app has moved, [the plan](dns-redesign-plan.md#where-we-are) says where its secrets are. How to get there: [step 1](dns-redesign-plan/step-01-sops.md) and [step 12](dns-redesign-plan/step-12-openbao-off.md).

## At a glance

| Who reads secrets | From |
|---|---|
| The NixOS hosts | Files in this repository, encrypted with [sops](https://github.com/getsops/sops) for the hosts that need them |
| The cluster | 1Password, through a Connect server in the cluster |
| The agent, on both workstations | 1Password, its own vault |
| The desktops | 1Password, with the owner's login ([home](../migration/home.md#personal-data-and-secrets), [backup](../backup.md)) |

As zariel has it. There is no secret server at home that everything waits for, so no unlocker and no backup of it.

## 1Password

The owner's account is a Families plan with four vaults:

| Vault | Holds | Who reads it |
|---|---|---|
| Private | The owner's own logins | The owner |
| Infrastructure | Infrastructure secrets, disk recovery keys, the hosts' age keys, Talos's secrets, what the desktops read | The owner |
| Kubernetes | Everything the cluster uses | Connect, and the agent, which may write too (owner) |
| Agent | The agent's GitHub token, SSH key and key for the reservations | The agent, which cannot write there: the owner stores what changes |

- **Connect** has no limit on requests, except when it fetches something for the first time ([Connect](https://www.1password.dev/connect/)).
- **Only the agent has a service account.** A Families plan allows 1,000 requests a day for all service accounts together ([limits](https://www.1password.dev/service-accounts/rate-limits/)), so no host, CI job or cluster gets one, and the agent reads in batches.
- It is one account, `claude-code`, for both workstations: an accepted exception to "one credential, one consumer" (owner). Its token is in each workstation's keyring.
- An account's rights are per vault and cannot be changed later ([docs](https://www.1password.dev/service-accounts/get-started/)). The agent does not get Infrastructure, which has every disk and host key.

## Files in this repository

- One file per secret, `secrets/<host>/<name>.yaml`, encrypted for the hosts that use it and for the owner. A key with two ends on two hosts is one file for both.
- A module names a value by its path in OpenBao, and the file follows from it: `hosts/<host>/<name>` is `secrets/<host>/<name>.yaml`, any other path the file of the same last part in the host's own directory. The keys in the file are those of OpenBao (`nixos/modules/secrets.nix`).
- `.sops.yaml` has every public key under `keys`, and one rule per host with `key_groups`. sops reads it only when it makes a file: after a change to a rule, `sops updatekeys <file>`. If that took a key out, `sops rotate -i <file>` too, because the file keeps its data key otherwise, and replace the secrets at their issuers: the old key opens every version in the history.
- Who issued a value, under which name, and what uses it is recorded in the document of its host, for the NAS in [nas.md](nas.md#credentials), for the VPSs in the [servers' README](README.md#what-the-vpss-read).
- To add one, with its rule in place: `sops encrypt --filename-override secrets/<host>/<name>.yaml --output secrets/<host>/<name>.yaml /dev/stdin`, with the plain YAML on standard input, so it is never on a disk. Quote every value: sops-nix takes only text, and one number in a file leaves the host without any of its secrets. Write no comment into an encrypted file; sops leaves it readable. CI refuses both, and a key that is there twice.
- The agent can add or replace a file and cannot read one. The one exception is the DHCP reservations ([why](dns-redesign.md#reservations)).
- Every secret still has one consumer, is recorded, and is revoked when its reader goes. "Stored at" in its record is the file, or the item and field in 1Password. Deleting a file does not take it out of the history, so **revoking at the issuer is what counts**.

## The age keys

The repository is public, so an encrypted file can be kept today and opened when the key's mathematics is broken. All keys are therefore age's hybrid ones (ML-KEM-768 with X25519), which begin with `age1pq1`.

| Key | Opens | Kept |
|---|---|---|
| One per host | That host's files | On the host, `/var/lib/sops-nix/key.txt`, for root; and in the vault Infrastructure, so a reinstall gives the same one |
| The owner's | Every file | 1Password only, item `sops - owner age key`, for a lost host key. Made by the owner with `age-keygen -pq` |
| The agent's | `secrets/gateway/reservations` and nothing else | 1Password, `op://Agent/agent-age-reservations/age_key`. In use on tmpfs only |

- **Not the SSH host keys**, which sops-nix and zariel use: they are not safe this way. `sops.age.sshKeyPaths` and `sops.gnupg.sshKeyPaths` are empty lists.
- **One classical key among a file's recipients undoes it, and sops does not warn.** So CI refuses a recipient that does not begin with `age1pq1`, a file with another kind of key, a file whose recipients differ from its rule in `.sops.yaml`, and the agent's key on any other file than the reservations. `scripts/check-sops.py` does it, in the lint; the key named `agent` in `.sops.yaml` is the agent's. The reservations have to be sops' `binary` form, or their names would be readable.
- A host's key is made on tmpfs with `age-keygen -pq`. nixos-anywhere gets it with `--extra-files`.
- The VPSs' disks are not encrypted, so their provider could read their key. A VPS's key opens only that VPS's files.
- **A key that leaked** means that every secret it ever opened is replaced at its issuer, the ones in the history too.

Tried on 2027-01-01 with throwaway keys (age 1.4.0, sops 3.13.3, both from `nixpkgs-stable`): a file for two such keys opens with either and not with another; a classical key added to it opened it, without a word from sops.

Proven in a VM the same day (check `sops`, `nixos/tests/sops.nix`): a host with such a key has its secrets at boot without a network, a file for another host does not open and the old files stay, a changed secret restarts its unit alone, and a running host goes from the OpenBao agent to sops. sops-nix removes the agent's `/run/secrets` itself. It would do so with `dry-activate` too, so the module leaves it out of that.
