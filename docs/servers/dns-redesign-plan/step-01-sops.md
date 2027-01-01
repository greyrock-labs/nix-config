# Step 1: sops for the hosts, 1Password for the cluster

Part of the [plan](../dns-redesign-plan.md). What exists already is in its ["Where we are"](../dns-redesign-plan.md#where-we-are) and in the [record](built.md).

**Before it:** every host and the cluster read OpenBao on the NAS, and nothing of sops or Connect existed.

**After it:** a host can read its secrets from sops, and the cluster can read 1Password beside OpenBao. Nothing has moved yet. The router and the three DNS nodes start on sops and never get an AppRole.

**From the owner:** the vault Agent, one service account, Connect's login, and the age keys in 1Password. What the end looks like: [secrets](../secrets-plan.md).

## Task 1: sops, and Connect

- [x] `sops-nix` as a flake input, pinned. A small module sets `age.keyFile` and the two empty lists. `.sops.yaml` with the owner's key. The check in CI that refuses a recipient that does not begin with `age1pq1`, a file with any other kind of key (`pgp`, `kms`), and a file whose recipients are not exactly those of its rule in `.sops.yaml`: sops reads the rules only when it makes a file. Shown failing once for each. 2027-01-01: `scripts/check-sops.py`, run by the lint; `scripts/test-check-sops.py` has each fault, 12 tests pass. The input is pinned by `flake.lock`, since sops-nix has no releases.
- [x] A VM test `sops`, named in `flake.nix`, `scripts/flake-vm-tests.sh`, `docs/ci.md` and `AGENTS.md`, or CI never boots it: a host with such a key gets its secret at boot with no network; a file for another host does not open; a service restarts when its secret changes. sops-nix documents hybrid keys, but nobody here has used one on a host: this test is the first. And a running host that goes from the OpenBao agent to sops, as step 12 does: both use `/run/secrets`, which the agent's module makes a directory. 2027-01-01: `nix build .#checks.x86_64-linux.sops` passes, 20 seconds.
- [x] The modules that read a secret take it from either place, so hosts move one at a time. 2027-01-01: `mySystem.secrets` (`nixos/modules/secrets.nix`). The agent's 30 files on the seven live hosts were compared before and after: same place, contents, owner, mode and units. The deployment restarts every agent, whose templates now fetch each value by itself, and zot once, because the units that wait for two of its files have other names. All seven also evaluate with the trait `sops` in place of `openbaoAgent`.
- [x] The owner makes the vault Agent beside Private, Infrastructure and Kubernetes, and decides whether the agent may read Kubernetes: it may, and write too (owner, 2027-01-01). 2027-01-01: the agent's account lists exactly the vaults Agent and Kubernetes; an item was made, read and deleted in each. Who reads what, and why only the agent gets a service account: [secrets](../secrets-plan.md#1password).
- [x] The agent's first credential, the service account's token, cannot lie in the vault it opens. The owner makes it: **one service account, `claude-code`, for the agent on both workstations** (owner, 2027-01-01, an accepted exception to one credential per consumer). It is kept in each workstation's keyring, as the AppRole's two values are today. Recorded below. 2027-01-01: `op` with the token from the keyring works on todds-workstation; the owner stored it on todds-desktop.
- [x] Connect's credentials file and its token, made by the owner: named `home-ops-connect`, kept in Infrastructure, used by Connect and the ClusterSecretStore. The token gets the vault Kubernetes alone, read and write: step 12, task 2 writes through it, and a token's vaults cannot be changed later. Recorded below and in home-ops#138.
- [x] Connect in the cluster, as zariel's `k8s/apps/external-secrets/onepassword`, with a ClusterSecretStore beside OpenBao's. 1Password names no request limit for it, except when it fetches something for the first time ([Connect](https://www.1password.dev/connect/)). 2027-01-01: [home-ops#138](https://github.com/greyrock-labs/home-ops/pull/138). Connect speaks plain HTTP inside the cluster (owner).
- [x] Tried: the cluster starts with 1Password unreachable. The pages do not say whether Connect then answers from its copy. The Secrets in the cluster stay as they are either way. 2027-01-01, with its way to the internet blocked: see the record.

## Record

Done on 2027-01-01.

| Name at the issuer | Issuer | Stored at | Used by |
|---|---|---|---|
| Service account `claude-code` (vaults Agent and Kubernetes, read and write) | 1Password | Vault Infrastructure, item `Service Account Auth Token: claude-code`; the keyrings of todds-workstation and todds-desktop | The agent, on both |
| Connect server `home-ops-connect`: its credentials file | 1Password | Vault Infrastructure, item `home-ops-connect Credentials File`; a Secret in the cluster | Connect |
| Connect token `home-ops-connect` (vault Kubernetes, read and write) | 1Password | Vault Infrastructure, item `home-ops-connect Access Token: home-ops-connect`; a Secret in the cluster | The ClusterSecretStore |

**While 1Password is unreachable** a running Connect still answers for an item it has read before. After a restart in that time it answers nothing, and it recovers by itself when 1Password is back. The Secrets in the cluster stay in every case.
