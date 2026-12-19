# Documentation

The way in to everything documented in this repository. Repository policy for people and agents
is in [AGENTS.md](../AGENTS.md).

## Migration from CachyOS

The plan, status, decisions and inventory for replacing the desktop's current install with this
flake. Start at [migration/README.md](migration/README.md).

- [Inventory](migration/inventory.md)
- [Decisions](migration/decisions.md)
- [Backup and restore](migration/backup-and-restore.md)
- [FFXIV](migration/ffxiv.md)

## Maintenance

- [Dependency updates](dependencies.md): what Renovate manages here and the automerge policy.
- [Binary cache](cache.md): where builds are pushed and read, and how CI authenticates to it.
