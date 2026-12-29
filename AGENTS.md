# Repository instructions

Canonical, agent-independent policy; `CLAUDE.md` is a symlink to this file. It is loaded in every session: keep it short, put
detail in `docs/`. Conditional guidance goes in `.agents/instructions/`, workflows in
`.agents/skills/`. Personal preferences, credentials and permissions belong in user-level config.

A NixOS flake for three desktops (todds-desktop, todds-workstation, and andys-desktop, not installed yet; home-manager for each
user) and eight servers (tailscale-exit-01, dns-01, dns-02, resolver-01, resolver-02, public-edge, fluxer, nas). comin on every
machine polls `main` and switches to it: **a merge is a live deployment**.

## Documentation

Nothing has to be read before starting. [docs/README.md](docs/README.md) is the index; look up only the section a task needs.
`docs/servers/README.md` and `docs/servers/nas.md` are very long, mostly the record of a finished move: list the headings
(`grep -n '^#' <page>`) and read one section, never the whole page. One plan is open: installing andys-desktop
(`docs/migration/README.md`).

## Project conventions

- The repository is public: never commit credentials, keys, tokens, resolved secrets or personal data. Internal hostnames and
  private addresses are fine. Secrets come from OpenBao ([servers](docs/servers/README.md#secrets),
  [desktops](docs/migration/decisions.md)).
- One credential, one consumer: a token, API key or other credential has exactly one app, host or purpose, unless the owner says
  otherwise for that case. The pull request that starts using one records its name at the issuer, the issuer, where it is stored and
  what uses it; never the value, a hash or a prefix.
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
  open plan, except where the `docs/` split under "Changes and pull requests" applies. A change to `nixos/` or `flake.nix` without Markdown is blocked (hook and `Docs check` workflow) unless a commit message or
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
- The owner runs anything that needs `sudo`, the NAS or a disk. Give the exact commands in one fish code block, without
  commentary around them.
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
- `Build Success` and `Docs updated` are the required checks. Kritika reviews too, except changes to `docs/` alone, but is
  not required. Answer all findings in one ordinary comment that does not mention the bot, because every reply in a thread starts
  another model run. Then resolve only the threads that are fixed or do not apply: resolving one dismisses its finding. Do not ask
  for a new review.
- When the ruleset on `main` has the merge queue ([docs/ci.md](docs/ci.md#merge-queue)), `gh pr merge <n>` puts the pull request in the queue: it is
  merged only once `gh pr view <n>` says so.
- `gh pr` does not work in cloud sessions. Use the API there:
  - open: `gh api repos/greyrock-labs/nix-config/pulls -f title=... -f head=<branch> -f base=main -F body=@<file>`
  - merge: `gh api -X PUT repos/greyrock-labs/nix-config/pulls/<n>/merge -f merge_method=squash`
  - with the merge queue on (not verified yet): `gh api graphql -f query='mutation($id:ID!,$sha:GitObjectID!){enqueuePullRequest(input:{pullRequestId:$id,expectedHeadOid:$sha}){clientMutationId}}' -f id=<node_id> -f sha=<head sha>`,
    with both values from `gh api repos/greyrock-labs/nix-config/pulls/<n>`
- One PR per goal, not per step: every PR and every push that Kritika reviews uses up a limited plan. Follow-ups the owner asks for
  go into the same PR while it is open. Unrelated goals get their own PRs. Split one goal only when a part has to be live before the
  next, or when a risky change should be easy to undo by itself. The `docs/` split below is the exception to all of this.
- Finish the change before the first push, docs included, and test it before opening the PR. Amend and force-push your own
  unmerged branch instead of adding fixups.
- Kritika reviews agents' code because it is a different model, so a real finding gets fixed and reviewed again before the merge.
  A finding is real if leaving it would make something wrong: behavior, security, or a doc that is no longer true. A fix only in
  `docs/` follows the `docs/` rule below. Anything else is minor, such as a small improvement, and never justifies another run by
  itself. If a push is happening anyway, include it. If not, ask the owner before merging, with all the small improvements in one
  question: make them now, in one push, or decline them in the comment with the reason. Nothing is left for a later PR. A finding
  that is wrong or does not apply is neither real nor minor: decline it in the comment with the reason, without asking.
- Before pushing a fix, check the whole diff for the same kind of problem, and put all fixes in one push. If the next review finds
  the same problem again, or a new one caused by the fix, stop pushing and work out why. If the cause is not clear, or the fix
  means changing the approach, bring it to the owner with the PR left open. If the next review also or only finds a new, real
  problem unrelated to the fix, check with the owner before pushing again.
- While something is still being worked out, keep it on a branch: no PR yet, and no merging small pieces along the way.
- Small `docs/` edits that a change makes necessary stay in its PR. Larger `docs/` work (new pages, rewrites, plans) and `docs/`
  fixes found after the PR is open get their own PR that changes only `docs/`, which Kritika skips. When larger docs belong to a
  change, open the docs PR first and, if the check needs it, name that PR in a `Docs: none - <reason>` line in a commit message
  (the push hook does not read the PR description). If the open PR needs another push anyway, late `docs/` fixes go into that push.
- Before pushing, `git status` must be clean: evaluation reads the working tree, and a flake sees only files tracked by git, so
  `git add` new files before evaluating.
- On a rename or replacement, fix every reference to the old name in the same change.
- Tooling built for a task (generators, check scripts) is committed beside the docs it supports.

### Identity

- Agents act on GitHub only as `greyrock-agent-smith`: every commit, push, pull request, comment, merge and read. Never as the owner,
  nor with the owner's `gh` login, git identity or keys. If that account fails, fix it or tell the owner; never fall back.
- Commits have no `Co-Authored-By: Claude` line. GitHub would show the agent as two authors.
- Local Claude Code sessions use the wrappers in `$XDG_RUNTIME_DIR/bao-claude-code/`: `tgit` for git and `tgh` for `gh`. Never change
  the repository's or the global git config.
- Cloud sessions have no wrappers. Before the first write there, `gh api user --jq .login` must answer `greyrock-agent-smith`; if it
  answers anything else, stop.
- Hosts: only the agent's own SSH key (`tank_key` beside the wrappers, `nixos/keys/tank.pub`).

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
- `scripts/flake-vm-tests.sh`: boots the VM tests `limine` and `nas`; needs `/dev/kvm`.
- `scripts/flake-diff.sh [base-ref]`: each host's package changes against `origin/main`.
- `scripts/nix-in-container.sh <nix arguments>`: anything else. Update `flake.lock` as a separate run.

The `Flake check` CI job runs the same scripts; only Markdown and Renovate's configuration skip it ([docs/ci.md](docs/ci.md)).

Report which checks ran and any gap; never claim an evaluation or build passed that did not run. A machine
configuration that evaluates is not proof that it boots: only the owner's first boot is.
