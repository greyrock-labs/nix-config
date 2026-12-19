---
paths: ["nixos/**", "flake.nix", "Justfile"]
---

Documentation must stay true after this change. Check the Markdown that describes what the
change touches: `docs/` (start from `docs/README.md`, which indexes it), the status checklist in
`docs/migration/README.md`, the README next to the changed configuration, `AGENTS.md` and the
skills under `.agents/skills/`.

Report as a finding every statement the change makes false: a renamed or removed host, module,
option, package, service, path, command or secret location, and every new host, module or
service that the existing docs list but this change does not add. Quote the stale sentence and
name its file and line.

A pull request that touches documentation is not automatically compliant: check that the
right documents changed. A `Docs: none - <reason>` line is acceptable only when no
documentation describes what changed; if one does, report it.

Documentation states a version number only when the version is part of the fact ("X fails
before 1.1.0", "removed in 1.1.0"). Report any other version number in documentation as a
finding. Lock file updates and version bumps therefore need no documentation change.
