# Repository instructions

Canonical, agent-independent policy; `CLAUDE.md` is a symlink to this file. It is loaded in every session: keep it short, put
detail in `docs/`. Personal preferences, credentials and permissions belong in user-level config.

A NixOS flake for three desktops (todds-desktop, todds-workstation, and andys-desktop, not installed yet; home-manager for each
user) and eight servers (tailscale-exit-01, dns-01, dns-02, resolver-01, resolver-02, public-edge, fluxer, nas). comin on every
machine polls `main` and switches to it: **a merge is a live deployment**.

## Documentation

Nothing has to be read before starting. [docs/README.md](docs/README.md) is the index; look up only the section a task needs.
`docs/servers/README.md` and `docs/servers/nas.md` are very long, mostly the record of a finished move: list the headings
(`grep -n '^#' <page>`) and read one section, never the whole page. Two plans are open: installing andys-desktop
(`docs/migration/README.md`), and the NixOS router, DNS without Technitium and secrets without OpenBao, which are one plan in 12 steps
(`docs/servers/dns-redesign-plan.md`, one session per step).

## Project conventions

- The repository is public: never commit credentials, keys, tokens, resolved secrets or personal data. Internal hostnames and
  private addresses are fine. Servers get their secrets from sops files in `secrets/`
  ([how](docs/servers/secrets-plan.md#files-in-this-repository)); only dns-01 and dns-02
  ([servers](docs/servers/README.md#secrets)) still read OpenBao. The desktops' and the agent's are in 1Password ([home](docs/migration/home.md#personal-data-and-secrets)).
- One credential, one consumer: a token, API key or other credential has exactly one app, host or purpose, unless the owner says
  otherwise for that case. The pull request that starts using one records its name at the issuer, the issuer, where it is stored and
  what uses it; never the value, a hash or a prefix. Accepted exception: every Gatus is one Pushover application, so they all have
  the same token, from `pushover-gatus` in the vault Kubernetes or in `secrets/<host>/`; never mint one per host.
  The other one: the agent has one 1Password service account, `claude-code`, and one of each credential in its vault, for all of the owner's machines.
- No stale secrets: when a change leaves a secret without a reader, the same task revokes it where it was issued (Cloudflare
  tokens by the owner in the dashboard, Technitium tokens in its sessions), soft-deletes the OpenBao path (mandatory), checks that
  what used it stays healthy and records it. Never leave it as a leftover to mention. No hard delete: home-ops' CronJob
  `security/openbao-kv-purge` does that after 30 days.
- A host directory holds hardware and a list of enabled features; the features live in modules. Per-machine differences are
  explicit host traits, never hostname checks in modules.
- `nix fmt` is the only formatter; do not reorder unrelated code.
- Dependency reviews need upstream evidence (release notes, changelogs, source diffs). Report missing evidence as unverified;
  never invent tool results or compatibility claims.
- Every change updates the docs it makes stale (`docs/`, READMEs, this file, skills) in the same PR, including the checklist of an
  open plan. A change to `nixos/` or `flake.nix` without Markdown is blocked (hook and `Docs check` workflow) unless a commit message or
  the PR description has `Docs: none - <reason>`. Nothing checks that the docs are
  still true: read what describes the change before pushing.
- Docs are for the next agent: what is true, how it was verified, what is not done. Tick a checklist item only with the command
  and result that verified it; keep ticked items. State a version only when it is part of the fact ("fails before 1.1.0").

## Operational safety

- Repository edits do not authorize live changes. Unless the owner explicitly asked for that action, do not run `nixos-rebuild`
  (`switch`, `boot`, `test`), `nixos-install`, `nixos-anywhere`, `disko`, partitioning, `mkfs`, `wipefs` or `rsync --delete`, and
  do not delete or overwrite a backup.
- Wipe a disk only after its backup (on a server, the state it carries over) is complete and its checksum verified on the
  destination, and that is recorded first: `docs/migration/README.md` (desktop), `docs/servers/README.md` (server) or
  `docs/servers/nas.md` (NAS).
- For an approved task, the agent runs the `sudo` steps that touch no disk on todds-desktop and todds-workstation itself, and creates the
  S3 buckets and keys the owner asked for on the NAS (`scripts/rustfs-setup.sh`; the desktops' are the owner's, whose vault the agent cannot open). The owner runs every disk step, every other step on the NAS and every other
  `sudo` step, unless he asks the agent for that step. Give him the exact commands in one fish code block, without commentary around them.
- Rendering and evaluation can resolve real credentials: keep the output out of logs, responses and commits. Never dump
  environment or config wholesale; query only needed fields.

## How work is expected to happen

### Scope and approval

- Do what was asked and stop. A stated purpose is context, not extra tasks. A question ("can you X?") gets an answer, not the
  action.
- Before a risky live change (data loss, outage, irreversible), state the exact change and wait for a go. Cheap, reviewable
  changes (a PR) do not wait: make them and report.
- A named cause and fix, or a problem plus "fix it", authorizes the whole fix including values: take them from a reference the
  owner names or from measurements, and state the choice in one line afterwards.
- Never end a turn with an offer or menu for work that can be done now. Ask only when the next step is impossible without the
  answer.
- Accept what the owner says is set or observed; disagree briefly, with evidence, when it matters.

### Facts and reporting

- Never state what you have not checked against the repository, the machine or upstream documentation. Asked why something is slow
  or broken, measure it in the same turn.
- Report what was verified and how. Omit caveats and follow-ups nobody would act on; check leftovers yourself.
- During long work report progress in short steps, and say what you wait on. Show savings or sizes as itemized measured values,
  not rounded nets.

### Changes and pull requests

- `main` is protected: every change goes through a pull request on GitHub, squash merged, branch deleted. When the owner approved the change,
  merge once CI passes and report it. Ask first only when the PR goes beyond what was approved, CI flags a problem,
  small improvements from the review are still open (below), or it risks data loss.
- Never force-merge past a failing or pending check, even as admin: only the owner overrides, per PR.
- `Build Success` and `Docs updated` are the required checks. Kritika reviews too, `docs/` included, but is
  not required. Do not ask for a new review.
- `main` has a merge queue ([docs/ci.md](docs/ci.md#merge-queue)): `gh pr merge <n>` puts the pull request in it, and it is merged only once
  `gh pr view <n>` says so.
- `gh pr` does not work in cloud sessions. Use the API there:
  - open: `gh api repos/greyrock-labs/nix-config/pulls -f title=... -f head=<branch> -f base=main -F body=@<file>`
  - merge, through the queue (not verified yet): `gh api graphql -f query='mutation($id:ID!,$sha:GitObjectID!){enqueuePullRequest(input:{pullRequestId:$id,expectedHeadOid:$sha}){clientMutationId}}' -f id=<node_id> -f sha=<head sha>`,
    with both values from `gh api repos/greyrock-labs/nix-config/pulls/<n>`
  - confirm: it is merged only once `gh api repos/greyrock-labs/nix-config/pulls/<n> --jq .merged` answers `true`.
- One PR per goal; follow-ups the owner asks for go into it while it is open. Split only when one part has to be live first, or a risky
  change should be easy to undo. Finish, test and review the whole diff on a branch, docs included, before opening it: every push that
  Kritika reviews counts against a limited plan. Testing here means the quick local checks and whatever CI does not cover. Never hold
  a pull request back for a long build or test that CI has to run anyway, such as compiling a package: open it and let CI do that; an
  extra review costs less than the wait.
  Amend your own unmerged branch and push it with `--force-with-lease`.
- A finding is real if leaving it would make behavior, security or a doc wrong. Check the whole diff for the same problem, fix all real
  ones in one push, and let the review run again before merging. Anything else is
  minor: include it if a push is happening anyway, otherwise ask the owner before merging whether to make it now or decline it; never
  leave it for a later PR. Decline a wrong one with the reason.
- If a problem comes back, or a fix causes a new one, stop pushing and work out why. Bring it to the owner if the cause is unclear or
  the approach would change. Also ask before pushing for a new, real problem that has nothing to do with the fix.
- Answer findings in one ordinary comment that does not mention the bot, never in a thread: every reply there starts a model run. Then
  resolve only the threads that are fixed or do not apply; resolving one dismisses its finding.
- `docs/` changes go in the PR of the change they belong to, whatever their size, including fixes found after it is open. Splitting
  them off saves no review.
- Do branch work in a separate git worktree, or a clone when the scripts under Validation have to run
  ([docs/ci.md](docs/ci.md)), and remove it after the merge. The owner and other sessions use the main checkout: leave it on `main`.
- Before pushing, `git status` must be clean: evaluation reads the working tree, and a flake sees only files tracked by git, so
  `git add` new files before evaluating.
- On a rename or replacement, fix every reference to the old name in the same change.
- Tooling built for a task (generators, check scripts) is committed beside the docs it supports.

### Identity

- Agents act on GitHub only as `greyrock-agent-smith`: every commit, push, pull request, comment, merge and read. Never as the owner,
  nor with the owner's `gh` login, git identity or keys. If that account fails, fix it or tell the owner; never fall back.
- Commits have no `Co-Authored-By: Claude` line. GitHub would show the agent as two authors.
- Local Claude Code sessions use the wrappers in `$XDG_RUNTIME_DIR/bao-claude-code/`: `tgit` for git, `tgh` for `gh`, `tssh` and `tscp` for
  the hosts. A hook blocks plain `gh`, git writes, and `ssh` without the agent's key (network gear is the exception). Once the session's setup has
  run, plain `git fetch`, `ls-remote` and `clone` are `tgit` and pass. Never change the repository's or the global git config.
- Cloud sessions have no wrappers. Before the first write there, `gh api user --jq .login` must answer `greyrock-agent-smith`; if it
  answers anything else, stop.
- Hosts: only the agent's own SSH key (`tank_key` beside the wrappers, `nixos/keys/tank.pub`), which `tssh` and `tscp` use.

### Renovate

What it manages and the automerge policy: [docs/dependencies.md](docs/dependencies.md).

- Do not merge, relabel or push to an open Renovate PR unless the owner says so for that PR. Never name a branch `renovate-*`: the
  docs check skips that prefix.
- Pin a container image or action with tag and digest in a file Renovate reads (for a new kind of file, a `# renovate:` comment
  and a pattern in `.renovaterc.json5`), never an unpinned `latest`, and never copy a version into prose.

## Validation

`nix` may be missing on the machine you run on. These scripts run it in a throwaway container (podman, or
`CONTAINER_ENGINE=docker`) on a copy of the repository:

- `scripts/flake-check.sh`: evaluates every configuration and the flake's `checks`.
- `scripts/flake-build.sh [host...]`: builds the named hosts, or every host and package (heavy).
- `scripts/flake-lint.sh`: formatting, shell scripts, workflows and the scripts' own tests.
- `scripts/flake-vm-tests.sh`: boots the VM tests `limine`, `limine-server`, `boot-fallback`, `installer`, `nas`, `knot`, `dhcp`, `dns`, `gateway` and `sops`; needs `/dev/kvm`.
- `scripts/flake-diff.sh [base-ref]`: each host's package changes against `origin/main`.
- `scripts/nix-in-container.sh <nix arguments>`: anything else. Update `flake.lock` as a separate run.

The `Flake check` CI job runs the same scripts; only Markdown and Renovate's configuration skip it ([docs/ci.md](docs/ci.md)).

Report which checks ran and any gap; never claim an evaluation or build passed that did not run. A machine
configuration that evaluates is not proof that it boots: only the owner's first boot is.
