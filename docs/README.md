# Documentation

The way in to everything documented in this repository. Repository policy for people and agents
is in [AGENTS.md](../AGENTS.md).

The flake configures two desktops (a third, andys-desktop, is not installed yet) and eight
servers, all deployed by comin ([how](servers/README.md#deployment-comin)).

## Servers

The plan, status and decisions for the seven servers, which ran Fedora with Ansible and doco-cd before, and for comin on
every machine: [servers/README.md](servers/README.md).

- [Hosts](servers/README.md#hosts): each server, its hardware and its role.
- [What runs where](servers/README.md#what-runs-where-and-its-nixos-replacement): each service and its NixOS module.
- [Secrets](servers/README.md#secrets): how a server reads OpenBao.
- [Installing](servers/README.md#installing): nixos-anywhere, and each host's install runbook.
- [DNS records](dns-records.md): how a service gets its name under `greyrock.io`, with or without Caddy.
- [NAS](servers/nas.md): the ZFS pools, NFS, S3, OpenBao and zot, and how it moved from TrueNAS to NixOS.
- [RustFS on the NAS](servers/nas-rustfs.md): the S3 service, in place of Garage: the design with its reasons; what of the switch, its checks and the clean-up is done is in the [plan](servers/nas-rustfs-plan.md).

## Desktops

The plan, status, decisions and inventory for the three desktops (andys-desktop is not installed yet; the other two ran CachyOS before) and their
dotfiles. Start at [migration/README.md](migration/README.md).

- [Inventory](migration/inventory.md)
- [Decisions](migration/decisions.md)
- [Backup and restore](migration/backup-and-restore.md)
- [FFXIV](migration/ffxiv.md)
- [Home environment](migration/home.md): how the dotfiles are ported and the parity check.
- [Secure Boot](migration/secure-boot.md): turning it on with the owner's keys, on a desktop or a server.
- [Disk encryption](migration/disk-encryption.md): how the disks of todds-desktop and todds-workstation were encrypted with TPM unlock, the steps for dns-02, how the install encrypts that of andys-desktop, and what to do when the TPM stops unlocking it.
- [Install](migration/install.md): the desktops' disk layouts and install commands, run by the owner or, on his request, by an agent over SSH.
- [Package mapping](migration/packages.md): every package on the old install and where it goes here.

## Maintenance

- [Limine](limine.md): the boot loader of the desktops and of servers with Secure Boot, its theme, and what to do when it does not start.
- [Dependency updates](dependencies.md): what Renovate manages here and the automerge policy.
- [CI](ci.md): what runs on a pull request, what is skipped, and the merge queue.
- [Binary cache](cache.md): where builds are pushed and read, and how CI authenticates to it.
- [Scheduled /home backup](backup.md): the daily restic backup of each desktop to the NAS, its setup and restore.
