# Repository instructions

Canonical, agent-independent repository policy. `CLAUDE.md` is a symlink to this file. Shared
policy lives here, conditional guidance in `.agents/instructions/`, review rules in
`.agents/rules/`, task workflows in `.agents/skills/` (none yet); do not duplicate policy
elsewhere. Personal preferences, credentials and permissions belong in user-level config, not in
this repository.

## Where things are documented

This repository is a NixOS flake for three desktops (todds-desktop, todds-workstation and andys-desktop, which is not installed
yet, with each user's environment in home-manager) and eight servers (tailscale-exit-01, dns-01, dns-02,
resolver-01, resolver-02, public-edge, fluxer and nas). comin on every machine polls `main` and switches to
it, so a merge is a live deployment.

The move of the servers and the NAS to NixOS is finished, so no page has to be read before starting. Look up only
the section a task needs, from the index in [docs/README.md](docs/README.md). The servers and NAS pages are very
long, mostly the record of that move: list their headings (`grep -n '^#' <page>`) and read the one section, never the whole page.

- servers, and comin on any machine: [docs/servers/README.md](docs/servers/README.md) (Hosts, Design, Secrets, Installing)
- the NAS: [docs/servers/nas.md](docs/servers/nas.md) (Host configuration, Decisions, Credentials)
- the desktops and the dotfiles: [docs/migration/README.md](docs/migration/README.md); `andys-desktop` is still to be
  installed, so read this page for that work

## Project conventions

