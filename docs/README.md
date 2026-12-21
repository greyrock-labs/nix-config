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
- [Home environment](migration/home.md): how the dotfiles are ported and the parity check.
- [Secure Boot](migration/secure-boot.md): turning it on for the desktop with lanzaboote and the owner's keys.
- [Install](migration/install.md): the disk layouts and the install commands, run by the owner or, on his request, by an agent over SSH.
- [Package mapping](migration/packages.md): every package on the old install and where it goes here.

## Servers

The plan, status and decisions for moving the home-ops docker hosts onto NixOS in this flake, and
every machine onto comin: [servers/README.md](servers/README.md). The NAS, from TrueNAS to NixOS, is a
separate item: [servers/nas.md](servers/nas.md).

## Maintenance

- [Dependency updates](dependencies.md): what Renovate manages here and the automerge policy.
- [Binary cache](cache.md): where builds are pushed and read, and how CI authenticates to it.
- [Scheduled /home backup](backup.md): the daily restic backup of each machine to the NAS, its setup and restore.
