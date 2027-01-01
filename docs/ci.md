# CI

Two workflows run on every pull request and in the merge queue: `CI` (`.github/workflows/ci.yaml`) and `Docs check`. The ruleset on
`main` requires `Build Success` and `Docs updated`. A skipped job counts as passed.

## What runs

The job `changes`, on a GitHub runner, decides with `scripts/ci-changes.sh` whether the job `Flake check` runs. It names only what may be
skipped, so a file nobody thought of gets a full run:

- Only Markdown or Renovate's configuration (`.renovaterc.json5`, `.renovate/*.json5`) changed.
- A merge group has exactly the files the pull request was tested with.

`Flake check` runs on `nix-config-runner` in the home cluster ([cache](cache.md#where-it-is-used)). It is one job because there is one
runner, and a second job would wait for the first. Its steps, in order:

| Step | Script | Notes |
| --- | --- | --- |
| Package hashes, DNS records | `ci-package-hashes.sh`, `ci-dns-records.sh` | A change is committed to the pull request and the rest is left to that commit's run ([package hashes](dependencies.md#package-hashes)) |
| Lint | `flake-lint.sh` | The flake check `lint` (`nixos/tests/lint.nix`): `nixfmt`, `shellcheck`, `actionlint` and the tests of `ci-changes.sh`, the identity guard, `home-secrets-sync.sh`, the OpenBao agent's install hook, `kea-sync.py`, `dns-sync.py`, `static-records.py` (BIND), `compare-kea-leases.py` and `check-sops.py`; then `check-sops.py` itself on `secrets/` and `.sops.yaml` ([what it refuses](servers/secrets-plan.md#the-age-keys)) |
| Evaluate and build | `ci-flake.sh` | Every host and package, pushed to the cache. When `flake.lock` or the comparison's scripts change, also each host's package changes, as a comment |
| VM tests | `flake-vm-tests.sh` | `limine`, `limine-server`, `nas`, `knot`, `dhcp`, `dns` and `sops` (`nixos/tests/`), with `/dev/kvm` of the runner's node |

The lint runs every time (6 s). Nix runs a VM test only when something in it changed: mostly `flake.lock`, the NAS, the boot
modules, Kea, BIND, the DNS node and `nixos/modules/secrets.nix`. PRs 8 to 10 left both unchanged. They come last, so the hosts are in the cache even when one fails. Measured on
todds-workstation on 2026-12-29, builds included: `limine` 83 s, `nas` 148 s, and 8 s for both when nothing changed. `dns` takes nine minutes
(2026-12-31, five machines, about 7.5 GB of memory), `sops` 20 seconds (2027-01-01).

`dhcp-move` is a check that CI does not run: it rehearses the move of Kea to two DHCP nodes, which [the gateway](servers/gateway.md) has replaced in the plan, and takes a quarter of an hour.
By hand: `NIX_KVM=1 scripts/nix-in-container.sh build -L --no-link .#checks.x86_64-linux.dhcp-move`.
It goes in [step 2, task 1](servers/dns-redesign-plan/step-02-adapt.md#task-1-one-kea-and-one-bind-on-the-gateway).

`fan.sh` (NAS), `openbao-install.sh`, `wait-for-config-and-address.sh` (Kea), `bind-zones.sh` (BIND), `shared-address.sh` (DNS node) and `home-secrets-sync.sh` are not in the lint's `shellcheck`: `writeShellApplication` runs `shellcheck` on them when it builds them. Not tested on a
change to the script itself: `update-package-hashes.sh`, which does something only when a package's version or `flake.lock` changes.

The scripts under `scripts/` run the same way locally, but not in a linked git worktree: `nix-in-container.sh` copies the directory, and a
worktree's `.git` points outside it. Use a clone there.

A pull request that branched off before a script or check used by the workflow existed fails until it is rebased: the job checks out the
branch, but GitHub takes the workflow from the merge with `main`.

## Merge queue

A pull request's own run tests its branch. When `main` moved since, the merge is something nobody tested, and comin deploys it. With the
merge queue, GitHub makes the merge commit first, runs both workflows on it and moves `main` only when they pass. When `main` did not
move, the files are the ones already tested and `Flake check` is skipped.

The queue's branch can't be changed, so a merge that would need a new package hash or DNS record fails there: rebase the pull request, and its
own run makes the commit.

A merge group runs with the cache's push rights and the commit App's secret, also for a pull request from a fork, whose own run has neither. So queue a
fork's pull request only after reading it, as before any merge: what it changes runs on the hosts minutes later.

The queue is a rule of the ruleset `Main`, which only the owner can change. The workflows work with and without it. Its settings are part of
how the skipping works, so keep them:

- `merge_method` `SQUASH`, `max_entries_to_merge` 1 and `grouping_strategy` `ALLGREEN`: `ci-changes.sh` compares a merge group with its first parent, so
  a group has to be one commit, and each has to pass by itself. With rebase, a pull request that ends in a Markdown commit would skip the build.
- `max_entries_to_build` 1: there is one runner.
- `check_response_timeout_minutes` 180: longer than the job's 90 minutes plus a wait for another pull request's job. RustFS (`pkgs/rustfs`) compiles for 67 minutes (todds-workstation, 8 cores, 2026-12-30).
  When a `flake.lock` update changes it, a run that is cut off needs `timeout-minutes` at 180 once, until the cache has it.