- The repository is public. Never commit credentials, keys, tokens, resolved secrets or personal
  data. Internal hostnames and private addresses are not secret and may be committed, as in
  home-ops. Secrets come from the owner's OpenBao; how a machine fetches them is in
  [docs/migration/decisions.md](docs/migration/decisions.md) for the desktops and in
  [docs/servers/README.md](docs/servers/README.md#secrets) for the servers.
- No stale secrets: when a change leaves a secret with no reader (a stack, service or host removed or replaced), the
  same task cleans it up without being asked: revoke the credential where it was issued (Cloudflare tokens in the
  Cloudflare dashboard by the owner, Technitium API tokens in its sessions), soft-delete the OpenBao path (mandatory), check
  that everything that used it stays healthy, and record it in the status. Never leave it as a leftover to mention.
  No hard delete by hand: home-ops' CronJob `security/openbao-kv-purge` deletes a path's metadata 30 days after its
  soft delete (home-ops `scripts/openbao/README.md`, "Purge after 30 days").
- Hosts are small: a host directory holds hardware and a list of enabled features, the features
  live in modules. Per-machine differences are explicit host traits, never hostname checks inside
  modules.
- Editing Nix: keep formatting tool output (`nix fmt`) as the only formatter; do not reorder
  unrelated code.
- Dependency reviews need upstream evidence (release notes, changelogs, source diffs). Report
  missing evidence as unverified; never invent tool results or compatibility claims.
- Docs state a version only when it is part of the fact ("fails before 1.1.0"), never to record
  what is deployed or reviewed.
- Every change updates the docs it makes stale (`docs/`, READMEs, this file, skills) in the same
  PR, including the status checklist when the change belongs to an open item in one (`docs/migration/README.md`;
  those in `docs/servers/` are complete). A change to `nixos/` or
  `flake.nix` with no Markdown is blocked unless a commit message or the PR
  description has `Docs: none - <reason>`. `.forgejo/scripts/docs_check.py` enforces this as a
  Claude Code hook on push and PR creation (`.claude/settings.json`) and as the `Docs check` CI job
  (Renovate branches exempt). `.agents/rules/docs-current.md` describes what stale means.
- Documentation is written for the next agent: state what is true, how it was verified and what
  is not done yet. Tick a checklist item only with the command and result that verified it; keep
  resolved open items, ticked, instead of deleting them.

## Operational safety

- Repository edits do not authorize live changes. Do not run `nixos-rebuild` (`switch`, `boot`,
  `test`), `nixos-install`, `nixos-anywhere`, `disko`, partitioning, `mkfs`, `wipefs`,
  `rsync --delete`, or delete or overwrite a backup, unless the owner explicitly asked for that action.
- A machine's disk is wiped only after the backup (on a server, the state it carries over) is complete
  and its checksum is verified on the destination; record that verification first, in
  `docs/migration/README.md` for a desktop, `docs/servers/README.md` for a server or
  `docs/servers/nas.md` for the NAS.
- The owner runs anything that needs `sudo`, the NAS or a disk. Give the exact commands in one
  code block (the owner's shell is fish), with no commentary around them.
- Local template rendering and evaluation can resolve real credentials: keep resolved output out
  of logs, responses and commits. Never dump environment or config wholesale; query only needed
  fields.

## How work is expected to happen

### Scope and approval

- Do what was asked and stop. A stated purpose is context, not extra tasks. A question ("can you
  X?") gets an answer, not the action.
- Before a risky live change (data loss, outage, irreversible), state the exact change and wait
  for a go. Cheap, reviewable changes (a PR) do not wait: make them and report.
- A named cause and fix, or a problem plus "fix it", authorizes the whole fix including values:
  take them from a reference the owner names or from measurements, state the choice in one line
  afterwards.
- Never end a turn with an offer, menu or "do you want X or Y" for work that can be done now. Ask
  only when the very next step is impossible without the answer.
- When asked why something is slow or broken, measure it in the same turn.
- Accept what the owner says is set or observed; disagree briefly, with evidence, when it matters.

### Facts and verification

- Never state what you have not checked: verify against the repository, the machine or the
  upstream documentation before stating or asking.
- Report what was verified and how. Omit caveats and follow-ups nobody would act on; check
  leftovers yourself.

### Changes and pull requests

- All changes reach `main` through a Forgejo PR; squash merge, branch deleted. Only the very
  first commit of the repository went straight to `main`. `main` is protected: no direct pushes, and the
  `Flake check` job must pass before a merge.
- When the owner approved the change, merge once CI passes and report it. Ask first only when the
  PR goes beyond what was approved, CI flags a problem, or it risks data loss.
- Never force-merge past a failing or pending check, even as admin: only the owner overrides, per
  PR.
- Separate substantive changes go in separate PRs. Amend and force-push your own unmerged branch
  instead of adding fixups.
- Before pushing, `git status` must be clean: evaluation reads the working tree and passes even
  when a new file was never committed. Flakes only see files that are tracked by git, so
  `git add` new files before evaluating.
- On a rename or replacement, fix every reference to the old name in the same change.
- Tooling built for a task (generators, check scripts) is committed beside the docs it supports,
  never left in scratch space.

### Communicating with the owner

- Do not go quiet during long work: report progress in short steps; never block for minutes
  without saying what you wait on.
- Show savings or sizes as itemized measured values, not rounded nets.

### Renovate

- Renovate manages this repository (`.renovaterc.json5`, shared preset `greyrock-labs/renovate-config`):
  the flake inputs and `flake.lock` (Nix manager, plus lock file maintenance), the pinned container
  image in `scripts/nix-in-container.sh`, the versions in `pkgs/` under a `# renovate:`
  comment, Fluxer's image in `nixos/modules/fluxer/default.nix` and the actions in `.forgejo/workflows/`. See
  [docs/dependencies.md](docs/dependencies.md).
- Flake input and lock file updates never automerge and arrive as one grouped pull request; the
  exception is Claude Code, which has its own and automerges. Fluxer's image never automerges. Agents do
  not merge, relabel or push to an open Renovate PR unless the owner says so for that PR.
- Never name a branch `renovate-*`: the docs check and its hook treat that prefix as a Renovate branch and skip it.
- Write things Renovate can maintain: pin a container image or action with its tag and digest in a file
  Renovate reads (add a `# renovate:` comment and a pattern in `.renovaterc.json5` for a new kind of
  file), never an unpinned `latest`, and never copy a version into prose.

## Validation

`nix` is not assumed on the machine an agent runs on. Evaluate and check the flake with
`scripts/flake-check.sh` (evaluates every configuration and the flake's `checks`, `nix flake check --no-build`) and
`scripts/flake-build.sh [host...]` (builds the named hosts' system closures; when none is named, every host and every package in the
flake's `packages`; heavier). `scripts/flake-diff.sh [base-ref]` prints each host's package changes (`nvd diff`) between where the branch
leaves `origin/main` and the working tree. All three run `nix` through
`scripts/nix-in-container.sh` in a throwaway container (podman by default, `CONTAINER_ENGINE=docker`
for docker), which installs nothing on the host. Stage new files
with `git add` first: a flake only sees tracked files. The repository is copied into the container, so
the working tree is never changed; update `flake.lock` (`nix flake update`) as a separate run. The same
scripts are the one `Flake check` CI job (`scripts/ci-flake.sh`), which needs the `nix` runner label (a Docker
daemon and room for the builds; the label and its limits are defined in the home-ops repository), runs one at a time (`concurrency`
group `nix-builds`) and caps the build at 8 cores and 2 jobs (`NIX_BUILD_CORES`, `NIX_MAX_JOBS`). It evaluates unless the pull request changes only Markdown files (a docs-only pull request passes in seconds, without the container); when it changes `flake.nix`, `flake.lock`, `nixos/`, `pkgs/`, the
build and cache scripts, or anything in the workflow file except comments, it then builds every host in
`nixosConfigurations` and every package in `packages` too, and pushes them to the binary cache (`docs/cache.md`); the push credential is a Forgejo OIDC token,
never a stored secret. When the pull request also changes `flake.lock`, it runs `scripts/flake-diff.sh` and posts the
result as one comment on the pull request, updated on every push (`scripts/closure-diff-comment.py`).

Report which checks ran and any gap; never claim an evaluation or build passed that did not run.
A machine configuration that evaluates is not proof that it boots: only the owner's first boot is.
