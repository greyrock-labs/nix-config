# Documentation

The way in to everything documented in this repository. Repository policy for people and agents
is in [AGENTS.md](../AGENTS.md).

The flake configures two desktops and seven servers, all deployed by comin
([how](servers/README.md#deployment-comin)). The NAS's configuration is
written (`nixos/hosts/nas`) and not installed yet.

## Servers

The plan, status and decisions for the seven servers, which ran Fedora with Ansible and doco-cd before, and for comin on
every machine: [servers/README.md](servers/README.md).

- [Hosts](servers/README.md#hosts): each server, its hardware and its role.
- [What runs where](servers/README.md#what-runs-where-and-its-nixos-replacement): each service and its NixOS module.
- [Secrets](servers/README.md#secrets): how a server reads OpenBao.
- [Installing](servers/README.md#installing): nixos-anywhere, and each host's install runbook.
- [NAS](servers/nas.md): from TrueNAS to NixOS, a separate item that is not done yet.

## Desktops

The plan, status, decisions and inventory for the two desktops, which ran CachyOS before, and their
dotfiles. Start at [migration/README.md](migration/README.md).

- [Inventory](migration/inventory.md)
- [Decisions](migration/decisions.md)
- [Backup and restore](migration/backup-and-restore.md)
- [FFXIV](migration/ffxiv.md)
- [Home environment](migration/home.md): how the dotfiles are ported and the parity check.
- [Secure Boot](migration/secure-boot.md): turning it on for the desktop with lanzaboote and the owner's keys.
- [Install](migration/install.md): the desktops' disk layouts and install commands, run by the owner or, on his request, by an agent over SSH.
- [Package mapping](migration/packages.md): every package on the old install and where it goes here.

## Maintenance

- [Dependency updates](dependencies.md): what Renovate manages here and the automerge policy.
- [Binary cache](cache.md): where builds are pushed and read, and how CI authenticates to it.
- [Scheduled /home backup](backup.md): the daily restic backup of each desktop to the NAS, its setup and restore.
