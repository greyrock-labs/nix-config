# Servers: from Fedora IoT, Ansible and doco-cd to NixOS

The plan and the current status of moving the home-ops docker hosts into this flake, and of moving
every machine (servers and desktops) to one deployment tool, comin. **The plan is complete.** Use this page as a reference, one section
at a time: Hosts, Design and Installing describe what runs now; the installs and Status are the record of the move.

Last updated: 2026-12-24.

## Goal

- The seven hosts that home-ops runs with Ansible and doco-cd become NixOS machines built from this
  flake. Their services run as NixOS modules from nixpkgs, not containers, except where nixpkgs has no
  package (Fluxer).
- Every machine, the two desktops included, deploys the same way: comin pulls `main` from GitHub and
  switches to it. `system.autoUpgrade` goes away.
- The NAS, which ran TrueNAS SCALE, moved too, as a separate item with its own page: [nas](nas.md).
- Out of scope: the cluster nodes (they stay Talos).

## Hosts

| Host | Hardware | Role | Install |
|---|---|---|---|
| tailscale-exit-01 | Supermicro A2SDi-4C-HLN4F, VLAN 20 | Tailscale subnet router and exit node | nixos-anywhere, in place |
| dns-01 | NUC13ANHi5, VLAN 20 | Technitium, Kea DHCP (HA pair), dns/kea sync, OpenBao unseal, netboot | nixos-anywhere, in place |
| dns-02 | NUC13ANHi5, VLAN 20 | Same as dns-01, without netboot, the rclone backup and the OpenBao unseal | nixos-anywhere, in place |
| resolver-01 | RackNerd VPS (New York) | Upstream DNS resolver over `wg-home` (Knot Resolver) | nixos-anywhere, in place |
| resolver-02 | RackNerd VPS (Chicago) | Upstream DNS resolver over `wg-home` (Knot Resolver) | nixos-anywhere, in place |
| public-edge | RackNerd VPS | Public edge for `*.greyrock.io` and `*.cadshosting.com` (Caddy layer 4) | nixos-anywhere, in place |
| fluxer | RackNerd VPS (Dallas) | Fluxer for `fluxer.cadshosting.com` | nixos-anywhere, in place |

All seven run NixOS. What each Fedora host ran was in home-ops `docker/<host>/` (stacks) and `ansible/<host>/` (the
host itself); those directories are removed, read them in home-ops' history:
tailscale-exit-01 (#1858), resolver-02 (#1867), resolver-01 and the resolvers' shared `ansible/dns-upstream/` (#1870),
dns-02 (#1875), dns-01 and the dns hosts' shared `ansible/dns/` (#1880), public-edge (#1885),
fluxer (#1900; its backups, restore and first setup are home-ops `docs/fluxer.md`). What `docker/dns-01/README.md` described of
the pair (Technitium's settings, Kea, the NetBox syncs, blocking, backups, the unlocker) is home-ops
`docs/network/dns-dhcp.md`.

## Decisions

| Date | Decision | Reason |
|---|---|---|
| 2026-12-21 | Convert the seven Ansible and doco-cd hosts to NixOS, in this repository | One declarative toolchain for every machine; no hand-run playbooks and no drift between runs |
| 2026-12-21 | Services run as NixOS modules from nixpkgs; containers only where nixpkgs has no package | Every service but Fluxer has a nixpkgs package and almost all have a module (table below) |
| 2026-12-21 | comin deploys every machine, servers and desktops; it replaces `system.autoUpgrade` | Pull from git (desktops that sleep catch up), per-host `testing-<hostname>` branches for staged rollouts, Prometheus status. comin never reboots (auto reboot is not a comin feature; it only reports that a reboot is needed), which the owner requires |
| 2026-12-21 | numtide/nix-fleet is not used | Its roadmap calls the code proof-of-technology: artifact delivery and activation are at 0 %, no release, last commit 2025-12-22 (read 2026-12-21). Look again if it reaches a release |
| 2026-12-21 | Kea follows nixpkgs' stable series | home-ops runs a 3.3 (development) release that Renovate moved it to; ISC says development releases are not for production, and nothing in the config needs 3.3 |
| 2026-12-21 | Kea is not rolled back under doco-cd; it returns to stable with the dns host conversions | Owner: no need to roll back before the conversion |
| 2026-12-21 | TrueNAS goes too: the NAS becomes a NixOS host, planned separately ([nas](nas.md)) | Owner |
| 2026-12-21 | The NAS's S3 service becomes Garage, managed with garage-ui; MinIO is ruled out | Owner |
| 2026-12-23 | Garage replaces the S3 service while the NAS still runs TrueNAS, in Docker; the NixOS install then takes over its data ([nas](nas.md#s3)) | Owner |
| 2026-12-21 | netboot.xyz is only the EFI file over TFTP; the menus come from boot.netboot.xyz | Running the full netboot.xyz locally is not wanted |
| 2026-12-22 | dns-01's TFTP server is dnsmasq with TFTP only and `--tftp-single-port`, not `services.atftpd` or `services.tftpd` | The container did the same (dnsmasq, `TFTPD_OPTS: --tftp-single-port`), so every reply leaves from port 69, the port the client asked; atftpd (no such option in its `--help`) and tftp-hpa answer each transfer from a new port, a new flow for office-gw to pass between VLAN 10 and 20. The file is the netboot.xyz release's `netboot.xyz-snponly.efi`, byte for byte what the container serves (sha256 `8ccb8ca9…` both), so Kea's `boot-file-name` stays |
| 2026-12-22 | Every host, local or VPS, is installed in place with nixos-anywhere from its running Fedora system; the NixOS netboot installer over PXE is only the fallback | Owner. nixos-anywhere kexecs an installer from the running system: no console, USB stick or PXE menu, and `--extra-files` places carried-over state before the first boot. dns-01 serves the PXE boot file, so it could not PXE-boot itself, and the NUCs have no BMC. All seven allow kexec (Installing, below) |
| 2026-12-21 | Internal hostnames and addresses may be committed | They are not secret; home-ops has them throughout ([decisions](../migration/decisions.md)) |
| 2026-12-22 | The agent is nixpkgs' `services.openbao-agent`, not `services.vault-agent` with the `openbao` package | The same nixpkgs module (`vault-agent.nix`) with `openbao` as the default package and `bao agent` as the command; no package override needed |
| 2026-12-22 | Each converted host keeps the AppRole home-ops made for it: AppRole `<host>`, policy `host-<host>` | One per host already, bound to the host's source address; a new `secret_id` is minted at install, so the Fedora host's credential is not carried over |
| 2026-12-22 | The VPS disk is GPT with a 1 MiB BIOS boot partition (EF02) for GRUB, not MBR | resolver-01, resolver-02 and public-edge boot GPT from BIOS today, on the same RackNerd KVM as fluxer; disko writes a new table, so fluxer's MBR does not carry over; disko's MBR type (`table`) is legacy and warns when used |
| 2026-12-22 | Servers share one baseline, `nixos/modules/server.nix` (trait `server`); the desktop modules (`services.nix`, `packages.nix`, `home.nix`, `time.nix` and NetworkManager in `global.nix`) apply only with trait `desktop` | Those modules applied to every machine (PipeWire, Bluetooth, Podman, fonts, home-manager with the desktop dotfiles); a server needs none of them. Both desktops' system derivations are unchanged by the split |
| 2026-12-22 | Home servers keep their address from Kea's DHCP reservation, with DNS and NTP from the same lease; systemd-networkd, not NetworkManager | Owner: NTP comes from DHCP. tailscale-exit-01 runs this way on Fedora (`ipv4.method auto`, chrony's servers from `/run/chrony-dhcp`, 10.1.20.16 to .19). Not for dns-01/02, which run Kea themselves |
| 2026-12-22 | (Since 2026-12-24 the DNSEndpoint is generated here: [DNS records](../dns-records.md).) A converted host's internal names are a DNSEndpoint in home-ops, labelled `dns-scope: internal`, written to dns-01's Technitium by the cluster's Technitium external-dns; dexd goes with Docker | dexd-technitium reads only Docker labels (`internal/source`, v2.0.1 and `main`) and most converted hosts run no Docker. The Technitium external-dns already reads every DNSEndpoint (sources `crd`, `gateway-httproute`, `service`); the Cloudflare instance skips those labelled `dns-scope: internal` (`--label-filter=dns-scope!=internal`, home-ops #1859; before it, all 3 DNSEndpoints and 64 HTTPRoutes matched the filter and none carried the label, and after it the instance logged no deletes and its 22 source endpoints and the 20 public answers at Cloudflare were unchanged). The resolvers' names moved first (home-ops #1860, #1862: `kubernetes/apps/network/external-dns/technitium/resolvers-dnsendpoint.yaml`); dns-01/02 and the NAS follow at their conversion |
| 2026-12-22 | Caddy, not Traefik, serves the resolvers' console and Gatus | Owner's preference. Caddy has no DNS providers built in: `pkgs/caddy-cloudflare` is nixpkgs' Caddy with `caddy-dns/cloudflare` (`caddy.withPlugins`), for the Google Trust Services certificate's DNS challenge. Caddy cannot read Traefik's `acme.json`, so it registers its own ACME account with a new EAB key |
| 2026-12-22 | Caddy replaces Traefik on dns-01 and dns-02 too | Owner's decision at dns-02's install (step 19), after the resolvers (above). dns-02 was installed with Traefik and the carried-over `acme.json`; Caddy cannot read that file, so each dns host gets its own Cloudflare token and a new EAB key, as the resolvers did (step 20) |
| 2026-12-22 | tailscale-exit-01 gets no AppRole while it has no secret | It has none today (no `external_secrets` in home-ops `docker/tailscale-exit-01/.doco-cd.yaml`, so no `host-` policy); its Tailscale identity is carried over as state. home-ops makes AppRoles only for hosts with secrets |
| 2026-12-23 | `s3.greyrock.io` stays and is answered by Garage in the end; `garage.greyrock.io` becomes garage-ui at the NAS's move to NixOS | Owner |
| 2026-12-23 | Servers follow the stable nixpkgs release (`nixpkgs-stable`), desktops stay on unstable ([dependencies](../dependencies.md#two-nixpkgs-releases)) | Owner. DNS, DHCP, the edge and the NAS gain nothing from unstable. Done while both had the same Technitium, Kea, Caddy, Garage and ZFS versions, so no state met an older program |
| 2026-12-23 | Caddy, not Traefik, on the NAS under NixOS; Traefik stays only while TrueNAS does | Owner |
| 2026-12-30 | RustFS, with its Console at `rustfs.greyrock.io`, replaces Garage and garage-ui on the NAS ([nas](nas.md#rustfs)) | Owner |

## What runs where, and its NixOS replacement

Checked 2026-12-21 against this flake's locked nixpkgs with `nix eval` (package versions and NixOS
options) and the images in home-ops `docker/<host>/`.

| Service | Hosts | NixOS | Notes |
|---|---|---|---|
| Technitium DNS | dns | `services.technitium-dns-server` | same version as deployed |
| Knot Resolver | resolvers | `services.knot-resolver` through `mySystem.knot` (`nixos/modules/knot-resolver.nix`), set up in `nixos/modules/resolver.nix` | recursion from the root, no console; it may open nothing to a private address (`publicOnly`, service `knot-egress`), so no name can send its questions into the house; only its metrics leave the host, `http://<tunnel address>:9153/knot/metrics` through Caddy ([DNS redesign](dns-redesign.md)) |
| Kea DHCPv4 with `libdhcp_ha.so` (hot-standby) and `libdhcp_lease_cmds.so` | dns | `services.kea.dhcp4` (`nixos/modules/kea`, trait `kea`) | stable series (decision above); kea-sync writes its configuration, and Kea starts from the one on its disk |
| Caddy with the deSEC DNS provider | nas, resolvers and dns (replacing Traefik, decisions above) | `mySystem.internalCaddy` (`nixos/modules/internal-caddy.nix`: `services.caddy`, its credentials and TLS settings, with each host's `sites` set in `nixos/modules/resolver.nix`, `nixos/modules/dns`, `nixos/modules/kea`, and for the NAS `nixos/hosts/nas/default.nix` and `nixos/modules/nas`), with `pkgs/caddy-desec` (`caddy.withPlugins`, `caddy-dns/desec` pinned to a release) | its `hash` also changes with nixpkgs' Caddy ([dependencies](../dependencies.md)) |
| Caddy | fluxer | `services.caddy` (`nixos/modules/fluxer`, trait `fluxer`) | nixpkgs' Caddy; HTTP and TLS-ALPN challenges, so no DNS provider |
| Caddy with the layer4 module | public-edge | `services.caddy` with `pkgs/caddy-l4` (`nixos/modules/public-edge.nix`, trait `publicEdge`) (`caddy.withPlugins`, `caddy-l4` pinned to a release) | the image home-ops ran built `caddy-l4` from its default branch, unpinned; its `hash` also changes with nixpkgs' Caddy ([dependencies](../dependencies.md)) |
| CrowdSec | resolvers, public-edge, fluxer | `services.crowdsec` | |
| crowdsec-firewall-bouncer | same | `services.crowdsec-firewall-bouncer` | |
| Gatus | resolvers, public-edge | `mySystem.homeGatus` (`nixos/modules/home-gatus.nix`: alerts, heartbeat, credentials, storage) with `services.gatus` | each host adds its own port and checks to `services.gatus.settings` |
| node-exporter | all | `services.prometheus.exporters.node` | |
| smartctl-exporter | dns, tailscale-exit-01 | `services.prometheus.exporters.smartctl` | |
| zfs_exporter | nas | `services.prometheus.exporters.zfs` (`nixos/modules/monitoring.nix`, trait `zfsExporter`) | new with NixOS; [NAS](nas.md) |
| Tailscale | tailscale-exit-01 | `services.tailscale` | |
| OpenBao agent | dns-01, dns-02 | `services.openbao-agent` (`nixos/modules/openbao-agent.nix`, trait `openbaoAgent`) | renders each service's secrets; replaces doco-cd's token sidecar |
| sops | nas, resolver-01, resolver-02, public-edge, fluxer; ns-01 to ns-03 and the router next | sops-nix (`nixos/modules/secrets.nix`, trait `sops`) | the same files from `secrets/`, without OpenBao ([secrets](secrets-plan.md)) |
| OpenBao unseal server (the NAS OpenBao's transit key) | dns-01 | `services.openbao` (`nixos/modules/dns/openbao-unseal.nix`, trait `openbaoUnseal`) | its static key and TLS key are encrypted to dns-01's TPM ([OpenBao unlocker keys](#openbao-unlocker-keys)) |
| `dns-sync.py`, `kea-sync.py` | dns-sync on dns-01 only, kea-sync on both | systemd services with `python3`: `nixos/modules/dns/dns-sync.nix` (trait `dnsSync`) and `nixos/modules/kea` (trait `kea`) | the scripts are beside their modules, `kea-base.json` in `nixos/modules/kea/` |
| rclone backup | dns-01 | systemd timer with `rclone` (`nixos/modules/dns/technitium-backup.nix`, trait `technitiumBackup`) | |
| netboot.xyz | dns-01 | dnsmasq, TFTP only, single port (`nixos/modules/dns/netboot.nix`, trait `netboot`), serving `pkgs/netbootxyz-snponly` | nixpkgs' `netbootxyz-efi` is the release's `netboot.xyz.efi`, not the `netboot.xyz-snponly.efi` Kea hands out, so the package fetches that file from the same release (decision below) |
| dexd-technitium | none: every converted host declares its names in `mySystem.dnsRecords` ([DNS records](../dns-records.md)) | not needed | it reads only Docker labels. It was packaged in `pkgs/` until 2026-12-23, when the owner removed it because no NixOS host will run it |
| Fluxer server | fluxer | `virtualisation.oci-containers` with podman, on the host's network (`nixos/modules/fluxer`) | all-in-one image with PostgreSQL inside; nixpkgs `fluxer-bin` is the desktop client |
| Fluxer backup sweep (age, rclone to B2) | fluxer | systemd path, timer and service (`nixos/modules/fluxer`) | |
| doco-cd | all | not needed | comin deploys |

Firewall (firewalld today), NetworkManager or systemd-networkd, sshd, the geo-block timer and the
Fedora greenboot health check are host configuration, written as modules.

## Design

### Layout

- `nixos/hosts/<host>/`: hardware, disks (disko), addresses, and the list of enabled features.
- `nixos/addresses.nix`: the addresses more than one host or module needs (the dns pair, the resolvers, the cluster nodes, the NAS,
  the gateways, NTP), written once.
- `kubernetes/dns/`: the hosts' service names as a DNSEndpoint, generated and applied by the home-ops cluster ([DNS records](../dns-records.md)).
- `nixos/modules/`: one module per service or feature, switched on by host traits. dns-01/02 and
  resolver-01/02 share their modules and differ only in values.
- `pkgs/`: Caddy with layer4, Caddy with the deSEC DNS provider, netboot.xyz's `netboot.xyz-snponly.efi`
  and anything else nixpkgs lacks.

### Deployment: comin

- `services.comin` on every machine, polling this repository over HTTPS (public: no token). By default
  each machine polls two branches: `main` and its own `testing-<hostname>` (comin's
  `branches.testing.name`); nothing per host has to change to use the testing branch.
- A merged pull request reaches every machine at its next poll. Kernel and initrd changes wait for a
  reboot; comin reports `need to reboot` and never reboots (next item).
- A commit that arrives while a host still builds the previous one can leave comin stuck: it cancels the build, never evaluates the new commit
  and reports no failure. On 2026-12-23 it stopped all four VPSs, whose downloads are slow, after several merges within minutes. `comin
  status` then says `Build canceled`; `sudo systemctl restart comin` or the next commit starts it again. `nixos_comin_stuck`
  (`nixos/modules/comin.nix`) reports it, and home-ops alerts (`CominStuck`).
- Reboots (`nixos/modules/reboot.nix`; owner, 2026-12-23): at 04:30 local time dns-02 and resolver-02 on even days of the month, dns-01, resolver-01,
  public-edge and tailscale-exit-01 on odd days (a security fix should not wait a week), and only when the deployed kernel is not the running one. A server skips the night when a deployment runs, when
  its boot default is not the running system (a testing branch), or when a check fails: a dns host needs the other one resolving and Kea's
  failover healthy; dns-01 also needs the NAS's OpenBao up and unsealed, because the two must never restart together. The resolvers do not check
  each other: neither can query the other, so only the different night separates them. `journalctl -u auto-reboot` says why one was skipped.
  fluxer, the NAS and the desktops never reboot themselves. Every machine with trait `nodeExporter` reports `nixos_reboot_required`, on which home-ops
  alerts (`NixosRebootRequired`, or `NixosAutoRebootMissed` for one that should have done it). Nothing falls back from a kernel that does not
  boot: choose the previous generation in the boot menu (a VPS: the provider's console).
- Staged rollout: push to `testing-<hostname>` (on top of `main`) and only that machine runs
  `switch-to-configuration test`, without touching the bootloader. The host returns to `main` when
  `main` moves past the testing branch (merge the change, then delete the branch). Order for risky changes:
  tailscale-exit-01, then one host of each pair (dns-02, resolver-02), then the rest.
- Waves: `mySystem.comin.deployDelay` (`nixos/modules/comin.nix`; comin's `deployConfirmer`, mode `auto`) makes a host build a
  new commit at once but switch to it later. tailscale-exit-01, dns-02, resolver-02, public-edge, fluxer and the desktops
  have none; dns-01 and resolver-01 wait 30 minutes, so a merge never restarts both hosts of a pair together. The NAS gets a
  longer wait than dns-01, whose unlocker its OpenBao needs to unseal. The wait is time to notice, not a gate: a failed first host does not
  stop the others. To stop them, merge a revert (a new commit starts the wait again) or run `sudo systemctl stop comin` on the host.
  `comin confirmation show` prints what is waiting and `comin confirmation accept` deploys it now. The testing branch waits too.
- Status: comin's Prometheus exporter (`comin_deployment_info`, deployed commit and status) is scraped
  by the cluster Prometheus, with an alert for a failed or stuck deployment. VPSs are scraped over
  their WireGuard tunnels, as node-exporter is today. Desktops also get comin's desktop notifications.
- Module: `nixos/modules/comin.nix`, switched on by the `comin` trait; the comin NixOS module comes from the
  `comin` flake input, pinned to a release tag (Renovate's Nix manager moves it). Desktop notifications are on
  where Plasma is. The exporter listens on port 4243; the firewall admits it from the cluster nodes only (Prometheus scrapes from its node's address; the addresses and the rules are in `nixos/modules/monitoring.nix`, which node-exporter and smartctl-exporter use too), and home-ops `scrapeconfigs/comin.yaml` and `prometheusrules/comin.yaml` scrape it and alert on it. The desktops
  moved from the `autoUpgrade` trait (removed with `nixos/modules/autoupgrade.nix`) in the PR that added it.

### Builds and the binary cache

- comin evaluates and builds on each machine; it downloads whatever the cache already has. CI builds
  every host's closure (every name in `nixosConfigurations`, so a new host needs no CI change) and every package in the
  flake's `packages` (so a package is cached before any host uses it) and pushes them to niks3,
  so machines mostly download ([cache](../cache.md)).
- Everything from nixpkgs comes from cache.nixos.org, which the VPSs reach over the internet like any
  NixOS host. Only what this flake builds itself (the two Caddy builds, the system
  closures) is in niks3, which is reachable from the internal network only ([cache](../cache.md)). The
  VPSs reach it over their WireGuard tunnels to `office-gw`, which forward only named destinations:
  office-gw accepts new TCP 443 to envoy-internal (`10.1.25.42`, where `niks3.greyrock.io` is served) from
  `wg-resolver-01`, `wg-resolver-02`, `wg-public-edge` and `wg-fluxer` (rules `… to niks3 on envoy-internal`,
  each above its tunnel's drop rule; home-ops `docs/network/router-baseline.md` and
  `docs/network/tools/gen_office_gw.py`; NetBox models no firewall rules). The Fedora hosts were not changed,
  so each VPS's NixOS host configuration must add `10.1.25.42/32` to its tunnel peer's allowed IPs (public-edge's
  tunnel installs no routes, `Table = off`, so it needs the route too, `src 10.254.45.2`) and map the name:
  `networking.hosts."10.1.25.42" = [ "niks3.greyrock.io" ]`, since the records are only in the
  internal zone and the VPSs resolve with Quad9. The rule opens all of envoy-internal on 443 to the VPSs, not only
  niks3: Envoy routes by name. comin polls GitHub since 2026-12-28, so a VPS whose tunnel is down still
  gets new commits, and builds what only niks3 has.
  Evaluating the flake on a small VPS also needs memory: measure it on the first VPS.
- comin has no mode that skips local evaluation yet (upstream pull request
  [#207](https://github.com/nlewo/comin/pull/207), unmerged when read).

### Updates and review

- Renovate's lock file maintenance moves both nixpkgs releases, and so every machine, at once and never automerges. On a pull
  request that changes `flake.lock`, CI builds every host and posts one comment with each host's `nvd diff` against
  where the branch leaves `main` (`scripts/flake-diff.sh`, `scripts/closure-diff-comment.py`), updated on every push,
  so a lock PR can be reviewed per host and package.
- Fluxer's image is pinned with its tag and digest in `nixos/modules/fluxer/default.nix` after a `# renovate:` comment,
  read by the regex custom manager for `nixos/**/*.nix` in `.renovaterc.json5`; a package rule on
  `ghcr.io/fluxerapp/fluxer` in `.renovate/autoMerge.json5` sets `automerge: false`: the owner merges its updates.
- CI capacity: the `Flake check` job builds every host in one job, one job at a time on `nix-config-runner`
  (home-ops `kubernetes/apps/actions-runner-system`: the Docker sidecar is limited to 12 CPUs and 40 GiB, the store is one
  persistent 120 GiB claim on `k8s-02`). Checked 2026-12-21 on the Forgejo runner before it, before adding the workstation: the claim's 7-day peak
  use was 41 GiB (`kubelet_volume_stats_used_bytes`), the job's runs that built the desktop with a warm store took 28 to
  83 s (`fjo run list`, PRs #94 to #100). Servers have had their own nixpkgs release since 2026-12-23 and have no desktop
  environment, so each is expected to add little; measure as they are added. Look
  again if a job nears its 90-minute timeout or the claim fills past `max-free`.

### Secrets

- Every host with secrets reads sops files in this repository ([secrets](secrets-plan.md)), but dns-01 and dns-02, which read OpenBao until they are
  replaced; the router and the DNS nodes will start with sops. Each host on OpenBao has its own AppRole (one credential per host,
  never shared), the one home-ops made for its doco-cd agent (home-ops `scripts/openbao/roles/approle/<host>.json`,
  applied by `scripts/openbao/apply.py`; README "Auth and policies"):

  | Host | AppRole | Policy | Bound to (role's `secret_id_bound_cidrs`, `token_bound_cidrs`) |
  |---|---|---|---|
  | dns-01 | `dns-01` | `host-dns-01` | `10.1.20.23/32` |
  | dns-02 | `dns-02` | `host-dns-02` | `10.1.20.25/32` |

  Each policy reads `kv/hosts/<host>/*` plus the shared paths the host's stacks use. Once a host runs NixOS, home-ops
  takes those shared paths from its entry in `scripts/openbao/nixos_hosts.yaml` (the ones its secrets here read
  outside `kv/hosts/<host>/`) instead of `docker/<host>/.doco-cd.yaml`; the policy still grants `kv/hosts/<host>/*`
  itself (home-ops side, below). The agent's own policy cannot
  list, create or change AppRoles or policies (home-ops `.agents/instructions/openbao.instructions.md`); the owner does.
  The addresses are the ones measured from the doco-cd containers; check at each cutover that the NixOS host's
  requests arrive from the same one (a login from another address answers `permission denied`).
- `nixos/modules/openbao-agent.nix`, trait `openbaoAgent`: one `services.openbao-agent` instance, unit
  `openbao-agent-host`, logs in to `https://bao.greyrock.io` with the AppRole and keeps the token in memory only.
  Its files are those of `mySystem.secrets` (next point), at `/run/secrets/<name>` or the place `onDisk` names. The agent
  renders to a root-only staging file and an exec hook (`nixos/modules/openbao-install.sh`) installs it at `path` with its
  owner and mode, then `systemctl try-restart`s the units, so a changed value reaches them within the render interval (5
  minutes for KV v2). When `path` already has the same contents, the hook restarts nothing: that is so after a boot for a file
  outside `/run`. Each file has a oneshot `openbao-secret-<name>` that waits until the file exists; the listed units require
  it and start after it. A file outside `/run` is there after a boot, so its readers start at once with the last value; those of
  `/run/secrets` wait for the first render. The wait ends after 5 minutes and the units stay down,
  except with `mySystem.openbaoAgent.waitForServer`, which the trait `kea` sets (dns-01 and dns-02): there it has
  no limit, and a deployment that starts such a unit while OpenBao is away waits as long. DHCP goes on in the meantime.
- `nixos/modules/secrets.nix`, `mySystem.secrets.<name>`: how a module asks for a file with secrets, wherever the host's come from. `values` names each
  one by its OpenBao `path` and `key`, and `content` is the file as a function of them; then `owner`, `group`, `mode` (default `0400`) and the
  `units` that read it. A reader takes the place from `.path`. The host's trait decides: `openbaoAgent`, or `sops`, and never both. With `sops`,
  sops-nix writes the files when the system is activated, before any unit starts and without the network, and a deployment that changes one restarts its units, but not a oneshot, which reads it the next time it runs.
- The AppRole `role_id` and `secret_id` are the files `role_id` and `secret_id` in `/var/lib/openbao-agent/approle/`
  (root, mode 0400), placed at install: nixos-anywhere `--extra-files` from a tmpfs directory, as Ansible writes
  `/var/opt/doco-cd/openbao-approle` today. The owner mints a new `secret_id` for the host's AppRole for the install
  and stores it with the `role_id` in `kv/admin/approle/<host>` (a new version); the Fedora host's `secret_id` is
  destroyed once the NixOS host is up. Destroy it by accessor, which needs no secret value: before minting, the owner
  saves the existing accessors (`bao list -format=json auth/approle/role/<host>/secret-id`), and afterwards destroys
  each with `bao write auth/approle/role/<host>/secret-id-accessor/destroy secret_id_accessor=<accessor>`
  ([Install (step 13)](#install-step-13), steps 1 and 6, has the commands). They never enter the repository.
- The OpenBao unseal server on dns-01 reads the break-glass vault: its three files come from the owner's 1Password,
  a step the owner runs ([Install (step 23)](#install-step-23), step 1). Until it is back, the NAS OpenBao cannot
  unseal itself after a restart, so dns-01 is converted while the NAS stays up.

#### What the VPSs read

Each file is in `secrets/<host>/`, for that host's key and the owner's. What is the other end of a key in the cluster is in 1Password there, and both are changed
together. `<host_>` is the host's name with underscores, as in `resolver_02_machine_password`.

| File and keys | Hosts | Name at the issuer | Issuer | Used by |
|---|---|---|---|---|
| `crowdsec.yaml`: `bouncer_key_<host_>`, `<host_>_machine_password` | all four | the key's name | generated; the other end is the cluster's CrowdSec, `op://Kubernetes/crowdsec` | the firewall bouncer, the CrowdSec agent |
| `gatus.yaml`: `<host_>_home_heartbeat_token` | resolver-01, resolver-02, public-edge | the key's name | generated; the other end is Alertmanager, `op://Kubernetes/gatus` | Gatus |
| `pushover-gatus.yaml`: `password` | the same three | the application of every Gatus (accepted exception) | Pushover; the cluster's is `op://Kubernetes/pushover-gatus` | Gatus |
| `pushover.yaml`: `userkey_todd` | the same three | the owner's user key, which names a receiver and is not a login | Pushover | Gatus |
| `google-trust-services-eab-caddy.yaml` (resolvers), `google-trust-services-eab.yaml` (public-edge, fluxer): `kid`, `hmac` | all four | the key ID `kid` | Google Trust Services (`gcloud publicca external-account-keys create`) | Caddy |
| `desec-caddy.yaml`: `token` | resolver-01, resolver-02 | `caddy - <host>` | deSEC ([below](#caddys-desec-tokens)) | Caddy |
| `public-edge-acme.yaml`: `username` | public-edge, fluxer | none: the e-mail address of the ACME accounts | | Caddy |
| `smtp2go.yaml`: `password` | fluxer | the SMTP user `cadshosting-fluxer` | SMTP2GO, Sending > SMTP Users | Fluxer |
| `backblaze-b2-backups.yaml`: `access_key_id`, `secret_access_key`, `endpoint`, `region` | fluxer | `bonk-squad-fluxer` | Backblaze, application keys | `fluxer-backup-sweep` |
| `gatus-fluxer-backup-heartbeat.yaml`: `token` | fluxer | the key's name | generated; the other end is `gatus-cadshosting`, `op://Kubernetes/gatus-fluxer-backup-heartbeat` | `fluxer-backup-sweep` |

The hosts' own keys are `sops - <host> age key` in the owner's 1Password, vault Infrastructure, and `/var/lib/sops-nix/key.txt` on each host (made and placed
2027-01-02). An install has to bring that file: in the install steps below it takes the place of the AppRole's two files in the `--extra-files` tree
(`var/lib/sops-nix/key.txt`, root, 0400), and no AppRole is minted. The tunnel's key, `var/lib/wireguard/wg-home.key` there, is
`op://Infrastructure/wireguard-<host>/private_key` since 2027-01-02, where those steps say `kv/ansible/<host>/wireguard-mikrotik`.

#### Caddy's deSEC tokens

`greyrock.io` is hosted at deSEC. Caddy on nas, dns-01, dns-02, resolver-01 and resolver-02 gets its certificate with a DNS challenge
there, each host with a token of its own. These replace the Cloudflare tokens `caddy - <host>` (`kv/hosts/<host>/cloudflare-caddy`)
that the install steps below and in [nas](nas.md) name, and the secret `caddy-desec-env` replaces their `caddy-env`.

| Name at the issuer | Issuer | Stored at | Used by |
|---|---|---|---|
| `caddy - <host>`, one per host | deSEC, Token Management | `secrets/<host>/desec-caddy.yaml`, `token`; for dns-01 and dns-02 `kv/hosts/<host>/desec-caddy#token` | that host's Caddy (`nixos/modules/internal-caddy.nix`) |

A new token for a host with sops goes into its file as [the NAS's](nas.md#credentials) does.

A token may write only the TXT records at `_acme-challenge.greyrock.io`. deSEC cannot limit reading, so it can read every zone of the
account. The hosts share that one record set, and the plugin reads and rewrites it whole: two hosts that renew at the same moment
can remove each other's challenge, and the one that fails tries again. Caddy waits 5 minutes (`propagation_delay`), because deSEC's
servers do not all have a change at once, and then does not check: a resolver can still have another host's answer cached.

#### OpenBao unlocker keys

The unlocker's static seal key and TLS key are on dns-01 only as `/var/lib/openbao-unseal/<name>.cred`, encrypted to its
TPM 2.0 with `systemd-creds` and decrypted by systemd when `openbao` starts (`LoadCredentialEncrypted`,
`nixos/modules/dns/openbao-unseal.nix`). The certificate beside them, `tls.crt`, is public. The originals are in the owner's
1Password (home-ops `scripts/openbao/README.md`, "Break-glass items").

- **Protects:** the disk away from dns-01 (stolen, copied, thrown away). Not the whole machine: Secure Boot is off, so
  someone who has it can start another system and ask the TPM. Not against root on the running host.
- **Not bound to the boot state** (`--tpm2-pcrs=`): a firmware or kernel update does not lock the keys out.
- **A cleared TPM or a new mainboard** makes the `.cred` files useless. `openbao` then does not start; make the files again
  from the originals.
- **`openbao` is not restarted by a deployment** (nixpkgs sets `restartIfChanged = false`), so a new file or key number takes
  effect at `systemctl restart openbao` or the next reboot. Put a new `.cred` file in place before merging a change that
  names it: the host reboots itself.

Making a file, as root on dns-01, with the original in `/run` (tmpfs), here `tls.key`. `--name` must be the credential's name,
and a static key's file must have no trailing newline:

```sh
systemd-creds encrypt --with-key=tpm2 --tpm2-pcrs= --name=tls.key /run/unlocker/tls.key /var/lib/openbao-unseal/tls.key.cred
systemd-creds decrypt --name=tls.key /var/lib/openbao-unseal/tls.key.cred - | cmp - /run/unlocker/tls.key && rm /run/unlocker/tls.key
systemctl restart openbao
```

Replacing the static key takes two deployments. Store the new key in 1Password first.

1. Make `static-<new>.key.cred`, in the module set `staticKey` to the new number, add the old key's credential and
   `previous_key_id` and `previous_key` beside the current ones, merge, and restart
   `openbao` once comin has deployed it: OpenBao opens its data with the old key and encrypts its root key again with the new one
   (`core.autoseal: upgrading recovery key` and `upgrading stored keys` in its log).
2. Remove the two `previous_key` settings and the old key's credential, merge, and restart `openbao`. When it
   unseals with the new key alone, delete the old `.cred` file.

### DHCP and names on the router

`nixos/modules/dhcp-node/`, trait `dhcpNode`: one Kea without a partner, and BIND with the internal zones. **No host has it yet**; the gateway gets it in
[step 4](dns-redesign-plan/step-04-dhcp.md), once the old pair has stopped. The host needs the trait `sops`. It sets `mySystem.dhcpNode` (`interfaces`, `relayInterface`, `ddns`, `hostnames`) and
`mySystem.bind.internal`; the options' descriptions are in the modules. The old pair on dns-01 and dns-02 is the module `nixos/modules/kea/`, trait `kea`, until step 4, task 5.

- **Configuration:** the networks are `nixos/modules/kea/kea-base.json`, which the old pair reads too; `kea-config.nix` takes out what is for a pair and adds `ping_check`, `match-client-id` off and
  a million retries, five seconds apart (58 days), for a socket that could not be opened. The build checks the result with `kea-dhcp4 -t`, without the interfaces, so it does not notice a wrong interface name.
- **Reservations** are one encrypted file, `secrets/gateway/reservations`, changed only with `scripts/reservations.py`. `kea-config.service` joins it with the configuration, has `kea-dhcp4 -T` check it, which loads the hooks too, and then the
  running Kea take it (`config-set`), and writes it to `/var/lib/kea/kea-dhcp4.conf` only when Kea has taken it. While Kea does not run, the checked one is written at once only if that file is missing or `kea-dhcp4 -T` refuses it. A refused one changes nothing on the disk, and the metric `kea_config_applied` is 0, as it is while the service does not run (alert `KeaConfigNotApplied`, home-ops).
  When the running Kea refuses one, it may answer no client any more while it still names its old configuration; so it always gets the last one again. An answer that is lost counts as refused. It is not sent again until it changes, Kea's configuration changes or `kea-config.service` is restarted. Every 30 seconds it is tried again if Kea did not take its last one back either. One that `kea-dhcp4 -T` refuses never reaches Kea and is only checked again.
  Kea itself starts from that file, without `kea-config.service`. It waits until the file and its interfaces are there, but not for their addresses.
- On the disk nobody owns Kea's files (`nobody:nogroup` in `/var/lib/private/kea`): systemd maps them for a unit with a dynamic user. A file copied there needs that owner, or Kea does not start.
- `ddns` makes Kea register names in BIND (`kea-dhcp-ddns`) and gives reserved devices a lease of 7 days; `hostnames` limits which reserved devices get their name.
- **BIND** (`nixos/modules/bind/`) listens on port 5301, on loopback and the host's own address. The zone files in `/var/lib/named` are the only place with the names Kea wrote. A primary without them fetches them
  from a DNS node, and does not start when it cannot; `newZones` names the zones that may start empty: all at the very first install, a zone that is added, otherwise none.
- The hosts' fixed names are in `nixos/dns-static.nix`. `dns-static.service` writes them, with their PTR records, at the start, on a change and every 15 minutes: a lease that ends can take a static PTR with it.
- **Network boot** is the trait `matchbox` (`nixos/modules/matchbox.nix`): iPXE over TFTP or HTTP, and Matchbox with one profile for every machine, the NixOS installer of this flake's nixpkgs with the owner's and the agent's SSH
  keys. It installs and wipes nothing by itself. Kea sends only VLANs 10 and 20 there; without the trait they keep the old pair's netboot.xyz.
- **Ports:** the modules list them in `mySystem.firewall` (`nixos/modules/firewall.nix`): `allow` is what may reach a service, `connect` what a service has to reach. On every host of today `allow` becomes iptables rules;
  the router's own firewall reads both lists. 67 from the router's networks, the relay and VLANs 10 and 20; 5301 from and to the DNS nodes; 69 and 80 from VLANs 10 and 20. The exporters are in `mySystem.monitoring.ports`.
- Metrics on the own address: Kea 9547, BIND 9119, `kea_config_applied` on the node exporter.

`nixos/tests/dhcp.nix` (check `dhcp`) moves the leases from the old pair to the router and goes on to a power cut, with a relay, a DNS node's BIND and a machine without a disk that boots the installer.

### The router

`nixos/modules/gateway/` (trait `gateway`) is the router of [gateway.md](gateway.md). No host has it yet. Who may reach what is in `policy.nix`, which [gateway-rules.md](gateway-rules.md) puts in words: change both.

| File | What |
|---|---|
| `networks.nix`, `network.nix` | Each network once; links, VLANs and the provider's port, by systemd-networkd |
| `tunnels.nix` | The four tunnels, which a restart of networkd leaves alone |
| `policy.nix`, `firewall.nix` | The rules, and the guard that stands in for them. Ports of a service come from `mySystem.firewall` |
| `bgp.nix` | FRR with a filter for each peer, and the watch that takes the default route back when the provider's router is silent |
| `ipv6.nix`, `prefix.py` | `office-crs309`'s /59 |
| `relay.nix` | DHCP to the old pair, until step 4 |
| `blocked.nix`, `shaping.nix`, `services.nix` | Block lists; line speed; clock, log, public name, netconsole |
| `safeguards.nix`, `undo.py` | Memory, and taking back a change that cuts the house off |
| `../boot-fallback.nix` | The watchdog, and the system before when a new one fails to start three times |
| `../../installer.nix` | The installer that needs no network |

- **A switch is refused** while the last one is still being tried (about two minutes, at most five after it ended), while the firewall's real rules are not loaded, while the provider, `office-crs309`, a BGP session or every VPS is away, and for a system that was taken back before (`/var/lib/gateway-undo/bad`). `NIXOS_NO_CHECK=1` passes.
- `journalctl -u gateway-undo` says what was missing. When only the internet is missing at the first boot of a system, it waits and takes nothing back; the metric is `gateway_change_undone`.
- `mySystem.comin.deployAt` is for updates at a fixed time. When something is away then, the update waits for the next night. `sudo comin confirmation accept` does one at once.

`nixos/tests/gateway.nix` (check `gateway`) asks from a device in each network for every other one, on twelve ports, and compares with the table written a second time in `gateway.py`. Then it breaks things: rules that do not load, a silent provider, a changed prefix, a change that cuts only the tunnels, a restart through a real boot loader into the last system that worked, a start without the trunk. What takes longer to show is in `scripts/test-gateway-undo.py`, and broken lists and prefixes in `scripts/test-gateway-feeds.py`.

### DNS nodes

`nixos/modules/dns-node/`, trait `dnsNode`: dnsdist, Blocky, Knot Resolver and BIND. **No host has it yet**; ns-01 is the first, in
[step 5, task 2](dns-redesign-plan/step-05-ns-01.md#task-2-ns-01). The host needs the trait `sops`. It sets `mySystem.dnsNode.address`, and `announce` and `peers` when it is their turn.
Who gets which answer is the table in the [DNS design](dns-redesign.md#the-dns-nodes).

- **dnsdist** (port 53) has those rules, except for `cadshosting.com`, which comes in step 11, task 5. For guests `greyrock.io` is as the internet has it, and only `voucher.greyrock.io` comes from the cluster. For everyone else `greyrock.io` is not copied: names below it are asked of the cluster's BIND (`addresses.clusterDns`), and of recursion when that answers NXDOMAIN with an empty answer section (not for an alias without a target, nor for NOERROR without data). While the cluster is away they fail, and
  nothing else does. The name `greyrock.io` itself always goes to recursion, for its mail records. Blocky and BIND ask recursion through `127.0.0.1:5304`.
- **Recursion:** dnsdist asks Knot, which asks the two VPSs. On a SERVFAIL, and while the VPSs do not answer, dnsdist itself asks Quad9 and Cloudflare over TLS. Without internet, once the health checks
  have seen that (within 15 s), answers up to a day old come at once from a second port of Knot, made for that with Lua (`knot.nix`). BIND asks recursion too, for an alias from `internal.greyrock.io` to a public name.
- **Blocky** blocks with the lists on its disk and fetches them every four hours. It has no cache, and waits six seconds for Knot, which needs `blocky-timeout.patch`; the build fails on another version of Blocky until
  someone has looked at the patch. `dga7`, `Typo` and the fake news list block only the names in them and nothing below. A node whose disk has no lists yet does not announce until they are there; if the download fails
  then, it is tried again after four hours or at a restart.
- **BIND** is the module of the router, here a secondary of the internal zones, which the router can take back from here. Each node also has a zone of its own, `bind-check.internal.greyrock.io`.
- **The shared address** `10.1.25.22`: `dns-shared-address.service` asks on every node whether BIND, Blocky and Knot answer, with two seconds between rounds. With `announce` it gives the host the address after three good rounds in a row and takes it away after three bad ones, and FRR
  announces it to `office-crs309`. Nothing in the check needs the internet, the cluster or the router. For Blocky it asks for a made-up name below `*.doubleclick.net` of the Pro++ list, which has to be blocked; Knot has an address for it, so a
  Blocky that lets everything through is seen. Metrics: `dns_shared_address_{wanted,announced,check}`, from the node exporter.
- **Probes**, once a minute and for the metrics only (`probes.nix`): `dns_filter_probe_success` for a name that must be blocked and a public one, asked of Blocky as a filtered client; `dns_zone_expiry_timestamp_seconds` for each
  copied zone; with `announce`, `dns_bgp_established` for each BGP neighbor.
- **Log:** Vector sends the journal to VictoriaLogs with `node` and `app` (the unit), all but the queries of the probes, of the check above and of dnsdist's own check of Blocky. Blocky's queries also have `client_ip`, `question_name`, `question_type`, `answer`, `response_code`,
  `response_type`, `response_reason` and `duration_ms`. Up to 1 GiB waits on the disk while that is away; when that is full, new entries are dropped.
- **Metrics** of all parts on port 9153 of the own address, from Vector, with the label `part`. The parts' own ports can also change settings and stay on loopback.
- The TSIG key `transfer-<host>` is `secrets/<host>/bind-transfer-tsig.yaml`, made and recorded at the install.

Measured in the VM test `dns` (`nixos/tests/dns.nix`): a part that stops takes the node out after 6 to 7 seconds, lost power after 9. One VPS away costs a question now and then two to four seconds;
both away, the fallback answers after about 5.

### Installing

- Every host: nixos-anywhere from the owner's desktop against the running Fedora host (`todd`, passwordless sudo). It
  kexecs into an installer in memory, partitions with disko and installs the host's configuration; no ISO, USB stick or
  PXE boot. RackNerd has no DHCP, so a VPS's static address is in its host configuration before the first boot.
- The kexec installer (nix-community/nixos-images `nix/kexec-installer`, read 2026-12-22: `kexec-run.sh`,
  `restore_routes.py`, `restore-remote-access.nix`) saves `ip --json addr` and the routes before the kexec and writes a
  systemd-networkd unit per interface, matched by MAC, with `DHCP = yes`. Static addresses and routes are written back
  as they were; an address the system got by DHCP is only passed as a hint, so the installer asks Kea again with its
  own client identifier. It copies the host keys and the public keys of root's and the sudo user's `authorized_keys`,
  so the installer answers `root@` with the same host key and the owner's key.
- kexec is allowed on the local hosts too: read 2026-12-22 over SSH as tank, `tailscale-exit-01`, `dns-01` and `dns-02`
  all have `kexec_load_disabled` 0, lockdown `[none]`, Secure Boot disabled (`mokutil --sb-state`) and 64 GB of
  memory. dns-01 and dns-02 have static addresses (written back by the installer); tailscale-exit-01 uses DHCP.
- Fallback when the kexec installer cannot be reached: the NixOS netboot installer over PXE
  ([install](../migration/install.md)); nixos-anywhere also installs onto it (it sees `VARIANT_ID=installer` and skips
  the kexec).
- VPS disk: `nixos/modules/disk-bios.nix` (`mySystem.disk.bios.enable`; `device`, default `/dev/vda`;
  `swapSize`, default `4G`): GRUB on GPT with a 1 MiB BIOS boot partition (EF02) first, a swap partition beside zram,
  and one ext4 volume for `/` (label `nixos`, `/boot` on it). disko points `boot.loader.grub.devices` at the disk.
  resolver-02 uses it; the flake's `checks` (`disk-bios-system`, `disk-bios-disko`) also evaluate it in a minimal
  server. The swap is larger than Fedora's 1 GiB because the 2 GiB VPSs
  evaluate the flake themselves (comin); set it from the first VPS's measured evaluation.

#### VPS readings

Read 2026-12-22 over SSH as tank (`/proc/meminfo`, `free`, `nproc`, `lsblk`, `sudo sfdisk -d /dev/vda`, `blkid`,
`/sys/firmware/efi`, `/proc/cmdline`, `systemd-detect-virt`, `/proc/sys/kernel/kexec_load_disabled`,
`/sys/kernel/security/lockdown`). All four are KVM guests with one virtio disk `/dev/vda` (no by-id name with a
serial), boot from BIOS (no `/sys/firmware/efi`) with GRUB, allow kexec (`kexec_load_disabled` 0, lockdown `none`),
and run zram swap beside the disk swap.

| VPS | Memory (`MemTotal`) | CPUs | Disk | Partition table today | GRUB root |
|---|---|---|---|---|---|
| `resolver-01.vps.greyrock.io` | 2000600 kB (1953 MiB) | 2 | 37580963840 B (35 GiB) | GPT: 1 MiB BIOS boot (EF02), 1 GiB swap, 34 GiB ext4 | `(hd0,gpt3)` |
| `resolver-02.vps.greyrock.io` | 2000596 kB (1953 MiB) | 2 | 37580963840 B (35 GiB) | same as resolver-01 | `(hd0,gpt3)` |
| `public-edge.vps.greyrock.io` | 2000600 kB (1953 MiB) | 2 | 37580963840 B (35 GiB) | same as resolver-01 | `(hd0,gpt3)` |
| `fluxer.vps.greyrock.io` | 3994916 kB (3901 MiB) | 4 | 64424509440 B (60 GiB) | MBR (`dos`): 58 GiB ext4 (bootable), 2 GiB swap (not in use) | `(hd0,msdos1)` |

The three GPT disks' partition names are disko's (`disk-main-boot`, `disk-main-swap`, `disk-main-root`), and every VPS
has an ISO labelled `nixos-minimal-26.11-x86_64` in its CD drive (`/dev/sr0`).

nixos-anywhere's kexec installer needs at least 1.5 GB of RAM, excluding swap (upstream `docs/requirements.md`; its
README says 1 GB): every VPS has more (2.05 GB on the three small ones, 4.09 GB on fluxer). If the small ones run short
during the install, upstream's `docs/howtos/limited-ram.md` gives `--no-disko-deps`, which keeps disko's tools out of
the in-memory installer.

#### tailscale-exit-01

`nixos/hosts/tailscale-exit-01/` (step 9, 2026-12-22), written from home-ops `ansible/tailscale-exit-01/playbook.yaml`
and `docker/tailscale-exit-01/` (both removed by home-ops #1858; read them in its history), with facts read on the Fedora host over SSH as tank (`hostnamectl`, `lsblk`,
`ls -l /dev/disk/by-id/`, `/sys/firmware/efi`, `/sys/bus/pci/devices`, `ip`, `nmcli`, `chronyc sources`, `tailscale
debug prefs` in the container):

| Part | Fedora today | NixOS |
|---|---|---|
| Disk | `/dev/nvme0n1`, WD_BLACK SN770 1TB, serial `24101J810574`; UEFI | `disko.nix`: `/dev/disk/by-id/nvme-WD_BLACK_SN770_1TB_24101J810574`, 1 GB ESP at `/boot` (systemd-boot, 10 entries), ext4 `/`; zram, no swap partition |
| Network | NetworkManager, DHCP on `eno1` (ixgbe; `eno2` to `eno4` not cabled), reservation `10.1.20.20` | systemd-networkd, DHCPv4 and router advertisements on `eno1` (`mySystem.network.dhcpInterface`); DNS and NTP from the lease, systemd-resolved and timesyncd |
| Tailscale | container `tailscale/tailscale`, host network, `TS_*` settings | `nixos/modules/tailscale-router.nix` (trait `tailscaleRouter`): `services.tailscale` with `useRoutingFeatures = "server"` (IPv4 and IPv6 forwarding), UDP 41641 open, and `tailscaled-set.service` running `tailscale set` with the same preferences (exit node, the seven home prefixes, source NAT, no stateful filtering, no Tailscale DNS or SSH, auto update off) |
| Exporters | node-exporter (9100) and smartctl-exporter (9633) containers, ports open to all | `nixos/modules/monitoring.nix` (traits `nodeExporter`, `smartctlExporter`): the nixpkgs exporters on the same ports, open to the cluster nodes only; the scrape targets (`tailscale-exit-01.internal.greyrock.io:9100`, `:9633`) do not change |
| Firewall | firewalld, public zone: ssh, dhcpv6-client, 41641/udp, 9100/tcp, forwarding | NixOS firewall: 22, 41641/udp, the exporters and comin (4243) from the cluster nodes; forwarding is not filtered |
| sshd | `todd` with `todd.pub` and `tank.pub`, no root or password login, hybrid post-quantum key exchange only, 3 tries, 20 s grace | the same (`ssh.nix` and `server.nix`); passwordless sudo for `todd` |
| Updates | rpm-ostree staged daily, weekly reboot, greenboot, doco-cd | comin (trait `comin`); no reboot timer (comin never reboots) |

Evaluated: `scripts/flake-check.sh` checks it with the other configurations; the evaluated configuration has
NetworkManager off, networkd and resolved on, `net.ipv4.conf.all.forwarding` and `net.ipv6.conf.all.forwarding` true,
UDP 41641 and TCP 22 open, the exporter and comin rules for the three scrapers, no home-manager users and the LTS kernel.

#### Install (step 10)

Every block runs from the desktop, in fish. On 2026-12-22 the agent ran them, at the owner's request, with tank's key
(the `ssh` options from `AGENTS.md`, and `-i <tank's key>` plus the same options as `--ssh-option` for nixos-anywhere;
the host's `todd` and the installer's `root` both accept tank's key). Kea holds `10.1.20.20` for the client identifier that asked
last, so a new system asking with a different one gets a pool address. The lease is therefore deleted on both Kea
servers before the kexec and again before the first boot, as home-ops `docker/tailscale-exit-01/README.md` (Reinstall
step 5) did. The lease commands go through `kea-sync`, which already talks to Kea's control socket. The outage lasts
from the first `systemctl stop` in step 1 until the first boot.

1. Check the disk, stop Docker (this stops `tailscale` and doco-cd, so nothing restarts the node and the state stays as
   copied), copy the state to dns-02 and into a tmpfs directory for `--extra-files`, and compare the three checksums:

   ```fish
   command ssh tailscale-exit-01.internal.greyrock.io 'lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE; ls -l /dev/disk/by-id/ | grep 24101J810574'
   command ssh tailscale-exit-01.internal.greyrock.io 'sudo systemctl stop docker.socket docker.service'
   command ssh tailscale-exit-01.internal.greyrock.io 'sudo cat /var/lib/docker/volumes/02-tailscale_state/_data/tailscaled.state' | command ssh dns-02.internal.greyrock.io 'sudo install -m 0600 /dev/stdin /root/tailscaled.state'
   set D $XDG_RUNTIME_DIR/tailscale-exit-01-files
   install -d -m 755 $D $D/var $D/var/lib; install -d -m 700 $D/var/lib/tailscale
   command ssh dns-02.internal.greyrock.io 'sudo cat /root/tailscaled.state' | install -m 600 /dev/stdin $D/var/lib/tailscale/tailscaled.state
   command ssh tailscale-exit-01.internal.greyrock.io 'sudo sha256sum /var/lib/docker/volumes/02-tailscale_state/_data/tailscaled.state'
   command ssh dns-02.internal.greyrock.io 'sudo sha256sum /root/tailscaled.state'
   sha256sum $D/var/lib/tailscale/tailscaled.state
   ```

   It must be the only disk: 931.5G, WD_BLACK SN770 1TB, serial `24101J810574`. Go on only if the checksums match. The
   directories are 755 because `--extra-files` copies their modes onto the new root.

2. Delete the lease for `10.1.20.20` on both Kea servers (the function stays defined for step 4):

   ```fish
   function kea --argument-names host cmd
       echo 'import socket,json,sys
   s=socket.socket(socket.AF_UNIX)
   s.connect("/run/kea/kea4-ctrl-socket")
   s.sendall(json.dumps({"command":sys.argv[1],"arguments":{"ip-address":"10.1.20.20"}}).encode())
   print(b"".join(iter(lambda:s.recv(4096),b"")).decode())' | command ssh $host.internal.greyrock.io sudo docker exec -i kea-sync python3 - $cmd
   end
   kea dns-01 lease4-del; kea dns-02 lease4-del
   ```

3. Install, without the reboot (this wipes the disk):

   ```fish
   nix run nixpkgs#nixos-anywhere -- --flake git+https://github.com/greyrock-labs/nix-config#tailscale-exit-01 --target-host todd@tailscale-exit-01.internal.greyrock.io --phases kexec,disko,install --extra-files $D --ssh-option ControlMaster=no --ssh-option ControlPath=none
   ```

   If it cannot reach the host after the kexec, the installer took a pool address. `kea dns-01 lease4-get` shows who
   holds `10.1.20.20`. Find the installer's address at the BMC console (`kvm-tailscale-exit-01`, `ip -br a`) and run
   the same command with `--target-host root@<address> --phases disko,install`.

4. Check the state and the boot order, set a console password for `todd` (SSH stays key-only), delete the installer's
   lease and boot the system:

   ```fish
   function inst; command ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@tailscale-exit-01.internal.greyrock.io $argv; end
   inst 'sha256sum /mnt/var/lib/tailscale/tailscaled.state; ls -ld /mnt /mnt/var/lib/tailscale; nix --extra-experimental-features "nix-command flakes" run nixpkgs#efibootmgr'
   inst -t "nixos-enter --root /mnt -c 'passwd todd'"
   kea dns-01 lease4-get; kea dns-02 lease4-get
   kea dns-01 lease4-del; kea dns-02 lease4-del
   inst 'umount -R /mnt; reboot'
   ```

   The checksum must match step 1, `/mnt` must be `drwxr-xr-x` and `/mnt/var/lib/tailscale` `drwx------`, and
   `Linux Boot Manager` must be first in `BootOrder` (the kexec installer has no `efibootmgr`, hence `nix run`). The
   `passwd` line needs someone at the keyboard; if it is skipped, set the password after the first boot with
   `command ssh -t tailscale-exit-01.internal.greyrock.io sudo passwd todd`. The firmware drops the old `Fedora` boot
   entry by itself at the first boot (its partition is gone).

5. After the first boot (the host key is new):

   ```fish
   ssh-keygen -R tailscale-exit-01.internal.greyrock.io
   command ssh tailscale-exit-01.internal.greyrock.io 'ip -br -4 a show eno1; sudo tailscale status --self --peers=false; sudo tailscale debug prefs | grep -A12 AdvertiseRoutes; sudo journalctl -u tailscaled -b | grep -i -m3 netfilter; systemctl is-active tailscaled comin prometheus-node-exporter prometheus-smartctl-exporter; systemctl show tailscaled-set -p Result'
   ```

   Expected: `eno1` has `10.1.20.20`, the node is at its old address (`100.96.213.69`), the seven routes and the exit
   node are advertised, the four units are `active` and `tailscaled-set` (a oneshot, `inactive` once done) has
   `Result=success`. The journal shows the netfilter mode tailscaled chose (the
   container forced nftables; NixOS leaves the choice to tailscaled). Then, from a phone off Wi-Fi: a home address
   answers, and with the exit node set to tailscale-exit-01 the public address is home's. Never log the node in again:
   a new login makes a new node, whose routes and exit node need approval. Then remove the copies:

   ```fish
   command ssh dns-02.internal.greyrock.io 'sudo rm /root/tailscaled.state'
   rm -r $XDG_RUNTIME_DIR/tailscale-exit-01-files
   ```

6. The agent merges home-ops #1857, which adds `tailscale-exit-01.internal.greyrock.io:4243` to the `comin` scrape
   config. It is held until the host is up, because nothing listens on 4243 before then. Then it checks Prometheus:
   `up{instance=~"tailscale-exit-01.*"}` is 1 for node-exporter, smartctl-exporter and comin, `smartctl_device` names
   `nvme0`, and `comin_deployment_info` shows `main` deployed. `TargetDown` is counted per job, so the existing `comin`
   silence covers this host too; if the host goes down, it still alerts through its node-exporter target.

#### resolver-02

`nixos/hosts/resolver-02/` (step 12, 2026-12-22), written from home-ops `ansible/dns-upstream/` and
`docker/resolver-02/`, with facts read on the Fedora host over SSH as tank (`hostnamectl`, `ip -br link`, `ip -br a`,
`ip route`, `lsmod`, `resolvectl dns`, `chronyc sources`, `docker ps`, `docker volume ls` with `du`, `wg show wg-home`,
`free`). The role is shared with resolver-01, which differs only in the host file's values.

Since [2026-12-31](dns-redesign-plan/built.md#the-vpss-run-knot) this host and resolver-01 run Knot Resolver, not Technitium: no console, no
`technitium-settings`, and the names `resolver-0N.greyrock.io` are gone. The table and the runbook below are the install of 2026-12-22. Technitium's state stays in
`/var/lib/private/technitium-dns-server` until [step 11, task 3](dns-redesign-plan/step-11-clean-up.md#task-3-technitiums-state-on-the-vpss) of the plan; the logins `kv/hosts/resolver-0N/technitium` had no reader
any more and were soft-deleted on 2026-12-31.

| Part | Fedora today | NixOS |
|---|---|---|
| Disk, boot | `/dev/vda`, GPT, BIOS, GRUB | `disk-bios.nix`: the same layout with 4 GiB swap; `hardware.nix` imports the QEMU guest profile |
| Network | NetworkManager, static `64.188.8.13/24` via `64.188.8.1` on `ens3` (MAC `00:16:3c:97:22:4d`), DNS Quad9; IPv6 auto (link-local only, no global address) | systemd-networkd (`mySystem.network.static` in `server.nix`, matched by MAC): the same address, gateway and DNS, router advertisements accepted |
| Tunnel | `wg-quick@wg-home`: `10.254.53.6/32`, endpoint `home-wan.greyrock.io:51832`, MTU 1420, keepalive 25, allowed IPs office-gw, dns-01, dns-02, k8s-01, OpenBao, Internal | `wg-home.nix` (trait `wgHome`, networkd): the same, plus `10.1.25.42/32` (niks3), and `bao.greyrock.io` and `niks3.greyrock.io` in `/etc/hosts`; office-gw's public key in the host file; `wg-home-endpoint` (a oneshot after the network is up, and a 5-minute timer) sets the endpoint to `home-wan.greyrock.io`'s IPv4 address, since networkd may take its AAAA record at boot (resolver-01's first boot) and never resolves it again |
| Technitium | container, host network, DNS on the tunnel address, console on 127.0.0.1:5380; settings applied by Ansible's `technitium` tag | `services.technitium-dns-server` (`resolver.nix`, trait `resolver`); `technitium-settings.service` applies the tag's settings through the API after every start, logging in with `kv/hosts/resolver-02/technitium` |
| Reverse proxy | Traefik container, `10.254.53.6:443`, `*.greyrock.io` from Google Trust Services (Cloudflare DNS challenge), Docker labels for the two routers | Caddy (`services.caddy` with `pkgs/caddy-cloudflare`): `10.254.53.6:443` only, `*.greyrock.io` from Google Trust Services (Cloudflare DNS challenge), TLS 1.3 with `x25519mlkem768` first as before, HTTP/1.1 and HTTP/2, a host matcher per name, anything else aborted; its own Cloudflare token and EAB key from OpenBao (`caddy-env`: `kv/hosts/resolver-02/cloudflare-caddy` `password`, `kv/hosts/resolver-02/google-trust-services-eab-caddy` `kid` and `hmac`) |
| Gatus | container, 127.0.0.1:8080, heartbeat and dns-01/02 public-name checks, Pushover | `services.gatus` with the same configuration; tokens from OpenBao (`gatus-env`) |
| Names at home | dexd container writing the two records to dns-01 from Traefik's labels | none on the host: the `resolvers` DNSEndpoint in home-ops (Decisions); dexd is already gone from both Fedora resolvers |
| CrowdSec | agent and firewall bouncer containers reporting to the cluster LAPI; sshd journal, `custom/gafam-asn`, home-WAN whitelist | `crowdsec.nix` (trait `crowdsec`): `services.crowdsec` without a local API, the same collections, parser, scenario and whitelist; `services.crowdsec-firewall-bouncer` in iptables mode on INPUT and FORWARD; machine password and bouncer key from `kv/cluster/crowdsec` |
| Geo-block | ipset `countries-blocked` (RU IL IR CN KP BY CU) from ipdeny.com, timer at boot and Sundays 03:00 | `geo-block.nix` (trait `geoBlock`): the same set and schedule; the drop rule is first in the NixOS firewall's input chain |
| Firewall | firewalld: public SSH only; `wg-home` zone: 53 from dns-01, dns-02, k8s-01; 443 from Internal and k8s-01; 9100 from k8s-01 | NixOS firewall: 22; on `wg-home` only, the same 53 and 443 rules, and 9100 and comin's 4243 from k8s-01 (`mySystem.monitoring.interface`) |
| Exporters | node-exporter container on the tunnel address | `services.prometheus.exporters.node` (trait `nodeExporter`) |
| Secrets | doco-cd's OpenBao agent, AppRole `resolver-02` | `openbao-agent.nix`, the same AppRole, the paths `.doco-cd.yaml` read except Traefik's, and Caddy's own two (the `technitium-dexd` token is no longer used) |
| Updates | rpm-ostree, Sunday 04:00 reboot, doco-cd | comin; no reboot |

The locked nixpkgs has Technitium 15.6.2, Gatus 5.38.0, node-exporter 1.13.1 and the bouncer 0.0.38, as deployed;
CrowdSec 1.8.2 (1.8.3 deployed) (`nix eval` of each package's `version`, 2026-12-22). Caddy is nixpkgs' 2.11.9 with
`caddy-dns/cloudflare` 0.2.4 (`caddy list-modules --skip-standard --versions` printed `dns.providers.cloudflare v0.2.4`).

What the install needs (the runbook, [Install (step 13)](#install-step-13), does each):

- State to carry over, from the Docker volumes in `/var/lib/docker/volumes/`, with the containers stopped:
  `02-technitium_config` (23 MB; settings, the admin login, zones and the cache) to
  `/var/lib/private/technitium-dns-server/`; `04-gatus_gatus-config` (`gatus.db` with its `-wal` and `-shm`, 4.4 MB) to
  `/var/lib/private/gatus/`. Traefik's `acme.json` is not carried over: Caddy registers its own ACME account and gets
  its certificate at first start. `/var/lib/private` must be mode 0700;
  systemd gives a DynamicUser's state directory to the service user at start. CrowdSec's volumes are not needed (its
  credentials come from OpenBao; the hub and GeoIP data download again).
- Caddy's two secrets, minted by the owner and stored before the install: a Cloudflare API token with Zone DNS edit on
  `greyrock.io` in `kv/hosts/resolver-02/cloudflare-caddy` (`password`), and a new Google Trust Services EAB key in
  `kv/hosts/resolver-02/google-trust-services-eab-caddy` (`kid`, `hmac`). The policy `host-resolver-02` already allows
  `kv/data/hosts/resolver-02/*`.
- Files placed with `--extra-files`: the tunnel's private key at `/var/lib/wireguard/wg-home.key` (root, 0400, from
  `kv/ansible/resolver-02/wireguard-mikrotik` `private_key`; OpenBao is reached only through the tunnel), and the
  AppRole `role_id` and a new `secret_id` in `/var/lib/openbao-agent/approle/` (Secrets, above).
- The static network: the kexec installer writes back the static address and routes (Installing, above), and the
  system's own is in the host file, so the host answers on `64.188.8.13` throughout.
- Memory: comin evaluates the flake on the host's 2 GiB. Measured at the first evaluation (2026-12-22, step 13):
  `systemctl show comin -p MemoryPeak` 943718400 (900 MiB) and 5 MiB of swap in use afterwards (`free -m`), so the
  evaluation fits in memory and the 4 GiB swap partition stays as it is.
- home-ops: the `comin` scrape target `resolver-02.internal.greyrock.io:4243` (home-ops #1865, merged once the host
  was up), and `scripts/openbao/host_policies.py`'s source for `host-resolver-02` moved off
  `docker/resolver-02/.doco-cd.yaml` to `scripts/openbao/nixos_hosts.yaml` in the PR that removed that directory
  (home-ops #1867).
- Cleanup after the host serves traffic (home-ops side, below): revoke the Fedora Traefik's Cloudflare token in the
  Cloudflare dashboard (owner), then soft-delete `kv/hosts/resolver-02/cloudflare-traefik` and
  `kv/hosts/resolver-02/google-trust-services-eab`. resolver-01's same two paths follow at its conversion. Only the
  Fedora host also used: doco-cd's secret `kv/ansible/resolver-02/doco-cd` (soft-deleted the same way), the Fedora
  host's AppRole `secret_id` (destroyed by the owner, step 6 below) and the office-gw rule `upstream dns: resolver-02
  dexd to dns-01 Technitium API` (removed; dexd left the resolvers with home-ops #1862). The office-gw rule `upstream
  dns: resolver-02 doco-cd to NAS OpenBao` stays: the NixOS host's OpenBao agent logs in through it.
- The other resolver serves home while resolver-02 is down; nothing answers on `10.254.53.6` from the first
  `docker stop` until the first boot.

#### Install (step 13)

Every block runs from a desktop, in fish, where `nix` is installed. As in [step 10](#install-step-10) the agent may run
them at the owner's request with tank's key (the `ssh` options from `AGENTS.md`, and `-i <tank's key>` plus the same
options as `--ssh-option` for nixos-anywhere). The outage lasts from the `systemctl stop` in step 2 until Technitium
answers after the first boot; resolver-01 serves home meanwhile (step 1 checks it does). Read 2026-12-22, before the
install: the tunnel key in OpenBao gives the public key the Fedora host's `wg show wg-home public-key` prints
(`ow74GK4j…`); Caddy's two paths exist and differ from the Traefik ones (sha256 of `password`, `kid` and `hmac`); the
system on `main` is in niks3.

1. Owner: note the Fedora host's `secret_id` accessors (destroyed in step 6), mint a new `secret_id` for AppRole
   `resolver-02`, store both IDs in `kv/admin/approle/resolver-02` (a new version) and put them in the directory that
   nixos-anywhere copies with `--extra-files`. Then check that resolver-01 answers home:

   ```fish
   set -x BAO_ADDR https://bao.greyrock.io
   set D $XDG_RUNTIME_DIR/resolver-02-files
   set A $D/var/lib/openbao-agent/approle
   install -d -m 755 $D $D/var $D/var/lib; install -d -m 700 $D/var/lib/openbao-agent $A
   bao list -format=json auth/approle/role/resolver-02/secret-id > $XDG_RUNTIME_DIR/resolver-02-old-accessors.json
   bao read -field=role_id auth/approle/role/resolver-02/role-id > $A/role_id
   bao write -f -field=secret_id auth/approle/role/resolver-02/secret-id > $A/secret_id
   chmod 400 $A/role_id $A/secret_id
   jq -n --rawfile r $A/role_id --rawfile s $A/secret_id '{role_id: ($r | rtrimstr("\n")), secret_id: ($s | rtrimstr("\n"))}' | bao kv put -mount=kv admin/approle/resolver-02 - >/dev/null
   jq length $XDG_RUNTIME_DIR/resolver-02-old-accessors.json; wc -c $A/role_id $A/secret_id
   ```

   The accessor count is at least 1 and neither file is empty. resolver-01 must answer before resolver-02 stops: from
   dns-01 and dns-02, `scripts/dns-query.py` (below) asked of `10.254.53.2` gives `rcode 0` with answers.

2. Check the disk, stop Docker (this stops every container and doco-cd, so the state stays as copied), copy the
   Technitium and Gatus state into a tar on the desktop and to dns-02, and compare the checksums:

   ```fish
   command ssh resolver-02.vps.greyrock.io 'lsblk -o NAME,SIZE,TYPE,FSTYPE; sudo systemctl stop docker.socket docker.service; systemctl is-active docker'
   set T $XDG_RUNTIME_DIR/resolver-02-state.tar
   command ssh resolver-02.vps.greyrock.io 'sudo tar -C /var/lib/docker/volumes -cf - --exclude=04-gatus_gatus-config/_data/config.yaml 02-technitium_config/_data 04-gatus_gatus-config/_data' > $T
   command ssh resolver-02.vps.greyrock.io 'sudo sh -c "cd /var/lib/docker/volumes && find 02-technitium_config/_data 04-gatus_gatus-config/_data -name config.yaml -prune -o -type f -print | xargs sha256sum"' > $T.sums
   command ssh dns-02.internal.greyrock.io 'sudo install -m 0600 /dev/stdin /root/resolver-02-state.tar' < $T
   command ssh dns-02.internal.greyrock.io 'sudo sha256sum /root/resolver-02-state.tar'; sha256sum $T
   ```

   One disk, `vda`, 35G. `docker` is `inactive`. The two tar checksums must match. Gatus's own `config.yaml` stays
   behind (NixOS writes the configuration); its `-wal` and `-shm` files are copied when Gatus left them.

3. Unpack the state, place the tunnel key, and compare every file with the Fedora checksums:

   ```fish
   set P $D/var/lib/private
   install -d -m 700 $P $P/technitium-dns-server $P/gatus $D/var/lib/wireguard
   tar -C $P/technitium-dns-server --strip-components=2 -xf $T 02-technitium_config/_data
   tar -C $P/gatus --strip-components=2 -xf $T 04-gatus_gatus-config/_data
   op read op://Infrastructure/wireguard-resolver-02/private_key | install -m 400 /dev/stdin $D/var/lib/wireguard/wg-home.key
   nix shell nixpkgs#wireguard-tools -c wg pubkey < $D/var/lib/wireguard/wg-home.key
   function sums; env LC_ALL=C sort -k2; end
   function localsums; env -C $P sh -c 'find technitium-dns-server gatus -type f | xargs sha256sum' | sums; end
   diff (string replace 02-technitium_config/_data technitium-dns-server < $T.sums | string replace 04-gatus_gatus-config/_data gatus | sums | psub) (localsums | psub); and echo state matches
   ```

   The public key is `ow74GK4jnbsNzgpK0TC92bNtjmfMXw16SuUJ7QRTpVM=` and the last line prints `state matches`. The
   directories are 755 except `var/lib/private`, `var/lib/wireguard` and the AppRole ones (700): `--extra-files` copies
   their modes onto the new root. `sums` and `localsums` stay defined for step 5.

4. Install, without the reboot (this wipes the disk):

   ```fish
   nix run nixpkgs#nixos-anywhere -- --flake git+https://github.com/greyrock-labs/nix-config#resolver-02 --target-host todd@resolver-02.vps.greyrock.io --phases kexec,disko,install --extra-files $D --ssh-option ControlMaster=no --ssh-option ControlPath=none
   ```

   The kexec installer keeps `64.188.8.13` (static, written back). If it runs out of memory, run it again with
   `--no-disko-deps` (VPS readings, above). If the VPS does not answer after the kexec, RackNerd's VNC console shows
   the installer.

5. Check the placed files in the installer, then boot the system:

   ```fish
   function inst; command ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@resolver-02.vps.greyrock.io $argv; end
   inst 'ls -ld /mnt /mnt/var/lib/private /mnt/var/lib/wireguard /mnt/var/lib/openbao-agent/approle; ls -l /mnt/var/lib/wireguard /mnt/var/lib/openbao-agent/approle'
   inst 'cd /mnt/var/lib/private && find technitium-dns-server gatus -type f | xargs sha256sum' | sums | diff - (localsums | psub); and echo state matches
   inst 'umount -R /mnt; reboot'
   ```

   `/mnt` is `drwxr-xr-x`, the other three directories `drwx------ root root`, the key and both AppRole files
   `-r-------- root root`, and the last line prints `state matches`. A console password for `todd` is optional (SSH
   stays key-only): `command ssh -t resolver-02.vps.greyrock.io sudo passwd todd` after the first boot.

6. After the first boot (the host key is new), check every service, then clean up the copies:

   ```fish
   ssh-keygen -R resolver-02.vps.greyrock.io
   command ssh resolver-02.vps.greyrock.io 'systemctl --failed --no-legend; systemctl is-active systemd-networkd openbao-agent-host technitium-dns-server technitium-settings caddy gatus crowdsec crowdsec-firewall-bouncer prometheus-node-exporter comin; sudo wg show wg-home latest-handshakes; sudo ipset list countries-blocked | head -8; sudo cscli metrics show acquisition; sudo cscli scenarios list | grep gafam; free -m'
   for h in dns-01 dns-02; command ssh $h.internal.greyrock.io python3 - cloudflare.com 10.254.53.6 < scripts/dns-query.py; end
   curl -sS -o /dev/null -w '%{http_code}\n' https://resolver-02.greyrock.io/; curl -sS -o /dev/null -w '%{http_code}\n' https://status-resolver-02.greyrock.io/
   curl -sv -o /dev/null https://resolver-02.greyrock.io/ 2>&1 | grep -E 'SSL connection using|subject:|issuer:|expire date:'
   curl -s https://status-resolver-02.greyrock.io/api/v1/endpoints/statuses | jq -r '.[] | "\(.key) \(.results[-1].success)"'
   ```

   Expected: no failed units, every unit `active` (`technitium-settings` is a oneshot that stays `active`), a
   handshake within the last two minutes, networks in `countries-blocked` (filled 2 minutes after boot, `OnBootSec`), lines read for the sshd journal source, `custom/gafam-asn` listed, `rcode 0` with answers from
   both dns hosts, `200` for both names, TLS 1.3 with `X25519MLKEM768`, subject `CN=*.greyrock.io` and issuer
   `O=Google Trust Services`, and every Gatus endpoint `true` (the heartbeat within 5 minutes). NixOS's Caddy logs only
   errors, so a certificate obtained leaves no journal line; the certificate is under
   `/var/lib/caddy/.local/share/caddy/certificates/dv.acme-v02.api.pki.goog-directory/`. On the cluster's LAPI, machine `resolver-02` and bouncer `resolver_02` show a fresh heartbeat
   (`cscli machines list`, `cscli bouncers list`). Then the owner destroys the Fedora host's `secret_id`, and the copies
   go:

   ```fish
   for a in (jq -r '.[]' $XDG_RUNTIME_DIR/resolver-02-old-accessors.json); bao write auth/approle/role/resolver-02/secret-id-accessor/destroy secret_id_accessor=$a; end
   bao list auth/approle/role/resolver-02/secret-id
   command ssh dns-02.internal.greyrock.io 'sudo rm -v /root/resolver-02-state.tar'
   rm -r $D $T $T.sums $XDG_RUNTIME_DIR/resolver-02-old-accessors.json
   ```

   One accessor is left, the NixOS host's; `journalctl -u openbao-agent-host` on the host keeps logging renewals.

7. comin and memory: `comin status` shows `main` deployed; `systemctl show comin -p MemoryPeak` and `free -m` after
   comin's first evaluation give the memory the evaluation needs (Memory, above). The agent merges the home-ops
   pull request that adds `resolver-02.internal.greyrock.io:4243` to the `comin` scrape config, then checks
   Prometheus: `up` is 1 for `resolver-02.internal.greyrock.io:9100` and `:4243`, `comin_deployment_info` shows `main`,
   and blackbox's `dns_upstream` probe for the host succeeds. public-edge's Gatus checks `resolver-02 not an open
   resolver` and `no public dns` stay green.

#### resolver-01

Since [2026-12-31](dns-redesign-plan/built.md#the-vpss-run-knot) this host runs Knot Resolver (`nixos/modules/resolver.nix`), and of the two HTTPS names only
`status-resolver-01.greyrock.io` is left. What follows about Technitium, its console and `resolver-01.greyrock.io`, runbook included, is the install of 2026-12-22.

`nixos/hosts/resolver-01/` (step 15, 2026-12-22): the role of [resolver-02](#resolver-02), every part in its table the
same, with this host's values. Written from home-ops `ansible/dns-upstream/` (inventory host `resolver-01`,
`templates/resolver-01.nmconnection`) and `docker/resolver-01/` (`git diff` against `docker/resolver-02/` as it was before
home-ops #1867 changes only the host's name and tunnel address), with facts read on the Fedora host over SSH as tank
(`hostnamectl`, `ip -br link`, `ip -br a`, `ip route`, `lsblk`, `lsmod`, `resolvectl dns`, `wg show wg-home`,
`docker volume ls` and `du`, `free`, `/etc/wireguard/wg-home.conf` without its key). Modules derive the rest from the
hostname: Technitium's `dnsServerDomain` `resolver-01.vps.greyrock.io`, Caddy's names `resolver-01.greyrock.io` and
`status-resolver-01.greyrock.io` on `10.254.53.2:443`, Gatus's title, the heartbeat key
`resolver_01_home_heartbeat_token`, CrowdSec's machine `resolver-01` and bouncer `resolver_01`, and every
`kv/hosts/resolver-01/` path.

| Value | resolver-01 |
|---|---|
| Hardware | KVM guest (i440FX + PIIX, SeaBIOS, no `/sys/firmware/efi`), 2 vCPUs, 1953 MiB, `/dev/vda` 35 GiB (GPT: 1 MiB BIOS boot, 1 GiB swap, 34 GiB ext4), interface `ens3` |
| Network | static `192.210.150.84/25` via `192.210.150.1` on `ens3` (MAC `00:16:3c:d7:2b:b4`), DNS Quad9; IPv6 auto (link-local only) |
| Tunnel | `10.254.53.2/32`, office-gw `10.254.53.1`, endpoint `home-wan.greyrock.io:51831`, MTU 1420, keepalive 25, office-gw's public key `gD4kVXvy…`; the Fedora host's allowed IPs are the same six as resolver-02's (plus niks3 `10.1.25.42/32` on NixOS) |
| OpenBao | AppRole `resolver-01`, policy `host-resolver-01`, bound to `10.254.53.2/32` |

What the install needs (the runbook, [Install (step 16)](#install-step-16), does each):

- State to carry over, from `/var/lib/docker/volumes/` with Docker stopped: `02-technitium_config` (23 MB) to
  `/var/lib/private/technitium-dns-server/`, and `04-gatus_gatus-config` (4.4 MB: `gatus.db`, `-wal`, `-shm`; not its
  `config.yaml`) to `/var/lib/private/gatus/` (`/var/lib/private` mode 0700). Not carried over: `03-traefik_acme`
  (24 KB; Caddy registers its own account), `01-crowdsec_crowdsec-config` (3 MB) and `01-crowdsec_crowdsec-db` (57 MB;
  credentials from OpenBao, hub and GeoIP data download again), `doco-cd_data` (118 MB).
- Caddy's two secrets, which the owner mints and stores before the install (read 2026-12-22: `bao kv list
  kv/hosts/resolver-01` lists only `cloudflare-traefik`, `google-trust-services-eab` and `technitium`): a Cloudflare
  API token with Zone DNS edit on `greyrock.io` in `kv/hosts/resolver-01/cloudflare-caddy` (`password`), and a new
  Google Trust Services EAB key in `kv/hosts/resolver-01/google-trust-services-eab-caddy` (`kid`, `hmac`). Both must
  differ from the Traefik ones (by hash) and from resolver-02's. The policy `host-resolver-01` already allows
  `kv/data/hosts/resolver-01/*`.
- Files placed with `--extra-files`: the tunnel's private key at `/var/lib/wireguard/wg-home.key` (root, 0400, from
  `kv/ansible/resolver-01/wireguard-mikrotik` `private_key`; its public key must be `6bPbx796qoyolRMPi6WedsNoXmXZt6Ufat1BCYAteFY=`,
  what `wg show wg-home` prints on the Fedora host), and the AppRole `role_id` and a new `secret_id` in
  `/var/lib/openbao-agent/approle/` (Secrets, above; the Fedora `secret_id` accessors saved first).
- The static network: the kexec installer writes back `192.210.150.84/25` and the default route as they are, and the
  system's own network is in the host file, so the host answers on `192.210.150.84` throughout.
- home-ops: resolver-01's entry in `scripts/openbao/nixos_hosts.yaml`, added in the PR that removed `docker/resolver-01`
  and `ansible/dns-upstream` (home-ops #1870, no resolver being left on Fedora), so `host_policies.py` keeps
  `host-resolver-01` with the same grants. The shared paths, from `grep -rhoE 'secret
  "kv/data/[^"]+"' nixos/modules/ nixos/hosts/resolver-01/` (here read from the evaluated templates) besides
  `kv/hosts/resolver-01/*`, are resolver-02's four:

  ```yaml
  resolver-01:
    - cluster/crowdsec
    - cluster/gatus
    - cluster/pushover
    - cluster/pushover-gatus
  ```

  The `comin` scrape target `resolver-01.internal.greyrock.io:4243` was added once the host was up (home-ops #1868).
- resolver-02 (NixOS since step 13) serves home while resolver-01 is down; check it answers from dns-01 and dns-02
  before stopping Docker.

#### Install (step 16)

[Install (step 13)](#install-step-13) with this host's values. Every block runs from a desktop, in fish, where `nix` is
installed; the agent may run them at the owner's request with tank's key (the `ssh` options from `AGENTS.md`, and
`-i <tank's key>` plus the same options as `--ssh-option` for nixos-anywhere). The outage lasts from the `systemctl
stop` in step 2 until Technitium answers after the first boot; resolver-02 serves home meanwhile (step 1 checks it
does). Read 2026-12-22, before the install: the tunnel key in OpenBao gives `6bPbx796…`, the public key the Fedora
host's `wg show wg-home public-key` prints; the system on `main` (`k907bccm…-nixos-system-resolver-01`, `nix eval` of
`toplevel.outPath`) is in niks3 (narinfo 200); from dns-01 and dns-02, `scripts/dns-query.py cloudflare.com
10.254.53.6` gives `rcode 0 answers 2`; the Fedora host has one disk, `vda` 35G, and the volumes `02-technitium_config`
and `04-gatus_gatus-config` (`gatus.db` with `-wal` and `-shm`). Caddy's two paths must exist and differ by sha256 of
`password`, `kid` and `hmac` from the Traefik ones and from resolver-02's before step 2.

1. Owner: note the Fedora host's `secret_id` accessors (destroyed in step 6), mint a new `secret_id` for AppRole
   `resolver-01`, store both IDs in `kv/admin/approle/resolver-01` (a new version) and put them in the directory that
   nixos-anywhere copies with `--extra-files`. Then check that resolver-02 answers home:

   ```fish
   set -x BAO_ADDR https://bao.greyrock.io
   set D $XDG_RUNTIME_DIR/resolver-01-files
   set A $D/var/lib/openbao-agent/approle
   install -d -m 755 $D $D/var $D/var/lib; install -d -m 700 $D/var/lib/openbao-agent $A
   bao list -format=json auth/approle/role/resolver-01/secret-id > $XDG_RUNTIME_DIR/resolver-01-old-accessors.json
   bao read -field=role_id auth/approle/role/resolver-01/role-id > $A/role_id
   bao write -f -field=secret_id auth/approle/role/resolver-01/secret-id > $A/secret_id
   chmod 400 $A/role_id $A/secret_id
   jq -n --rawfile r $A/role_id --rawfile s $A/secret_id '{role_id: ($r | rtrimstr("\n")), secret_id: ($s | rtrimstr("\n"))}' | bao kv put -mount=kv admin/approle/resolver-01 - >/dev/null
   jq length $XDG_RUNTIME_DIR/resolver-01-old-accessors.json; wc -c $A/role_id $A/secret_id
   ```

   The accessor count is at least 1 and neither file is empty. resolver-02 must answer before resolver-01 stops: from
   dns-01 and dns-02, `scripts/dns-query.py` (below) asked of `10.254.53.6` gives `rcode 0` with answers.

2. Check the disk, stop Docker (this stops every container and doco-cd, so the state stays as copied), copy the
   Technitium and Gatus state into a tar on the desktop and to dns-02, and compare the checksums:

   ```fish
   command ssh resolver-01.vps.greyrock.io 'lsblk -o NAME,SIZE,TYPE,FSTYPE; sudo systemctl stop docker.socket docker.service; systemctl is-active docker'
   set T $XDG_RUNTIME_DIR/resolver-01-state.tar
   command ssh resolver-01.vps.greyrock.io 'sudo tar -C /var/lib/docker/volumes -cf - --exclude=04-gatus_gatus-config/_data/config.yaml 02-technitium_config/_data 04-gatus_gatus-config/_data' > $T
   command ssh resolver-01.vps.greyrock.io 'sudo sh -c "cd /var/lib/docker/volumes && find 02-technitium_config/_data 04-gatus_gatus-config/_data -name config.yaml -prune -o -type f -print | xargs sha256sum"' > $T.sums
   command ssh dns-02.internal.greyrock.io 'sudo install -m 0600 /dev/stdin /root/resolver-01-state.tar' < $T
   command ssh dns-02.internal.greyrock.io 'sudo sha256sum /root/resolver-01-state.tar'; sha256sum $T
   ```

   One disk, `vda`, 35G. `docker` is `inactive`. The two tar checksums must match.

3. Unpack the state, place the tunnel key, and compare every file with the Fedora checksums:

   ```fish
   set P $D/var/lib/private
   install -d -m 700 $P $P/technitium-dns-server $P/gatus $D/var/lib/wireguard
   tar -C $P/technitium-dns-server --strip-components=2 -xf $T 02-technitium_config/_data
   tar -C $P/gatus --strip-components=2 -xf $T 04-gatus_gatus-config/_data
   op read op://Infrastructure/wireguard-resolver-01/private_key | install -m 400 /dev/stdin $D/var/lib/wireguard/wg-home.key
   nix shell nixpkgs#wireguard-tools -c wg pubkey < $D/var/lib/wireguard/wg-home.key
   function sums; env LC_ALL=C sort -k2; end
   function localsums; env -C $P sh -c 'find technitium-dns-server gatus -type f | xargs sha256sum' | sums; end
   diff (string replace 02-technitium_config/_data technitium-dns-server < $T.sums | string replace 04-gatus_gatus-config/_data gatus | sums | psub) (localsums | psub); and echo state matches
   ```

   The public key is `6bPbx796qoyolRMPi6WedsNoXmXZt6Ufat1BCYAteFY=` and the last line prints `state matches`.

4. Install, without the reboot (this wipes the disk):

   ```fish
   nix run nixpkgs#nixos-anywhere -- --flake git+https://github.com/greyrock-labs/nix-config#resolver-01 --target-host todd@resolver-01.vps.greyrock.io --phases kexec,disko,install --extra-files $D --ssh-option ControlMaster=no --ssh-option ControlPath=none
   ```

   The kexec installer keeps `192.210.150.84` (static, written back). If it runs out of memory, run it again with
   `--no-disko-deps`; if the VPS does not answer after the kexec, RackNerd's VNC console shows the installer.

5. Check the placed files in the installer, then boot the system:

   ```fish
   function inst; command ssh root@resolver-01.vps.greyrock.io $argv; end
   inst 'ls -ld /mnt /mnt/var/lib/private /mnt/var/lib/wireguard /mnt/var/lib/openbao-agent/approle; ls -l /mnt/var/lib/wireguard /mnt/var/lib/openbao-agent/approle'
   inst 'cd /mnt/var/lib/private && find technitium-dns-server gatus -type f | xargs sha256sum' | sums | diff - (localsums | psub); and echo state matches
   inst 'umount -R /mnt; reboot'
   ```

   `/mnt` is `drwxr-xr-x`, the other three directories `drwx------ root root`, the key and both AppRole files
   `-r-------- root root`, and the last line prints `state matches`. The kexec installer answers with the Fedora host's
   key (Installing, above), so `inst` checks it against `known_hosts` instead of accepting any key.

6. After the first boot (the host key is new), check every service, then clean up the copies:

   ```fish
   ssh-keygen -R resolver-01.vps.greyrock.io
   command ssh resolver-01.vps.greyrock.io 'systemctl --failed --no-legend; systemctl is-active systemd-networkd openbao-agent-host technitium-dns-server technitium-settings caddy gatus crowdsec crowdsec-firewall-bouncer prometheus-node-exporter comin; sudo wg show wg-home latest-handshakes; sudo ipset list countries-blocked | head -8; sudo cscli metrics show acquisition; sudo cscli scenarios list | grep gafam; free -m'
   for h in dns-01 dns-02; command ssh $h.internal.greyrock.io python3 - cloudflare.com 10.254.53.2 < scripts/dns-query.py; end
   curl -sS -o /dev/null -w '%{http_code}\n' https://resolver-01.greyrock.io/; curl -sS -o /dev/null -w '%{http_code}\n' https://status-resolver-01.greyrock.io/
   curl -sv -o /dev/null https://resolver-01.greyrock.io/ 2>&1 | grep -E 'SSL connection using|subject:|issuer:|expire date:'
   curl -s https://status-resolver-01.greyrock.io/api/v1/endpoints/statuses | jq -r '.[] | "\(.key) \(.results[-1].success)"'
   ```

   Expected as in step 13: no failed units, every unit `active`, a handshake within two minutes (`systemctl show
   wg-home-endpoint -p Result` is `success`; on the first boot networkd had set the IPv6 endpoint, Status), networks in
   `countries-blocked` (2 minutes after boot), lines read for the sshd journal source, `custom/gafam-asn` listed,
   `rcode 0` with answers from both dns hosts, `200` for both names, TLS 1.3 with `X25519MLKEM768`, subject
   `CN=*.greyrock.io` and issuer `O=Google Trust Services`, and every Gatus endpoint `true`. On the cluster's LAPI,
   machine `resolver-01` and bouncer `resolver_01` show a fresh heartbeat. Then the owner destroys the Fedora host's
   `secret_id`, and the copies go:

   ```fish
   for a in (jq -r '.[]' $XDG_RUNTIME_DIR/resolver-01-old-accessors.json); bao write auth/approle/role/resolver-01/secret-id-accessor/destroy secret_id_accessor=$a; end
   bao list auth/approle/role/resolver-01/secret-id
   command ssh dns-02.internal.greyrock.io 'sudo rm -v /root/resolver-01-state.tar'
   rm -r $D $T $T.sums $XDG_RUNTIME_DIR/resolver-01-old-accessors.json
   ```

   One accessor is left, the NixOS host's; `systemctl restart openbao-agent-host` logs `authentication successful`.

7. comin: `comin status` shows `main` deployed. The agent merges the home-ops pull request that adds
   `resolver-01.internal.greyrock.io:4243` to the `comin` scrape config, then checks Prometheus: `up` is 1 for
   `resolver-01.internal.greyrock.io:9100` and `:4243`, `comin_deployment_info` shows `main`, and blackbox's
   `dns_upstream` and `wg_upstream` probes for the host succeed. public-edge's Gatus checks for resolver-01 (`no public
   dns`, `no public dns-over-tls`, `not an open resolver`) stay green.

8. Cleanup the running host allows ([Cleanup checklist](#cleanup-checklist-every-host)): the owner revokes the Fedora
   Traefik's Cloudflare token in the Cloudflare dashboard (the old value then answers `Invalid access token`, Caddy's
   still lists the zone); the agent soft-deletes `kv/hosts/resolver-01/cloudflare-traefik`,
   `kv/hosts/resolver-01/google-trust-services-eab` and `kv/ansible/resolver-01/doco-cd`, proves it safe (no failed
   units, the agent without errors, home resolving, the console and Gatus answering) and gives the owner the
   `bao kv metadata delete` commands; the agent removes office-gw's `upstream dns: resolver-01 dexd to dns-01
   Technitium API` if its counter is flat (`/ip firewall filter print stats`, id read just before `remove`) and brings
   home-ops `docs/network/router-baseline.md`, `docs/network/upstream-dns.md` and `docs/network/tools/gen_office_gw.py`
   in line. home-ops `docker/resolver-01` and `ansible/dns-upstream` were removed afterwards, with resolver-01's
   `nixos_hosts.yaml` entry (home-ops #1870, step 17).

#### dns-02

`nixos/hosts/dns-02/` (step 18, 2026-12-22), written from home-ops `ansible/dns/` (inventory host `dns-02`),
`docker/dns-02/` and `docker/dns-01/README.md`, with facts read on the Fedora host over SSH as tank (`hostnamectl`,
`lsblk`, `ls -l /dev/disk/by-id/`, `/sys/firmware/efi`, `/sys/bus/pci/devices`, `ip -br link`, `ip -br a`, `ip route`,
`resolvectl dns`, `chronyc sources`, `firewall-cmd --list-all`, `ss -tulnp`, `docker ps`, `docker volume ls` with `du`,
`free`). The role is `nixos/modules/dns/` (trait `dns`: Technitium and Caddy) and `nixos/modules/kea/` (trait `kea`: Kea and
kea-sync), shared with dns-01, which differs in the host file's values and adds traits: dns-sync (`nixos/modules/dns/dns-sync.nix`, trait `dnsSync`, written now: dns-02 never ran it), and netboot,
the Technitium backup and the OpenBao unseal (written in step 22, [dns-01](#dns-01)). Caddy's names (`<host>.greyrock.io`,
`<host>-kea-sync.greyrock.io`) and every `kv/hosts/<host>/` path come from the hostname; Kea's HA name is `mySystem.kea.serverName`. dns-02 was installed with
Traefik (step 19); Caddy replaced it in step 20.

| Part | Fedora today | NixOS |
|---|---|---|
| Hardware, disk | NUC13ANHi5 (i5-1340P, 64 GB), one SATA SSD `sda` (INTEL SSDSC2BB800G4, 745.2G, serial `PHWL52240391800RGN`; GPT with BIOS boot, 512M ESP and xfs), UEFI, Secure Boot off; a JetKVM on USB (`kvm-dns-02`) | `disko.nix`: `/dev/disk/by-id/ata-INTEL_SSDSC2BB800G4_PHWL52240391800RGN`, 1 GB ESP at `/boot` (systemd-boot, 10 entries), ext4 `/`; zram, no swap partition |
| Network | NetworkManager, static `10.1.20.25/24` and `10.1.20.30/24` on `enp85s0` (igc, I226-V, MAC `48:21:0b:5a:4a:ef`) via `10.1.20.1`, DNS `10.1.20.23` and `10.1.20.25`, IPv6 auto (a global and a ULA address from router advertisements); chrony with Fedora's public pool | systemd-networkd (`mySystem.network.static` in `server.nix`, matched by MAC): the same addresses, gateway and DNS, router advertisements accepted. The second address has no prefix route and the default route prefers `10.1.20.25`, so the host's own connections (OpenBao logins, Kea's HA connections, zone transfers) leave from the address the AppRole and the peer's firewall expect. NTP from `10.1.20.16` to `.19`, the servers Kea gives every VLAN 20 client, through timesyncd |
| Technitium | container, host network, cluster secondary; DNS, console (5380) and cluster API (53443) on `10.1.20.25` | `services.technitium-dns-server` (`nixos/modules/dns`), started after the network is online; its settings, users, tokens, cluster membership and zones come with the carried-over state, so nothing applies settings (the cluster copies dns-01's) |
| Kea | container from ISC's development series, hot-standby standby on `10.1.20.30` (`enp85s0/10.1.20.30`), configuration written by kea-sync into a shared volume | `services.kea.dhcp4` from nixpkgs (ISC's stable series, the decision above), `configFile` `/var/lib/kea/kea-dhcp4.conf`, which kea-sync writes; leases in `/var/lib/kea/kea-leases4.csv` (both releases' memfile schema is 3.0, `kea-dhcp4 -V`); control socket `/run/kea/kea4-ctrl-socket`. The base filled in with dns-02's values passes `kea-dhcp4 -t` on nixpkgs' Kea with both hooks loaded (in a container, interface `*`) |
| kea-sync | Python container, `10.1.20.30:8090` | `kea-sync.service`: the same script and `kea-base.json` (`nixos/modules/kea/`, copied from home-ops), `python3` from nixpkgs, as Kea's user (DynamicUser `kea`, sharing `/var/lib/kea` and `/run/kea`), on `127.0.0.1:8090`. Kea does not wait for it: it starts from the configuration on its disk, once its address is on the interface, and is not restarted with kea-sync |
| Reverse proxy | Traefik container, `10.1.20.25:80` and `:443` published, `*.greyrock.io` from Google Trust Services (Cloudflare DNS challenge, EC384), `pq-tls13` options, routers in labels | Caddy (`services.caddy` with `pkgs/caddy-cloudflare`, step 20; the first install ran `services.traefik` with the carried-over `acme.json`): `10.1.20.25:443` and `:80` (redirect to HTTPS) only, `*.greyrock.io` from Google Trust Services (Cloudflare DNS challenge, P-384), TLS 1.3 with `x25519mlkem768` first, HTTP/1.1 and HTTP/2; `dns-02.greyrock.io` to the console (`10.1.20.25:5380`), `dns-02-kea-sync.greyrock.io` `/hook` only to kea-sync (`127.0.0.1:8090`), anything else aborted; its own ACME account in `/var/lib/caddy`, its own Cloudflare token and EAB key from OpenBao (`caddy-env`) |
| Names at home | dexd container writing `dns-02.greyrock.io` and `dns-02-kea-sync.greyrock.io` (and TXT `a-` records) to dns-01's Technitium | none on the host: a DNSEndpoint in home-ops (Decisions), at the install |
| Exporters | node-exporter (host network, 9100, open to all) and smartctl-exporter (9633 published) | `monitoring.nix` (traits `nodeExporter`, `smartctlExporter`): same ports, cluster nodes only; the scrape targets (`dns-02.internal.greyrock.io:9100`, `:9633`) do not change |
| Firewall | firewalld public: ssh, dns, dhcp, dhcpv6-client, mdns, 9100/tcp; 53443 from `10.1.20.23`, 8005 from `10.1.20.23` and `10.1.20.29`; 80, 443 and 9633 through Docker | NixOS firewall: 22, 53 (TCP and UDP), 67/udp, 80, 443; 53443 from `10.1.20.23`; 8005 from every server that can be in the Kea pair (`mySystem.kea.haSources`); the exporters and comin (4243) from the cluster nodes. mDNS is not opened: nothing on the host answers it |
| sshd | `todd` with `todd.pub` and `tank.pub`, no root or password login, hybrid post-quantum key exchange only, 3 tries, 20 s grace | the same (`ssh.nix`, `server.nix`) |
| Secrets | doco-cd's OpenBao agent, AppRole `dns-02` | `openbao-agent.nix`, the same AppRole (below) |
| Updates | rpm-ostree, Thursday 04:00 reboot, doco-cd | comin; no reboot |

Technitium, node-exporter and smartctl-exporter are the releases deployed; nixpkgs' Traefik is three patch releases
behind the container's (`nix eval` of each `version`, 2026-12-22).

What the install needs (the runbook, [Install (step 19)](#install-step-19), does each):

- State to carry over, from `/var/lib/docker/volumes/` with Docker stopped (read 2026-12-22):

  | Volume | Size | To |
  |---|---|---|
  | `02-technitium_config` | 245 MB, 373 MB at the install's reading (`apps` 235 MB with the query logs, `stats` 7.7 MB, `cache.bin`, `zones` 72 KB, the `*.config` files and `self-signed-cert.pfx`) | `/var/lib/private/technitium-dns-server/` |
  | `05-kea_leases` | 16 KB (`kea-leases4.csv`, `kea-leases4.csv.2`) | `/var/lib/private/kea/` |
  | `05-kea_config` | 36 KB (`kea-dhcp4.conf`) | `/var/lib/private/kea/kea-dhcp4.conf`, so Kea starts even if NetBox does not answer; kea-sync rewrites it |
  | `01-traefik_acme` | 16 KB (`acme.json`) | `/var/lib/traefik/acme.json` (directory 0700; a tmpfiles rule gives the file to `traefik`, 0600) |

  `/var/lib/private` must be mode 0700; systemd gives each DynamicUser state directory to its service user at start.
  Not carried over: `05-kea_control` (the socket), `doco-cd_data` (115 MB) and the anonymous volume `9230fa96…` (20 KB,
  the Kea image's sample `/etc/kea`). Kea's leases could also resync from dns-01 (hot-standby), but the copy keeps the
  standby's own.
- Files placed with `--extra-files`: the AppRole `role_id` and a new `secret_id` in `/var/lib/openbao-agent/approle/`
  (Secrets, above; the Fedora `secret_id` accessors saved first).
- The secrets each service reads, all under `kv/hosts/dns-02/`, which `host-dns-02` already allows:

  | File (`/run/secrets/`) | Read by | From |
  |---|---|---|
  | `caddy-env` | `caddy.service` | `kv/hosts/dns-02/cloudflare-caddy` `password` (`CF_DNS_API_TOKEN`), `kv/hosts/dns-02/google-trust-services-eab-caddy` `kid` and `hmac` (step 20; the install's Traefik read `traefik-env` from `kv/hosts/dns-02/cloudflare-traefik` and `google-trust-services-eab`) |
  | `kea-sync-env` | `kea-sync.service` | `kv/hosts/dns-02/kea-sync` `netbox_token` and `webhook_secret` |

  At the install the NixOS Traefik was the host's Traefik with the carried-over ACME account, so it kept the Fedora
  Traefik's token and EAB key. Caddy cannot read `acme.json`, so it has its own two (step 20):

  | Credential | Name at the issuer | Issuer (where it is revoked) | Stored at | Used by |
  |---|---|---|---|---|
  | Cloudflare API token, Zone DNS edit on `greyrock.io` | `caddy - dns-02` | Cloudflare dashboard, My Profile > API Tokens (owner) | `kv/hosts/dns-02/cloudflare-caddy#password` | dns-02's Caddy, the ACME DNS challenge (`caddy-env`) |
  | Google Trust Services EAB key | none: Public CA keys have no label (`gcloud publicca external-account-keys create`, project `grey-rock-labs`) | Google Cloud Public CA, project `grey-rock-labs`; nothing to revoke: a key binds to the first ACME account registered with it and cannot register another | `kv/hosts/dns-02/google-trust-services-eab-caddy#kid`, `#hmac` | dns-02's Caddy, its ACME account (`caddy-env`) |

  The same issuer, name and user are each path's custom metadata (`issuer`, `name`, `used_by`). Nothing reads
  `kv/shared/technitium` any more (Technitium took the admin password only at its first start; the login is in the
  state; the path stays for dns-01 and the cluster), `kv/hosts/dns-02/technitium-dexd` (dexd goes: delete Technitium
  session `dexd-dns-02`, then the path) or `kv/ansible/dns-02/doco-cd` (goes).
- The static network: the kexec installer writes back both static addresses and the default route (Installing, above),
  and the system's own network is in the host file, so the host keeps `10.1.20.25` and `10.1.20.30` throughout; no
  Kea lease is involved.
- Technitium trusts `X-Forwarded-For` only from `172.16.0.0/12` (the container's `DNS_SERVER_WEB_SERVICE_REVERSE_PROXY_ADDRESSES`);
  the NixOS reverse proxy (Traefik, then Caddy) connects from `10.1.20.25`, so the console sees that as the client until
  the setting includes it.
- home-ops, at the install: a DNSEndpoint for `dns-02.greyrock.io` and `dns-02-kea-sync.greyrock.io` (A `10.1.20.25`,
  label `dns-scope: internal`). As for the resolvers (home-ops #1860, #1862), dexd deletes its own records first (drop
  `dexd.enabled` from dns-02's Traefik), then the DNSEndpoint adds them, since external-dns does not take over records
  another owner made. NetBox's `kea-sync dns-02` webhook keeps its URL. The `comin` scrape target
  `dns-02.internal.greyrock.io:4243` once the host is up. When `docker/dns-02` is removed, dns-02's entry in
  `scripts/openbao/nixos_hosts.yaml` has no shared path (the host reads only `kv/hosts/dns-02/`), and
  `host_policies.py` refuses an empty list today, so that PR has to allow it; `ansible/dns` stays until dns-01 is done.
- dns-01 serves DNS and DHCP alone during the outage, from the first `docker stop` until dns-02's services answer after
  the first boot:
  - DNS: every Kea scope but `192.168.24.0/24` (public resolvers) lists `10.1.20.23` before `10.1.20.25`, so clients
    go to dns-01. dns-01's Technitium is the
    cluster primary with every zone and shows dns-02 as Unreachable meanwhile. dns-02 comes back with its cluster
    configuration and self-signed certificate in the state, as the same secondary without a new join; if dns-01 then
    reports a DANE validation error for it, run Administration > Cluster > Update IP Address on dns-02
    (`docker/dns-01/README.md`, "Technitium cluster").
  - DHCP: dns-01's Kea is the hot-standby primary and already answers every client; it keeps serving while its partner
    is gone (`ha-heartbeat` on its control socket shows the state). dns-02's Kea starts with its carried-over leases,
    then syncs with dns-01 and returns to `hot-standby` (`ha-heartbeat` on both). The relays also send to
    `10.1.20.30`; nothing answers there during the outage.
  - kea-sync's webhook for dns-02 fails until the host is up; kea-sync syncs at its start anyway.

#### Install (step 19)

[Install (step 16)](#install-step-16) with this host's role, as it ran with Traefik; Caddy replaced Traefik afterwards
(step 20), so `traefik`, `/var/lib/traefik` and `traefik-env` below are gone. Every block runs from a desktop, in fish, where `nix` is
installed; the agent runs them at the owner's go with tank's key. `on` (step 1) runs a command on a dns host as `todd`,
whose login shell is fish, so POSIX scripts are piped to `bash -s`; nixos-anywhere gets the same key and options. dns-01
serves DNS and DHCP alone from the `systemctl stop` in step 4 until dns-02's services answer after the first boot
(What the install needs, above). Make no IP address change in NetBox meanwhile: kea-sync reloads Kea only when the
configuration it builds changes, and a reload puts HA back to `waiting`. Read 2026-12-22, before the install, as tank:
the system on `main` (`cs5833my…-nixos-system-dns-02`, step 18) is in niks3 (narinfo 200); the Fedora host has one
disk, `sda` 745.2G (INTEL SSDSC2BB800G4, serial `PHWL52240391800RGN`), and the four volumes (`02-technitium_config`
373 MB, `05-kea_leases` with `kea-leases4.csv` and `kea-leases4.csv.2`, `05-kea_config` with `kea-dhcp4.conf`,
`01-traefik_acme` with `acme.json`); `scripts/kea-command.py ha-heartbeat` gives `hot-standby` on both hosts (dns-01
with scope `dns-01`, dns-02 with none); dns-01's `/api/admin/cluster/state` shows dns-02 `Secondary Connected`, and
`https://dns-02.greyrock.io/` answers 200 with `CN=*.greyrock.io` from Google Trust Services, expiring
`Mar 12 16:46:37 2027 GMT`.

1. Owner: note the Fedora host's `secret_id` accessors (destroyed in step 11), mint a new `secret_id` for AppRole
   `dns-02`, store both IDs in `kv/admin/approle/dns-02` (a new version) and put them in the directory that
   nixos-anywhere copies with `--extra-files`:

   ```fish
   set -x BAO_ADDR https://bao.greyrock.io
   set D $XDG_RUNTIME_DIR/dns-02-files
   set A $D/var/lib/openbao-agent/approle
   install -d -m 755 $D $D/var $D/var/lib; install -d -m 700 $D/var/lib/openbao-agent $A
   bao list -format=json auth/approle/role/dns-02/secret-id > $XDG_RUNTIME_DIR/dns-02-old-accessors.json
   bao read -field=role_id auth/approle/role/dns-02/role-id > $A/role_id
   bao write -f -field=secret_id auth/approle/role/dns-02/secret-id > $A/secret_id
   chmod 400 $A/role_id $A/secret_id
   jq -n --rawfile r $A/role_id --rawfile s $A/secret_id '{role_id: ($r | rtrimstr("\n")), secret_id: ($s | rtrimstr("\n"))}' | bao kv put -mount=kv admin/approle/dns-02 - >/dev/null
   jq length $XDG_RUNTIME_DIR/dns-02-old-accessors.json; wc -c $A/role_id $A/secret_id
   ```

   The accessor count is at least 1 and neither file is empty. The functions the next steps use:

   ```fish
   function on --argument-names h
       command ssh -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key -o StrictHostKeyChecking=accept-new todd@$h.internal.greyrock.io $argv[2..-1]
   end
   function tech --argument-names host path
       set -l tok (printf %s (bao kv get -field=password kv/shared/technitium) | curl -sS https://$host.greyrock.io/api/user/login --data-urlencode user=admin --data-urlencode pass@- | jq -r .token)
       curl -sS -H "Authorization: Bearer $tok" "https://$host.greyrock.io/api/$path"
       curl -sS -o /dev/null -H "Authorization: Bearer $tok" https://$host.greyrock.io/api/user/logout
   end
   ```

   `tech` logs in to a node's Technitium console as `admin` (`kv/shared/technitium`), calls one API path and logs out.

2. home-ops, agent: dexd's two names become a DNSEndpoint, in two pull requests as for the resolvers (home-ops #1860,
   #1862), since external-dns does not take over records dexd made:

   1. Drop `dexd.enabled: 'true'` from `docker/dns-02/01-traefik/docker-compose.yaml`, merge on green and run `on dns-02
      sudo docker restart doco-cd`. dexd deletes its records:

      ```fish
      on dns-02 sudo docker logs --since 10m dexd
      for n in dns-02.greyrock.io dns-02-kea-sync.greyrock.io; dig +short @10.1.20.23 $n A; dig +short @10.1.20.23 a-$n TXT; end
      ```

      dexd logs `deleted=2`; `dig` answers nothing for either name or TXT record.
   2. Add `kubernetes/apps/network/external-dns/technitium/dns-hosts-dnsendpoint.yaml` (DNSEndpoint `dns-hosts`, label
      `dns-scope: internal`, A `10.1.20.25` for `dns-02.greyrock.io` and `dns-02-kea-sync.greyrock.io`; dns-01's names
      join it at its install) to that directory's `kustomization.yaml`, merge on green and reconcile the Flux
      Kustomization that applies it. Then:

      ```fish
      for s in 10.1.20.23 10.1.20.25; for n in dns-02.greyrock.io dns-02-kea-sync.greyrock.io; dig +short @$s $n A; dig +short @$s a-$n TXT; end; end
      curl -sS -o /dev/null -w '%{http_code}\n' https://dns-02.greyrock.io/
      ```

      Both servers answer `10.1.20.25` for both names, with a TXT record naming `crd/network/dns-hosts`; the console
      answers 200 (the Fedora Traefik still serves). The dexd stack itself stays in `docker/dns-02` until step 20; it
      stops with Docker in step 4.

3. Before Docker stops, check that dns-01 carries DNS and DHCP:

   ```fish
   dig +short @10.1.20.23 cloudflare.com; dig +short @10.1.20.23 dns-02.internal.greyrock.io
   on dns-01 sudo docker exec -i kea-sync python3 - ha-heartbeat < scripts/kea-command.py
   ```

   `dig` answers both names (`10.1.20.25` for the second); dns-01's Kea `state` is `hot-standby` (or `partner-down`).
   Do not go on otherwise.

4. Check the disk, stop Docker (every container, doco-cd and dexd), copy the four volumes into a tar on the desktop and
   to dns-01 (the second copy), and compare the checksums:

   ```fish
   echo 'lsblk -o NAME,SIZE,TYPE,MODEL,SERIAL; sudo systemctl stop docker.socket docker.service; systemctl is-active docker' | on dns-02 bash -s
   set T $XDG_RUNTIME_DIR/dns-02-state.tar
   set V 02-technitium_config/_data 05-kea_leases/_data 05-kea_config/_data 01-traefik_acme/_data
   on dns-02 sudo tar -C /var/lib/docker/volumes -cf - $V > $T
   echo "cd /var/lib/docker/volumes && find $V -type f -print0 | xargs -0 sha256sum" | on dns-02 sudo bash -s > $T.sums
   on dns-01 sudo install -m 0600 /dev/stdin /root/dns-02-state.tar < $T
   on dns-01 sudo sha256sum /root/dns-02-state.tar; sha256sum $T; count < $T.sums
   ```

   One disk, `sda`, 745.2G, the INTEL SSD with serial `PHWL52240391800RGN`. `docker` is `inactive`. The two tar
   checksums must match. Technitium's file names have spaces (its apps' directories), hence `-print0`.

5. Unpack the state into the `--extra-files` tree and compare every file with the Fedora checksums:

   ```fish
   set L $D/var/lib
   set P $L/private
   install -d -m 700 $P $P/technitium-dns-server $P/kea $L/traefik
   tar -C $P/technitium-dns-server --strip-components=2 -xf $T 02-technitium_config/_data
   tar -C $P/kea --strip-components=2 -xf $T 05-kea_leases/_data 05-kea_config/_data
   tar -C $L/traefik --strip-components=2 -xf $T 01-traefik_acme/_data
   function sums; env LC_ALL=C sort; end
   function localsums; env -C $L sh -c 'find private/technitium-dns-server private/kea traefik -type f -print0 | xargs -0 sha256sum' | sums; end
   diff (string replace 02-technitium_config/_data private/technitium-dns-server < $T.sums | string replace 05-kea_leases/_data private/kea | string replace 05-kea_config/_data private/kea | string replace 01-traefik_acme/_data traefik | sums | psub) (localsums | psub); and echo state matches
   ```

   The last line prints `state matches`. `var/lib/private`, its two directories, `var/lib/traefik` and the AppRole
   directories are 700, the rest 755: `--extra-files` copies the modes onto the new root, and systemd gives each
   DynamicUser state directory (`technitium-dns-server`, `kea`) to its service user at start; a tmpfiles rule gives
   `acme.json` to `traefik`, mode 0600. `sums` and `localsums` stay defined for step 7.

6. Install, without the reboot (this wipes the disk):

   ```fish
   nix run nixpkgs#nixos-anywhere -- --flake git+https://github.com/greyrock-labs/nix-config#dns-02 --target-host todd@dns-02.internal.greyrock.io -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key --phases kexec,disko,install --extra-files $D --ssh-option ControlMaster=no --ssh-option ControlPath=none --ssh-option IdentityAgent=none --ssh-option IdentitiesOnly=yes
   ```

   The kexec installer keeps `10.1.20.25` and `10.1.20.30` (static, written back). If the host does not answer after
   the kexec, the JetKVM (`kvm-dns-02`) shows the installer's console.

7. Check the placed files in the installer, then boot the system:

   ```fish
   function inst; command ssh -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key root@dns-02.internal.greyrock.io $argv; end
   echo 'ls -ld /mnt /mnt/var/lib/private /mnt/var/lib/private/* /mnt/var/lib/traefik /mnt/var/lib/openbao-agent/approle; ls -l /mnt/var/lib/private/kea /mnt/var/lib/traefik /mnt/var/lib/openbao-agent/approle' | inst bash -s
   echo 'cd /mnt/var/lib && find private/technitium-dns-server private/kea traefik -type f -print0 | xargs -0 sha256sum' | inst bash -s | sums | diff - (localsums | psub); and echo state matches
   inst 'umount -R /mnt; reboot'
   ```

   `/mnt` is `drwxr-xr-x`, the other directories `drwx------ root root`, the AppRole files `-r-------- root root`, and
   the last line prints `state matches`. The kexec installer answers with the Fedora host's key (Installing, above).

8. After the first boot (the host key is new), check every service:

   ```fish
   ssh-keygen -R dns-02.internal.greyrock.io
   echo 'systemctl --failed --no-legend; systemctl is-active systemd-networkd openbao-agent-host technitium-dns-server kea-dhcp4-server kea-sync traefik prometheus-node-exporter prometheus-smartctl-exporter comin; ip -br a show enp85s0; sudo journalctl -b -u openbao-agent-host | grep -c "authentication successful"; sudo journalctl -b -u kea-sync --no-pager | tail -n 3' | on dns-02 bash -s
   for n in cloudflare.com dns-01.internal.greyrock.io dns-02.greyrock.io; dig +short @10.1.20.25 $n; end
   on dns-01 sudo docker exec -i kea-sync python3 - ha-heartbeat < scripts/kea-command.py
   on dns-02 sudo nix shell nixpkgs#python3 -c python3 - ha-heartbeat < scripts/kea-command.py
   tech dns-01 admin/cluster/state | jq -r '.response.clusterNodes[] | "\(.name) \(.type) \(.state) \(.lastSeen)"'
   curl -sv -o /dev/null https://dns-02.greyrock.io/ 2>&1 | grep -E 'SSL connection using|subject:|issuer:|expire date:|< HTTP'
   ```

   Expected: no failed units; every unit `active`; both addresses on `enp85s0`; at least one `authentication
   successful` (the login comes from `10.1.20.25`, the address the AppRole is bound to); kea-sync's last lines show its
   startup sync and `listening on 10.1.20.30:8090`; `dig` answers all three names (`10.1.20.25` for the last). Kea's
   `state` is `hot-standby` on both hosts (dns-02 passes through `waiting`, `syncing` and `ready` first; wait a minute
   and ask again). dns-01 shows `dns-02.dns.internal.greyrock.io Secondary Connected` with a fresh `lastSeen`; if it
   stays `Unreachable` and dns-01's Technitium log shows a DANE validation error, run `tech dns-02
   'admin/cluster/updateIpAddress?ipAddresses=10.1.20.25'` and check again. The console answers `HTTP/2 200` over TLS
   1.3 with `X25519MLKEM768`, subject `CN=*.greyrock.io`, issuer `O=Google Trust Services` and expire date
   `Mar 12 16:46:37 2027 GMT`: the carried-over certificate, not a new one. At the install Traefik served `CN=TRAEFIK
   DEFAULT CERT` instead and logged `open /var/lib/traefik/acme.json: permission denied`: the tmpfiles `z` rule cannot
   give the root-owned file to `traefik`, as systemd-tmpfiles refuses it (`Detected unsafe path transition
   /var/lib/traefik (owned by traefik) → /var/lib/traefik/acme.json (owned by root)`). `sudo chown traefik:traefik
   /var/lib/traefik/acme.json; sudo systemctl restart traefik` fixed it; Caddy replaces Traefik next (step 20).

   NetBox's `kea-sync dns-02` webhook (`https://dns-02-kea-sync.greyrock.io/hook`, event rule on IP address changes)
   must reach kea-sync. kea-sync logs nothing when the configuration is unchanged, so watch Traefik's connection to it
   on `lo` while an IP address that no reservation or DNS name uses is created and deleted in NetBox (`198.51.100.1/32`,
   description `kea-sync webhook check`, no tag; not `192.0.2.1`, which is the `dns-probe` target; the agent through the
   NetBox API or the owner in the UI):

   ```fish
   on dns-02 sudo timeout 120 tcpdump -i lo -nn -A -l 'tcp src port 8090' | grep --line-buffered 'HTTP/1.0'
   ```

   It prints `HTTP/1.0 202 Accepted` once for the create and once for the delete (a bad signature would give `403
   Forbidden`).

9. Remove the copies once every check passed:

   ```fish
   on dns-01 sudo rm -v /root/dns-02-state.tar
   rm -r $D $T $T.sums
   ```

   `$XDG_RUNTIME_DIR/dns-02-old-accessors.json` stays for step 11.

10. comin and Prometheus: `on dns-02 comin status` shows `main` deployed. The agent merges the home-ops pull request
    that adds `dns-02.internal.greyrock.io:4243` to the `comin` scrape config
    (`kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/comin.yaml`), then checks Prometheus: `up` is
    1 for `dns-02.internal.greyrock.io:9100`, `:9633` and `:4243`, `comin_deployment_info` for the host shows `main`,
    and blackbox's DNS probe of `10.1.20.25:53` succeeds.

11. Cleanup ([Cleanup checklist](#cleanup-checklist-every-host); the list under dns-02 in Status). Delete Technitium's
    `dexd-dns-02` token on dns-01 as `admin`, and check its value (`kv/hosts/dns-02/technitium-dexd` `token`) is refused:

    ```fish
    set p (tech dns-01 admin/sessions/list | jq -r '.response.sessions[] | select(.username == "dexd" and .tokenName == "dexd-dns-02") | .partialToken')
    tech dns-01 "admin/sessions/delete?partialToken=$p" | jq -r .status
    tech dns-01 admin/sessions/list | jq -r '.response.sessions[] | select(.username == "dexd") | .tokenName'
    curl -sS -H "Authorization: Bearer "(bao kv get -field=token kv/hosts/dns-02/technitium-dexd) https://dns-01.greyrock.io/api/user/profile/get | jq -r .status
    ```

    `ok`, then only `dexd-nas` and `dexd-dns-01`, then `invalid-token`. The agent soft-deletes the two paths nothing
    reads any more, with its own token:

    ```fish
    bao kv delete kv/hosts/dns-02/technitium-dexd
    bao kv delete kv/ansible/dns-02/doco-cd
    ```

    It proves that safe (no failed units, `openbao-agent-host` without errors, `/run/secrets/traefik-env` and
    `kea-sync-env` rendered, DNS, the console and the webhook answering, Kea in `hot-standby`), then gives the owner
    the hard-delete commands (`bao kv metadata delete kv/hosts/dns-02/technitium-dexd`, `bao kv metadata delete
    kv/ansible/dns-02/doco-cd`) and checks `bao kv metadata get` answers `No value found` for each. The owner destroys
    the Fedora host's `secret_id`:

    ```fish
    for a in (jq -r '.[]' $XDG_RUNTIME_DIR/dns-02-old-accessors.json); bao write auth/approle/role/dns-02/secret-id-accessor/destroy secret_id_accessor=$a; end
    bao list auth/approle/role/dns-02/secret-id
    rm $XDG_RUNTIME_DIR/dns-02-old-accessors.json
    ```

    One accessor is left, the NixOS host's; after `on dns-02 sudo systemctl restart openbao-agent-host` the agent logs
    `authentication successful`. Kept: `kv/hosts/dns-02/cloudflare-traefik` and `google-trust-services-eab` (the NixOS
    Traefik reads them with the carried-over ACME account), `kv/hosts/dns-02/kea-sync` (kea-sync's NetBox token and
    webhook secret), `kv/shared/technitium` (dns-01 and the cluster) and `kv/admin/approle/dns-02`. office-gw: `/ip
    firewall filter print stats where comment~"dns-02"` (and `nat`) lists nothing. home-ops `docker/dns-02` still
    names the deleted paths until step 20 removes it; nothing runs it any more.

#### dns-01

`nixos/hosts/dns-01/` (step 22, 2026-12-22), on the dns role as dns-02's ([dns-02](#dns-02)), written from home-ops
`ansible/dns/` (inventory host `dns-01`) and `docker/dns-01/` (`07-backup`, `08-netbootxyz`, `09-openbao-unseal`, README
"Network boot", "Backups", "OpenBao unlocker", "Firewall"), with facts read on the Fedora host over SSH as tank, changing
nothing (`hostnamectl`, `lsblk`, `ls -l /dev/disk/by-id/`, `/sys/firmware/efi`, `mokutil --sb-state`, the PCI drivers,
`ip -br link`, `ip -br a`, `ip route`, `resolvectl dns`, `firewall-cmd --list-all`, `ss -tulnp`, `docker ps`, `du` of the
volumes, `docker inspect openbao-unseal`, `ls -ln /var/opt/openbao-unseal`). Caddy, not Traefik (Decisions). What only
dns-01 runs is three traits beside `dnsSync`: `netboot` (`nixos/modules/dns/netboot.nix`), `technitiumBackup`
(`nixos/modules/dns/technitium-backup.nix`) and `openbaoUnseal` (`nixos/modules/dns/openbao-unseal.nix`).

| Part | Fedora today | NixOS |
|---|---|---|
| Hardware, disk | NUC13ANHi5 (16 threads, 62 GiB), one SATA SSD `sda` (INTEL SSDSC2BB800G4, 745.2G, serial `PHWL4343005F800RGN`; GPT with BIOS boot, 512M ESP and xfs), UEFI, Secure Boot disabled; a JetKVM on USB until 2027-01-02 (since then on Home Assistant's machine); drivers `ahci`, `igc`, `thunderbolt`, `xhci_hcd` as on dns-02 | `disko.nix`: `/dev/disk/by-id/ata-INTEL_SSDSC2BB800G4_PHWL4343005F800RGN`, 1 GB ESP at `/boot`, ext4 `/`; zram; `hardware.nix` as dns-02's |
| Network | NetworkManager, static `10.1.20.23/24` and `10.1.20.29/24` on `enp85s0` (MAC `48:21:0b:5a:4f:a7`) via `10.1.20.1`, DNS `10.1.20.23` and `10.1.20.25`, IPv6 from router advertisements; chrony with Fedora's pool | `mySystem.network.static` as on dns-02 with these values; NTP from `10.1.20.16` to `.19` |
| Technitium, Kea, kea-sync, dns-sync | containers; cluster primary, Kea hot-standby primary on `10.1.20.29`, dns-sync on `10.1.20.23:8091` | the traits `dns` (peer `10.1.20.25`), `kea` (HA name `dns-01`, `mySystem.kea.serverName`) and `dnsSync`; every `kv/hosts/<host>/` path from the hostname |
| Reverse proxy | Traefik container: `dns-01`, `dns-01-dns-sync`, `dns-01-kea-sync` and `dns-01-netboot` (netboot.xyz's web UI) | Caddy as on dns-02 with its own two secrets (below): `dns-01.greyrock.io` to the console, `dns-01-dns-sync` and `dns-01-kea-sync` `/hook` only. No netboot web UI: only the boot file is served (Decisions) |
| Netboot | `netbootxyz` container, its dnsmasq TFTP on `10.1.20.23:69/udp` published by Docker, `--tftp-single-port` | `netboot-tftp.service`: dnsmasq with TFTP only (`--port=0`), `--tftp-single-port`, on `10.1.20.23`, DynamicUser with `CAP_NET_BIND_SERVICE`; the root is `pkgs/netbootxyz-snponly`, which holds only `netboot.xyz-snponly.efi`; UDP 69 open to all |
| Technitium backup | `technitium-backup` container, a loop to 08:15 UTC, through Traefik to the console | `technitium-backup.service` (oneshot, user `technitium-backup`) and timer `*-*-* 08:15:00 UTC`, `Persistent`, with `backup.sh`'s steps unchanged but the console reached at `http://10.1.20.23:5380`; writes `technitium_backup.prom` to `/var/lib/node-exporter`, which node-exporter reads (`--collector.textfile.directory`), so `TechnitiumBackupMissing` (instance `dns-01.internal.greyrock.io:9100`) keeps working |
| OpenBao unlocker | `openbao-unseal` container, host network: API `10.1.20.23:8200` (TLS), metrics `:9201`, Raft `8201`, `9202`; data volume `openbao-unseal_data` (424K); files in `/var/opt/openbao-unseal` (uid 100, 0400: `static.key` 64 bytes, `tls.crt`, `tls.key`) | `services.openbao` with `config.hcl`'s settings (node `dns-01`, static seal key id `dns-01-1`, the two listeners, telemetry); Raft in `/var/lib/private/openbao`; the three files in `/var/lib/openbao-unseal/` (root, 0400, directory 0700), handed to the DynamicUser service with `LoadCredential` and read from `/run/credentials/openbao.service/` |
| Exporters | node-exporter (host, 9100, open to all; textfile collector on `/var/lib/node-exporter`), smartctl-exporter (9633) | `monitoring.nix`: same ports, cluster nodes only |
| Firewall | firewalld public: ssh, dns, dhcp, dhcpv6-client, mdns, 9100/tcp; 53443 from `10.1.20.25`; 8005 from `10.1.20.25` and `10.1.20.30`; 8200 from `10.1.20.12` (the NAS); 9201 from `10.1.20.10`; 69/udp, 80, 443 and 9633 through Docker | NixOS firewall: 22, 53, 67/udp, 69/udp, 80, 443; 53443 as before; 8005 from every server that can be in the Kea pair (`mySystem.kea.haSources`); 8200 from `10.1.20.12`; 9201, the exporters and comin (4243) from the cluster nodes (`10.1.20.10`, `.31`, `.33`) |

Evaluated: TCP 22, 53, 80, 443 and UDP 53, 67, 69 open; the rules above in `networking.firewall.extraCommands`; secrets
`caddy-env`, `dns-sync-env`, `kea-sync-env` and `technitium-backup-env`; webhooks `dns-sync` (`10.1.20.23:8091`) and
`kea-sync` (`10.1.20.29:8090`); NetworkManager and Traefik off. Smoke test in a throwaway container (not the host):
the TFTP command line, as `nobody` with only `CAP_NET_BIND_SERVICE` (`setpriv`) on `127.0.0.1`, sent
`netboot.xyz-snponly.efi` in single port mode and the received file's sha256 is `8ccb8ca9…`, that of the file the
container serves; nixpkgs' OpenBao with the generated `openbao.hcl.json` (addresses changed to `127.0.0.1`, a random
32-byte static key, a self-signed certificate) initialised (`Seal Type static`, `Storage Type raft`), answered `200` on
the metrics listener and `403` for metrics on the API listener, and came back unsealed after a restart.
`technitium-backup` is a `writeShellApplication`, so it passed ShellCheck in the build; it has not run against R2.

Secrets, all under `kv/hosts/dns-01/`, which `host-dns-01` allows. `git grep` of both repositories finds no other
reader of any of them than home-ops `docker/dns-01/.doco-cd.yaml`, the Fedora dns-01 this host replaces:

| File (`/run/secrets/`) | Read by | From |
|---|---|---|
| `caddy-env` | `caddy.service` | `cloudflare-caddy` `password`, `google-trust-services-eab-caddy` `kid` and `hmac` (new, below) |
| `kea-sync-env` | `kea-sync.service` | `kea-sync` `netbox_token`, `webhook_secret` |
| `dns-sync-env` | `dns-sync.service` | `netbox-dns-sync` `netbox token`, `password`; `technitium-dns-sync` `token` |
| `technitium-backup-env` | `technitium-backup.service` | `technitium-backup` `token` (Technitium user `backup`), `technitium-backups-age` `public_key`, `backblaze-b2-technitium-backups` `access_key_id`, `secret_access_key`, `endpoint`, `region` (B2 key `home-ops-technitium-backups`, limited to that bucket) |

Caddy's own two credentials (the Fedora Traefik's `cloudflare-traefik` and `google-trust-services-eab` stay its own and
go with it):

| Credential | Name at the issuer | Issuer (where it is revoked) | Stored at | Used by |
|---|---|---|---|---|
| Cloudflare API token, Zone DNS edit on `greyrock.io` | `caddy - dns-01` | Cloudflare dashboard, My Profile > API Tokens (owner) | `kv/hosts/dns-01/cloudflare-caddy#password` | dns-01's Caddy, the ACME DNS challenge (`caddy-env`) |
| Google Trust Services EAB key | none: Public CA keys have no label (`gcloud publicca external-account-keys create`, project `grey-rock-labs`) | Google Cloud Public CA, project `grey-rock-labs`; nothing to revoke: a key binds to the first ACME account registered with it and cannot register another | `kv/hosts/dns-01/google-trust-services-eab-caddy#kid`, `#hmac` | dns-01's Caddy, its ACME account (`caddy-env`) |

The same issuer, name and user are each path's custom metadata (`issuer`, `name`, `used_by`).

What the install (step 24, runbook [Install (step 23)](#install-step-23)) needs besides dns-02's ([Install (step 19)](#install-step-19)):

- State: `02-technitium_config` (1.0G, mostly the query logs; to `/var/lib/private/technitium-dns-server/`),
  `05-kea_leases` and `05-kea_config` (to `/var/lib/private/kea/`), and `openbao-unseal_data` (424K, the Raft data;
  to `/var/lib/private/openbao/`). Not carried over: `01-traefik_acme` (Caddy has its own account),
  `08-netbootxyz_config` and `_assets` (the boot file comes from the package), `05-kea_control`, `doco-cd_data` and
  the anonymous volume `c4372e68…`.
- The unlocker's files are TPM-encrypted since 2026-12-27, so a reinstall makes them as in
  [OpenBao unlocker keys](#openbao-unlocker-keys) and not as here.
- The OpenBao unlocker's three files, from the owner's 1Password (vault `OpenBao`, which no agent reads), never from
  OpenBao: the owner writes them into the `--extra-files` tree on tmpfs at `var/lib/openbao-unseal/` (root, 0400,
  directory 0700), in one `op` call chain, then they are compared by hash with the Fedora host's
  (`/var/opt/openbao-unseal/static.key`, `tls.crt`, `tls.key`, named one by one: `todd` cannot read the directory, so
  a `*` there is not expanded; `static.key` must stay 64 bytes, no newline added; [Install (step 23)](#install-step-23),
  step 1):

  ```fish
  set -l u $XDG_RUNTIME_DIR/dns-01-files/var/lib/openbao-unseal; install -d -m 700 $u; and op document get 'Unlocker dns-01 - static key' --vault OpenBao --out-file $u/static.key; and op document get 'Unlocker dns-01 - TLS certificate' --vault OpenBao --out-file $u/tls.crt; and op document get 'Unlocker dns-01 - TLS key' --vault OpenBao --out-file $u/tls.key; and chmod 400 $u/*; and sha256sum $u/*
  ```

- During the outage the NAS OpenBao keeps running unsealed; it only needs the unlocker after a restart of its own, so
  the NAS must not restart until dns-01's `openbao` answers `Sealed false`. nixpkgs' OpenBao (2.7.3 in the locked
  nixpkgs, `nix eval` of `pkgs.openbao.version`) is one patch release older than the container's (2.7.4, the
  unlocker's own `sys/seal-status`), so the install downgrades it. The 2.7.4 changelog (OpenBao `CHANGELOG.md`, "2.7.4,
  December 17, 2026", read 2026-12-22) lists no storage, Raft or seal format change: its SECURITY items are request
  and policy path canonicalisation (`allowed_parameters`, policy names), limits on cached authorisation requests,
  policy merges with Control Groups, a root-namespace Shamir key overwrite during namespace root key rotation, MySQL
  `allowAllFiles` and `sys/pprof` `debug=2`; its BUG FIXES are the file audit device after reopening, HA leader
  discovery on standbys, child-namespace unseal ("invalid storage prefixing", namespaces the unlocker does not use),
  a `generate-root` panic and OIDC redirects in the UI. 2.7.3 therefore reads the 2.7.4 Raft data unchanged; what the
  downgrade loses is those security fixes, on an API only the NAS can reach (firewall). nixpkgs `master` already has
  2.7.4 (`pkgs/by-name/op/openbao/package.nix`, read 2026-12-22; `nixos-unstable` still 2.7.3), so Renovate's lock
  file maintenance brings it back.
- dns-02 serves DNS and DHCP alone meanwhile (it is the Kea standby and the Technitium secondary), and PXE clients get
  no boot file. dns-01's Technitium already trusts `X-Forwarded-For` from `10.1.20.23` (`settings/get`:
  `webServiceReverseProxyAddresses` `["10.1.20.23"]`, console on `[::]`, read 2026-12-22), so Caddy's clients show
  as themselves; dns-02's still lists `172.16.0.0/12`, so its console sees Caddy (`10.1.20.25`) as the client.
- home-ops at the install: dns-01's names (`dns-01`, `dns-01-dns-sync`, `dns-01-kea-sync`) move from dexd to the
  DNSEndpoint `dns-hosts`, and `dns-01-netboot` goes; the `comin` scrape target `dns-01.internal.greyrock.io:4243`.
  `dns-01.greyrock.io` is the address the cluster's Technitium external-dns writes to (`TECHNITIUM_URL`, failover
  `dns-02.greyrock.io`), so the move cannot delete it first and let external-dns add it, as for dns-02: external-dns
  would have nothing to write to. The runbook adopts the records instead: external-dns's ownership TXT record is
  added beside each A record and dexd's removed, with dexd stopped (step 4).

#### Install (step 23)

**A reinstall today differs from this record:** `openbao` loads the encrypted `.cred` files, not the plain `static.key` and
`tls.key` steps 1 and 7 place. Put only `tls.crt` in the `--extra-files` tree. After the first boot, make a `.cred` file on
dns-01 for each name in `LoadCredentialEncrypted` from the owner's 1Password originals, then start `openbao`
([OpenBao unlocker keys](#openbao-unlocker-keys)). Until then the NAS must not restart.

[Install (step 19)](#install-step-19) with dns-01's values (`10.1.20.23`, Kea `10.1.20.29`, the disk
`/dev/disk/by-id/ata-INTEL_SSDSC2BB800G4_PHWL4343005F800RGN`, then with a JetKVM), Caddy from the start with its
own account (no `acme.json` is carried), and what only dns-01 has: dexd's names adopted by external-dns, the OpenBao
unlocker's Raft data and its three files from the owner's 1Password, dns-sync, netboot and the Technitium backup.
Every block runs from a desktop, in fish, where `nix` is installed; the agent runs them at the owner's go with tank's
key, except the `op` command in step 1 and the NAS command in step 10, which the owner runs. `on`, `tech` and the
Fedora/NixOS split of `kea-command.py` are as in step 19.

The outage, from the `systemctl stop docker` in step 5 until dns-01's services answer after the first boot (dns-02's
took 4 min 5 s, 14:46:15 to 14:50:20; dns-01's tar is four times larger):

- DNS: dns-02 alone. Every Kea scope but `192.168.24.0/24` lists `10.1.20.23` first, so clients wait for it to time out
  and ask `10.1.20.25`. office-gw's capture rules (`dns: force lan|guest|cameras to dns-01`, home-ops
  `docs/network/router-baseline.md`) send every query from `LAN`, guest and cameras that is not addressed to either
  dns server to `10.1.20.23`, so a client with a hard-coded resolver has no DNS for the outage; VLAN 20 is not
  captured. dns-02's Technitium (the secondary) answers from its copies of every zone and shows dns-01 as
  Unreachable. The cluster's Technitium external-dns cannot write (dns-02 holds only secondary zones): make no change
  to a DNSEndpoint, HTTPRoute or Service meanwhile.
- DHCP: dns-02's Kea is the hot-standby standby; it takes over every scope once it sees its partner gone (state
  `partner-down`), and dns-01's Kea syncs from it after the boot and returns to `hot-standby` as primary. The relays
  also send to `10.1.20.29`; nothing answers there meanwhile. Make no IP address change in NetBox: the
  `kea-sync dns-01` and `dns-sync dns-01` webhooks (`https://dns-01-kea-sync.greyrock.io/hook`,
  `https://dns-01-dns-sync.greyrock.io/hook`) fail, and dns-sync runs only on dns-01.
- PXE: no boot file (`next-server` `10.1.20.23`); UEFI HTTP boot from `boot.netboot.xyz` is unaffected.
- OpenBao: the NAS OpenBao stays unsealed (it stayed so through a reboot of dns-01, home-ops `docker/nas/README.md`),
  but it cannot unseal after a restart of its own until the unlocker is back: the NAS must not restart, and nothing
  may restart its OpenBao container, until step 10 shows the unlocker `sealed false`.
- Alerts that fire meanwhile (no silences): `TargetDown` for dns-01's exporters, `OpenBaoDown` for the unlocker
  (`job="openbao"`, `openbao="unlocker"`), blackbox's DNS probes of `10.1.20.23:53`.

Read 2026-12-22, before the install, as tank, changing nothing: the system on `main` (`9d16e59`) is
`85jm1f54sq48c5zzb8dc5mkzkil8ka36-nixos-system-dns-01-…` (`nix eval` of `toplevel.outPath`), in niks3
(`https://niks3.greyrock.io/85jm1f54sq48c5zzb8dc5mkzkil8ka36.narinfo` 200); one disk, `sda` 745.2G (INTEL
SSDSC2BB800G4, serial `PHWL4343005F800RGN`); the volumes (`du -sh`): `02-technitium_config` 1.0G (`apps` 997M, the
query logs; `stats` 25M; `cache.bin` 3.1M; `zones` 88K), `05-kea_leases` 16K (`kea-leases4.csv`, `kea-leases4.csv.2`),
`05-kea_config` 36K (`kea-dhcp4.conf`), `openbao-unseal_data` 424K (`vault.db` and `raft/raft.db`; the container mounts
it at `/openbao/file`, its Raft `path`, so its contents are the NixOS Raft directory as they are), and, not carried,
`01-traefik_acme` 16K, `08-netbootxyz_config` 35M, `08-netbootxyz_assets` 0, `05-kea_control`, `doco-cd_data` 116M,
`c4372e68…` 20K. `/var/opt/openbao-unseal` holds `static.key` (64 bytes), `tls.crt` (652) and `tls.key` (241), uid
100, 0400. `scripts/kea-command.py ha-heartbeat` gives `hot-standby` on dns-01 (scope `dns-01`) and dns-02 (no scope)
at 20:37:50Z; dns-01's `admin/cluster/state` shows `dns-02.dns.internal.greyrock.io Secondary Connected` (lastSeen
20:37:53Z) and dns-02's shows `dns-01.dns.internal.greyrock.io Primary Connected`; the unlocker's
`sys/seal-status` (from dns-01) is `sealed false`, type `static`, `2.7.4`, `raft`; the NAS OpenBao's is `sealed false`,
type `transit`. dns-01's API tokens (`admin/sessions/list`): `dexd-nas`, `dexd-dns-01` (user `dexd`), `dns-sync`,
`technitium-backup` (user `backup`). Every dexd record (`dns-01`, `dns-01-dns-sync`, `dns-01-kea-sync`,
`dns-01-netboot`) is A `10.1.20.23` with TXT `a-<name>` `heritage=dexd-technitium,…/owner=dexd-dns-01,…`; dns-02's
names carry external-dns's TXT `k8s.main.a-<name>` with `"heritage=external-dns,external-dns/owner=main,
external-dns/resource=crd/network/dns-hosts"` (the quotes are part of the text). dexd v2.0.1 deletes nothing when it
stops (`cmd/dexd-technitium/main.go`: SIGTERM ends the controller loop), but it reconciles on Docker events, so step 4
stops it by name before anything else stops. `https://dns-01.greyrock.io/` serves Traefik's `CN=*.greyrock.io`
(Google Trust Services, expires `Mar 12 17:32:07 2027 GMT`); Caddy gets its own.

1. Owner: note the Fedora host's `secret_id` accessors (destroyed in step 14), mint a new `secret_id` for AppRole
   `dns-01`, store both IDs in `kv/admin/approle/dns-01` (a new version), and put them in the `--extra-files` tree:

   ```fish
   set -x BAO_ADDR https://bao.greyrock.io
   set D $XDG_RUNTIME_DIR/dns-01-files
   set A $D/var/lib/openbao-agent/approle
   install -d -m 755 $D $D/var $D/var/lib; install -d -m 700 $D/var/lib/openbao-agent $A
   bao list -format=json auth/approle/role/dns-01/secret-id > $XDG_RUNTIME_DIR/dns-01-old-accessors.json
   bao read -field=role_id auth/approle/role/dns-01/role-id > $A/role_id
   bao write -f -field=secret_id auth/approle/role/dns-01/secret-id > $A/secret_id
   chmod 400 $A/role_id $A/secret_id
   jq -n --rawfile r $A/role_id --rawfile s $A/secret_id '{role_id: ($r | rtrimstr("\n")), secret_id: ($s | rtrimstr("\n"))}' | bao kv put -mount=kv admin/approle/dns-01 - >/dev/null
   jq length $XDG_RUNTIME_DIR/dns-01-old-accessors.json; wc -c $A/role_id $A/secret_id
   ```

   The accessor count is at least 1 and neither file is empty. Then the owner writes the unlocker's three files from
   1Password with the `op` command under [dns-01](#dns-01) (it writes into `$D/var/lib/openbao-unseal`). The agent
   defines `on` and `tech` (step 19, step 1, with `dns-01` for the host) and compares them with the Fedora host's:

   ```fish
   set U $D/var/lib/openbao-unseal
   diff (on dns-01 sudo sha256sum /var/opt/openbao-unseal/{static.key,tls.crt,tls.key} | string split -f1 ' ' | psub) (sha256sum $U/{static.key,tls.crt,tls.key} | string split -f1 ' ' | psub); and echo unlocker files match
   wc -c < $U/static.key; stat -c '%a %n' $U $U/*
   ```

   `unlocker files match`; `64`; the directory `700`, the files `400`. The braces expand on the desktop, so the remote
   `sha256sum` gets three names (a `*` would reach `todd`'s shell, which cannot read the directory). Do not go on
   otherwise: an unlocker started with another `static.key` cannot unseal its Raft data.

2. home-ops, agent: add dns-01's names to the DNSEndpoint before dexd stops, so external-dns already wants them. Add
   `dns-01.greyrock.io`, `dns-01-dns-sync.greyrock.io` and `dns-01-kea-sync.greyrock.io` (A `10.1.20.23`) to
   `kubernetes/apps/network/external-dns/technitium/dns-hosts-dnsendpoint.yaml` (and its header comment), merge on
   green and reconcile the Flux Kustomization that applies it. external-dns does not take over records another owner
   made (Decisions), so nothing changes yet:

   ```fish
   for n in dns-01.greyrock.io dns-01-dns-sync.greyrock.io dns-01-kea-sync.greyrock.io; dig +short @10.1.20.23 $n A; dig +short @10.1.20.23 a-$n TXT; dig +short @10.1.20.23 k8s.main.a-$n TXT; end
   KUBECONFIG=~/src/greyrock-labs/home-ops/kubeconfig kubectl -n network logs deploy/externaldns-technitium -c external-dns --since 10m | grep -iE 'dns-01|error'
   ```

   Each name still answers `10.1.20.23` with dexd's TXT. If external-dns created its own `k8s.main.a-` TXT for a name
   anyway, step 4 skips adding it.

3. Before Docker stops, check that dns-02 carries DNS and DHCP and that the NAS OpenBao is unsealed:

   ```fish
   dig +short @10.1.20.25 cloudflare.com; dig +short @10.1.20.25 dns-01.internal.greyrock.io
   on dns-02 sudo nix shell nixpkgs#python3 -c python3 - ha-heartbeat < scripts/kea-command.py
   tech dns-02 admin/cluster/state | jq -r '.response.clusterNodes[] | "\(.name) \(.type) \(.state) \(.lastSeen)"'
   curl -sS https://bao.greyrock.io/v1/sys/seal-status | jq -c '{sealed, type}'
   ```

   `dig` answers both names (`10.1.20.23` for the second); dns-02's Kea `state` is `hot-standby`; dns-02 sees dns-01
   `Primary Connected`; the NAS OpenBao is `{"sealed":false,"type":"transit"}`. Do not go on otherwise.

4. Stop dexd and doco-cd (doco-cd would recreate dexd), then hand dexd's names to external-dns in dns-01's Technitium
   (still Fedora): add external-dns's ownership TXT record beside each A record, copied byte for byte from dns-02's
   (`characterStringsBase64`), remove dexd's, and remove `dns-01-netboot` (no web UI on NixOS):

   ```fish
   on dns-01 sudo docker stop doco-cd dexd
   function rec --argument-names name; tech dns-01 "zones/records/get?zone=greyrock.io&domain=$name" | jq -r '.response.records[] | select(.type == "TXT") | .rData.characterStringsBase64 | join(",")'; end
   set own (rec k8s.main.a-dns-02.greyrock.io)
   for n in dns-01.greyrock.io dns-01-dns-sync.greyrock.io dns-01-kea-sync.greyrock.io
       test -n "$(rec k8s.main.a-$n)"; or tech dns-01 "zones/records/add?zone=greyrock.io&domain=k8s.main.a-$n&type=TXT&ttl=3600&characterStringsBase64="(string escape --style=url -- $own) | jq -r .status
       tech dns-01 "zones/records/delete?zone=greyrock.io&domain=a-$n&type=TXT&characterStringsBase64="(string escape --style=url -- (rec a-$n)) | jq -r .status
   end
   tech dns-01 "zones/records/delete?zone=greyrock.io&domain=a-dns-01-netboot.greyrock.io&type=TXT&characterStringsBase64="(string escape --style=url -- (rec a-dns-01-netboot.greyrock.io)) | jq -r .status
   tech dns-01 "zones/records/delete?zone=greyrock.io&domain=dns-01-netboot.greyrock.io&type=A&ipAddress=10.1.20.23" | jq -r .status
   ```

   Every call answers `ok`. Then let external-dns run (restart it, so it does not wait for its interval) and check that
   it owns the three names and changes nothing:

   ```fish
   KUBECONFIG=~/src/greyrock-labs/home-ops/kubeconfig kubectl -n network rollout restart deploy/externaldns-technitium
   KUBECONFIG=~/src/greyrock-labs/home-ops/kubeconfig kubectl -n network rollout status deploy/externaldns-technitium
   for s in 10.1.20.23 10.1.20.25; for n in dns-01.greyrock.io dns-01-dns-sync.greyrock.io dns-01-kea-sync.greyrock.io dns-01-netboot.greyrock.io; echo "$s $n: "(dig +short @$s $n A)" | "(dig +short @$s a-$n TXT)" | "(dig +short @$s k8s.main.a-$n TXT); end; end
   KUBECONFIG=~/src/greyrock-labs/home-ops/kubeconfig kubectl -n network logs deploy/externaldns-technitium -c external-dns --since 5m | grep -iE 'dns-01|error|skipping'
   ```

   On both servers the three names answer `10.1.20.23` with only the `k8s.main.a-` TXT naming `crd/network/dns-hosts`,
   and `dns-01-netboot.greyrock.io` answers nothing; external-dns logs no create, delete, skip or error for them
   (`All records are already up to date`). The `dexd` stack stays stopped and leaves with Docker; its token goes in step 14.

5. Check the disk, stop Docker (every container), copy the four volumes into a tar on the desktop and to dns-02 (the
   second copy), and compare the checksums. The outage starts here:

   ```fish
   echo 'lsblk -o NAME,SIZE,TYPE,MODEL,SERIAL; sudo systemctl stop docker.socket docker.service; systemctl is-active docker' | on dns-01 bash -s
   set T $XDG_RUNTIME_DIR/dns-01-state.tar
   set V 02-technitium_config/_data 05-kea_leases/_data 05-kea_config/_data openbao-unseal_data/_data
   on dns-01 sudo tar -C /var/lib/docker/volumes -cf - $V > $T
   echo "cd /var/lib/docker/volumes && find $V -type f -print0 | xargs -0 sha256sum" | on dns-01 sudo bash -s > $T.sums
   on dns-02 sudo install -m 0600 /dev/stdin /root/dns-01-state.tar < $T
   on dns-02 sudo sha256sum /root/dns-01-state.tar; sha256sum $T; count < $T.sums
   ```

   One disk, `sda`, 745.2G, the INTEL SSD with serial `PHWL4343005F800RGN`. `docker` is `inactive`. The two tar
   checksums must match. The tar is about 1 GB; `$XDG_RUNTIME_DIR` must hold it and its unpacked copy (the
   workstation's tmpfs has 6.3G).

6. Unpack the state into the `--extra-files` tree and compare every file with the Fedora checksums:

   ```fish
   set L $D/var/lib
   set P $L/private
   install -d -m 700 $P $P/technitium-dns-server $P/kea $P/openbao
   tar -C $P/technitium-dns-server --strip-components=2 -xf $T 02-technitium_config/_data
   tar -C $P/kea --strip-components=2 -xf $T 05-kea_leases/_data 05-kea_config/_data
   tar -C $P/openbao --strip-components=2 -xf $T openbao-unseal_data/_data
   function sums; env LC_ALL=C sort; end
   function localsums; env -C $L sh -c 'find private/technitium-dns-server private/kea private/openbao -type f -print0 | xargs -0 sha256sum' | sums; end
   diff (string replace 02-technitium_config/_data private/technitium-dns-server < $T.sums | string replace 05-kea_leases/_data private/kea | string replace 05-kea_config/_data private/kea | string replace openbao-unseal_data/_data private/openbao | sums | psub) (localsums | psub); and echo state matches
   find $P/openbao -type f
   ```

   The diff prints `state matches`; `private/openbao` holds `vault.db` and `raft/raft.db`. `var/lib/private`, its three
   directories, `var/lib/openbao-unseal` and the AppRole directories are 700, the rest 755; systemd gives each
   DynamicUser state directory (`technitium-dns-server`, `kea`, `openbao`) to its service user at start.

7. Install, without the reboot (this wipes the disk):

   ```fish
   nix run nixpkgs#nixos-anywhere -- --flake git+https://github.com/greyrock-labs/nix-config#dns-01 --target-host todd@dns-01.internal.greyrock.io -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key --phases kexec,disko,install --extra-files $D --ssh-option ControlMaster=no --ssh-option ControlPath=none --ssh-option IdentityAgent=none --ssh-option IdentitiesOnly=yes
   ```

   It ends `installation finished!` with `85jm1f54…-nixos-system-dns-01` (or the system of a later `main`) from niks3.
   The kexec installer keeps `10.1.20.23` and `10.1.20.29` (static, written back). If the host does not answer after
   the kexec, a screen on the machine shows the installer's console (its JetKVM is gone since 2027-01-02).

8. Check the placed files in the installer, then boot the system:

   ```fish
   function inst; command ssh -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key root@dns-01.internal.greyrock.io $argv; end
   echo 'ls -ld /mnt /mnt/var/lib/private /mnt/var/lib/private/* /mnt/var/lib/openbao-unseal /mnt/var/lib/openbao-agent/approle; ls -l /mnt/var/lib/private/kea /mnt/var/lib/private/openbao /mnt/var/lib/openbao-unseal /mnt/var/lib/openbao-agent/approle' | inst bash -s
   echo 'cd /mnt/var/lib && find private/technitium-dns-server private/kea private/openbao -type f -print0 | xargs -0 sha256sum' | inst bash -s | sums | diff - (localsums | psub); and echo state matches
   diff (inst sha256sum /mnt/var/lib/openbao-unseal/{static.key,tls.crt,tls.key} | string split -f1 ' ' | psub) (sha256sum $U/{static.key,tls.crt,tls.key} | string split -f1 ' ' | psub); and echo unlocker files match
   inst 'umount -R /mnt; reboot'
   ```

   `/mnt` is `drwxr-xr-x`, the other directories `drwx------ root root`, the AppRole and unlocker files
   `-r-------- root root`; both diffs print their `match` line. The kexec installer answers with the Fedora host's key
   (Installing, above).

9. After the first boot (the host key is new), check every service. Caddy needs its first certificate before
   `https://dns-01.greyrock.io` answers (a DNS challenge through Cloudflare, a minute or two), so the cluster state is
   read from dns-02 first:

   ```fish
   ssh-keygen -R dns-01.internal.greyrock.io
   echo 'systemctl --failed --no-legend; systemctl is-active systemd-networkd openbao-agent-host technitium-dns-server kea-dhcp4-server kea-sync dns-sync caddy netboot-tftp openbao prometheus-node-exporter prometheus-smartctl-exporter comin technitium-backup.timer; ip -br a show enp85s0; sudo journalctl -b -u openbao-agent-host | grep -c "authentication successful"; ls /run/secrets; sudo journalctl -b -u kea-sync --no-pager | tail -n 3; sudo journalctl -b -u dns-sync --no-pager | tail -n 3' | on dns-01 bash -s
   for n in cloudflare.com dns-02.internal.greyrock.io dns-01.greyrock.io; dig +short @10.1.20.23 $n; end
   on dns-01 sudo nix shell nixpkgs#python3 -c python3 - ha-heartbeat < scripts/kea-command.py
   on dns-02 sudo nix shell nixpkgs#python3 -c python3 - ha-heartbeat < scripts/kea-command.py
   tech dns-02 admin/cluster/state | jq -r '.response.clusterNodes[] | "\(.name) \(.type) \(.state) \(.lastSeen)"'
   curl -sv -o /dev/null https://dns-01.greyrock.io/ 2>&1 | grep -E 'SSL connection using|subject:|issuer:|expire date:|< HTTP'
   ```

   Expected: no failed units; every unit `active`; both addresses on `enp85s0`; at least one `authentication
   successful` (from `10.1.20.23`, the address the AppRole is bound to); `/run/secrets` holds `caddy-env`,
   `dns-sync-env`, `kea-sync-env` and `technitium-backup-env`; kea-sync's last lines show its startup sync and
   `listening on 10.1.20.29:8090`, dns-sync's `10.1.20.23:8091`; `dig` answers all three names (`10.1.20.23` for the
   last). Kea's `state` is `hot-standby` on both hosts, dns-01 with scope `dns-01` (it passes through `waiting`,
   `syncing` and `ready` first; wait a minute and ask again). dns-02 shows `dns-01.dns.internal.greyrock.io Primary
   Connected` with a fresh `lastSeen`; if not, and dns-02's Technitium log shows a DANE validation error, run `tech
   dns-01 'admin/cluster/updateIpAddress?ipAddresses=10.1.20.23'` and check again. The console answers `HTTP/2 200`
   over TLS 1.3 with `X25519MLKEM768`, subject `CN=*.greyrock.io`, issuer Google Trust Services, an expire date about
   90 days out (Caddy's own certificate). Then `tech dns-01 admin/cluster/state` shows dns-02 `Secondary Connected`.

10. The OpenBao unlocker, and the NAS's path to it:

    ```fish
    on dns-01 curl -sk https://10.1.20.23:8200/v1/sys/seal-status | jq -c '{sealed, type, version, storage_type, initialized}'
    on dns-01 sudo journalctl -b -u openbao --no-pager | grep -iE 'unseal|error|raft' | tail -n 8
    ```

    `{"sealed":false,"type":"static","version":"2.7.3","storage_type":"raft","initialized":true}` (from the host itself:
    the API admits only the NAS from outside), and the log shows the static seal unsealing and no error. Prometheus
    reads `vault_core_unsealed{openbao="unlocker"}` 1 once it scrapes `10.1.20.23:9201` again (step 13).
    The owner checks the NAS's side, on the NAS: `sudo docker exec openbao-backup /backup/backup.sh now` connects to
    `https://10.1.20.23:8200` with the unseal CA and writes `openbao_unseal_tls_not_after_seconds`, which Prometheus
    then shows for `nas.internal.greyrock.io:9100` (home-ops `docker/nas/README.md`). From here the NAS may restart.

11. dns-01's own jobs:

    ```fish
    on dns-01 sudo systemctl start technitium-backup
    echo 'systemctl show -p Result,ExecMainStatus technitium-backup; sudo journalctl -u technitium-backup --no-pager | tail -n 5; cat /var/lib/node-exporter/technitium_backup.prom' | on dns-01 bash -s
    on dns-01 sudo timeout 180 tcpdump -i lo -nn -A -l 'tcp src port 8090 or tcp src port 8091' | grep --line-buffered 'HTTP/1'
    ```

    The backup ends `Result=success`, `ExecMainStatus=0`, logs the upload to R2 (bucket `home-ops-technitium-backups`)
    and writes `technitium_backup_last_success_timestamp_seconds` (its first run against R2). During the `tcpdump`,
    create and delete `198.51.100.1/32` in NetBox (description `kea-sync webhook check`, no tag), as in step 19,
    step 8: kea-sync (8090) and dns-sync (8091) each answer `202 Accepted` twice (a bad signature gives `403`). PXE: a
    client on VLAN 10 or 20 loads `netboot.xyz-snponly.efi`, and `on dns-01 sudo journalctl -u netboot-tftp` (dnsmasq
    logs to the journal, `--log-facility=-`) shows the transfer; without such a client, `nix shell nixpkgs#tftp-hpa -c
    tftp -m binary 10.1.20.23 -c get netboot.xyz-snponly.efi` from a VLAN 10 desktop and its `sha256sum` (`8ccb8ca9…`;
    tftp-hpa's default netascii mode changes the bytes).

12. Remove the copies once every check passed:

    ```fish
    on dns-02 sudo rm -v /root/dns-01-state.tar
    rm -r $D $T $T.sums
    ```

    `$XDG_RUNTIME_DIR/dns-01-old-accessors.json` stays for step 14.

13. comin and Prometheus: `on dns-01 comin status` shows `main` deployed. The agent merges the home-ops pull request
    that adds `dns-01.internal.greyrock.io:4243` to the `comin` scrape config
    (`kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/comin.yaml`), then checks Prometheus: `up` is
    1 for `dns-01.internal.greyrock.io:9100`, `:9633`, `:4243` and `10.1.20.23:9201` (`job="openbao"`),
    `vault_core_unsealed{openbao="unlocker"}` is 1, `comin_deployment_info` for the host shows `main`,
    `technitium_backup_last_success_timestamp_seconds{instance="dns-01.internal.greyrock.io:9100"}` is the run in step
    11, and blackbox's DNS probes of `10.1.20.23:53` succeed.

14. Cleanup ([Cleanup checklist](#cleanup-checklist-every-host); the list under dns-01 in Status). The NixOS host reads
    only `kv/hosts/dns-01/` `cloudflare-caddy`, `google-trust-services-eab-caddy`, `kea-sync`, `netbox-dns-sync`,
    `technitium-dns-sync`, `technitium-backup`, `technitium-backups-age` and `cloudflare-r2-technitium-backups` (`grep -rhoE
    'secret "kv/data/[^"]+"' nixos/modules/ nixos/hosts/dns-01/`, those the dns-01 traits use); every one stays. Fedora
    read, besides those, `cloudflare-traefik` (the token is revoked: step 22), `google-trust-services-eab` (Traefik's
    ACME account; nothing to revoke), `technitium-dexd` (Technitium token `dexd-dns-01`), `kv/shared/technitium`
    (Technitium's `TECHNITIUM_ADMIN_PASSWORD`, read only at a first start) and, from the playbook,
    `kv/ansible/dns-01/doco-cd`. Delete the `dexd-dns-01` token on dns-01 as `admin` and check its value is refused:

    ```fish
    set p (tech dns-01 admin/sessions/list | jq -r '.response.sessions[] | select(.username == "dexd" and .tokenName == "dexd-dns-01") | .partialToken')
    tech dns-01 "admin/sessions/delete?partialToken=$p" | jq -r .status
    tech dns-01 admin/sessions/list | jq -r '.response.sessions[] | "\(.username) \(.tokenName)"'
    curl -sS -H "Authorization: Bearer "(bao kv get -field=token kv/hosts/dns-01/technitium-dexd) https://dns-01.greyrock.io/api/user/profile/get | jq -r .status
    ```

    `ok`, then only `dexd dexd-nas` for `dexd` (the user stays for the NAS) beside `dns-sync` and `technitium-backup`,
    then `invalid-token`. Check Cloudflare refuses the Traefik token (`curl -sS -H "Authorization: Bearer "(bao kv get
    -field=password kv/hosts/dns-01/cloudflare-traefik) 'https://api.cloudflare.com/client/v4/zones?name=greyrock.io' |
    jq -r '.errors[0].message'` gives `Invalid access token`). Then the agent soft-deletes the four paths nothing reads,
    with its own token (doco-cd no longer runs, so `docker/dns-01/.doco-cd.yaml` naming them resolves nothing):

    ```fish
    for p in hosts/dns-01/technitium-dexd hosts/dns-01/cloudflare-traefik hosts/dns-01/google-trust-services-eab ansible/dns-01/doco-cd; bao kv delete kv/$p; end
    ```

    It proves that safe (no failed units, `openbao-agent-host` without errors after a restart, the four `/run/secrets`
    files rendered, DNS, the console and both webhooks answering, Kea in `hot-standby`), then gives the owner the
    hard-delete commands (`bao kv metadata delete` for each of the four) and checks `bao kv metadata get` answers `No
    value found` for each. `kv/shared/technitium` stays: it is the record of Technitium's `admin` password, which
    `tech` uses. The owner destroys the Fedora host's `secret_id`:

    ```fish
    for a in (jq -r '.[]' $XDG_RUNTIME_DIR/dns-01-old-accessors.json); bao write auth/approle/role/dns-01/secret-id-accessor/destroy secret_id_accessor=$a; end
    bao list auth/approle/role/dns-01/secret-id
    rm $XDG_RUNTIME_DIR/dns-01-old-accessors.json
    ```

    One accessor is left, the NixOS host's; after `on dns-01 sudo systemctl restart openbao-agent-host` the agent logs
    `authentication successful`. office-gw: `/ip firewall filter print stats where comment~"dns-01"` lists nothing (read
    2026-12-22: the resolver-01 dexd rule is already gone), and the `nat` rules `dns: masquerade lan redirect to dns-01`
    and `dns: force lan|guest|cameras to dns-01` stay (the address does not change; their counters rise again after the
    boot). No webhook can reach the old doco-cd (the NixOS host does not run it; `ss -tlnp`).

15. Not in this step: home-ops removes `docker/dns-01` and `ansible/dns` (the last dns host) in its own pull request
    (step 25, as step 21 did for dns-02): `dns-01: []` in `scripts/openbao/nixos_hosts.yaml` (dns-01 reads only
    `kv/hosts/dns-01/`), after which the owner reapplies `host-dns-01` (`scripts/openbao/apply.py policies`; it drops
    `kv/data/shared/technitium`), and every doc naming `docker/dns-01` or netboot.xyz's container (`docs/network/
    router-baseline.md` "netboot.xyz runs on dns-01 (`docker/dns-01/08-netbootxyz`)", the alert comments in
    `prometheusrules/technitium-backup.yaml` and `openbao.yaml`, `scrapeconfigs/openbao.yaml`, the external-dns
    HelmRelease's "use the Traefik routes" comment) is updated in the same pull request.

#### public-edge

`nixos/hosts/public-edge/` and `nixos/modules/public-edge.nix` (trait `publicEdge`), step 26, 2026-12-22. Written from
home-ops `ansible/public-edge/` (playbook, `public.nmconnection`, `public-edge.conf.j2`, `public-edge-route.service`) and
`docker/public-edge/` (`01-crowdsec` to `05-exporters`, `.doco-cd.yaml`). Facts were read on the Fedora host over SSH as
tank (port 22222) without changing anything: `hostnamectl`, `ip -br link`, `ip -br a`, `ip route`, `resolvectl dns`,
`lsblk`, `sudo sfdisk -d /dev/vda`, `/proc/cmdline`, `free`, `sudo firewall-cmd --list-all-zones`, `sudo ss -tulnp`,
`sudo docker ps`, `docker volume ls` and `du`, `sudo wg show public-edge`, `/etc/wireguard/public-edge.conf` without its
key, `ip route show dev public-edge`, `sudo iptables -S`, `sudo ipset list -terse`. CrowdSec, the country blocks, comin
and node-exporter are the modules the resolvers use. CrowdSec's machine is `public-edge` and its bouncer key is
`bouncer_key_public_edge`, as in the container.

| Part | Fedora today | NixOS |
|---|---|---|
| Hardware, disk | KVM guest (i440FX + PIIX, SeaBIOS), 2 vCPUs, 1953 MiB, `/dev/vda` 35 GiB (GPT: 1 MiB BIOS boot, 1 GiB swap, 34 GiB ext4), interface `ens3` | `disk-bios.nix`; `hardware.nix` as resolver-01's |
| Network | static `104.168.59.58/25` via `104.168.59.1` on `ens3` (MAC `00:16:3c:5e:0e:78`), DNS Quad9, IPv6 auto (link-local only) | `mySystem.network.static` with these values |
| Tunnel | wg-quick `public-edge`: `10.254.45.2/32`, MTU 1420, `Table = off`, peer office-gw (`vR1UTz6+…`, endpoint `home-wan.greyrock.io:51822`, keepalive 25), allowed IPs `10.1.25.41`, `10.1.20.10`, `10.1.25.21`; `public-edge-route.service` adds each as `dev public-edge scope link src 10.254.45.2` | `wg-home.nix` (interface `wg-home`, office-gw `10.254.45.1`), with `allowedIPsAsRoutes` off. systemd-networkd adds one route per allowed IP with `PreferredSource = 10.254.45.2` and `Scope = link`. The allowed IPs are the same three plus office-gw `10.254.45.1/32` and envoy-internal `10.1.25.42/32`. `networking.hosts` maps `bao.greyrock.io` and `niks3.greyrock.io` |
| Firewall | firewalld public: 22, 80, 443, 22222 (and Fedora's `dhcpv6-client`, `mdns`); the tunnel in zone `trusted` | TCP 22, 80 and 443 open; `wg-home` a trusted interface |
| sshd | port 22222 only, post-quantum key exchange only | port 22 (22222 until 2026-12-24, while 22 passed Forgejo's SSH home), `server.nix`'s hardening |
| Caddy layer4 | `caddy-l4` container, ports 22, 80, 443 published (TCP); its HTTP servers on 8080 and 8443 inside the container; local names `public-edge-doco-cd` and `status-public-edge` | `services.caddy` with `pkgs/caddy-l4`, the same Caddyfile without the SSH route: layer4 on `:80` and `:443`; Caddy's own servers on `127.0.0.1:8080` and `:8443` (`default_bind`); only `status-public-edge.greyrock.io` is local (doco-cd goes) |
| Gatus | container, 8080 inside the container, the `config.yaml` checks (home's status page, the resolvers not answering DNS publicly, the heartbeat) | `services.gatus` with the same settings on `127.0.0.1:8081` |
| node-exporter | container, `10.254.45.2:9100` | `monitoring.nix` on 9100, plus comin on 4243; both reach k8s-01 over the trusted tunnel |
| CrowdSec, bouncer, country blocks | containers and `geo-block.timer` (chains in INPUT, FORWARD and DOCKER-USER) | `crowdsec.nix` and `geo-block.nix`, in INPUT and FORWARD (nothing runs in Docker) |

Checked on the evaluated configuration: the routes above, open ports `[22 80 443 22222]`, trusted `wg-home`, and secrets
`caddy-env`, `gatus-env`, `crowdsec-lapi` and `crowdsec-bouncer`. The generated Caddyfile was adapted with
`pkgs/caddy-l4` (`caddy adapt`). It gives layer4 servers on `:443`, `:80` and `:22`, an HTTP server on `127.0.0.1:8443`
with the `proxy_protocol` and `tls` wrappers, and the GTS issuer with EAB and the same `alternate_port`s as the
container's Caddyfile. A local run on high ports without ACME showed the same with `local_certs`: through layer4,
HTTPS for the local name reached the reverse proxy. HTTP for the local name got 400 because Caddy's redirect server
does not take the PROXY header. The container's own Caddyfile does the same in that run, and the live host also answers
400 on port 80 for `status-public-edge.greyrock.io` and 200 on 443. So certificates come over TLS-ALPN, as they do
today. No other host's system changed: `system.build.toplevel.drvPath` is the same on `main` and the branch for the
seven existing hosts.

Secrets. The host's policy `host-public-edge` already allows `kv/hosts/public-edge/*`:

| File (`/run/secrets/`) | Read by | From |
|---|---|---|
| `caddy-env` | `caddy.service` | `kv/shared/public-edge-acme` `username` (the ACME account's e-mail, also fluxer's; not a credential, and it must match the carried-over account); `kv/hosts/public-edge/google-trust-services-eab` `kid`, `hmac` (the key that account registered with; public-edge's alone) |
| `gatus-env` | `gatus.service` | `kv/cluster/gatus` `public_edge_home_heartbeat_token` (the heartbeat's two ends: Alertmanager and this Gatus); `kv/cluster/pushover` `userkey_todd` (the recipient, not a credential); `kv/cluster/pushover-gatus` `password` (the Gatus application's token, which every Gatus uses) |
| `crowdsec-lapi`, `crowdsec-bouncer` | `crowdsec.service`, `crowdsec-firewall-bouncer.service` | `kv/cluster/crowdsec` `public_edge_machine_password`, `bouncer_key_public_edge` (this host's machine and bouncer on the LAPI) |

Not read on NixOS: `kv/hosts/public-edge/gatus` (`home_heartbeat_ddns_hostname`;
`docker/public-edge/04-gatus/config/config.yaml` never used `REMOTE_DDNS_HOSTNAME`) and
`kv/ansible/public-edge/doco-cd`. The cleanup at the install handles them.

home-ops `scripts/openbao/nixos_hosts.yaml` entry, from `grep -rhoE 'secret "kv/data/[^"]+"' nixos/modules/
nixos/hosts/public-edge/`. The list here was read from the evaluated templates, because the modules build paths from
the hostname. It goes in the PR that removes `docker/public-edge`:

```yaml
public-edge:
  - cluster/crowdsec
  - cluster/gatus
  - cluster/pushover
  - cluster/pushover-gatus
  - shared/public-edge-acme
```

What the install needs (the runbook, [Install (step 28)](#install-step-28), does each):

- State, from `/var/lib/docker/volumes/` with Docker stopped:
  - `03-caddy-l4_caddy-data` (96K: `caddy/acme`, `caddy/certificates`, `instance.uuid`) goes, from its `caddy/`, to
    `/var/lib/caddy/.local/share/caddy/` (owner `caddy`). That is Caddy's data directory on NixOS (`$HOME` of
    `caddy`, `/var/lib/caddy`; the unit sets no `XDG_DATA_HOME`). It keeps the ACME account bound to the EAB key.
  - `04-gatus_gatus-config` (4.4M: `gatus.db`, `-wal`, `-shm`, not `config.yaml`) goes to `/var/lib/private/gatus/`.
  - Not carried over: `01-crowdsec_crowdsec-config` (3.0M) and `01-crowdsec_crowdsec-db` (57M), because the
    credentials come from OpenBao and the hub downloads again; `03-caddy-l4_caddy-config` (12K, autosave);
    `doco-cd_data` (114M).
- Files placed with `--extra-files`:
  - The tunnel's private key at `/var/lib/wireguard/wg-home.key` (root, 0400), from
    `kv/ansible/public-edge/wireguard-mikrotik` `private_key`. Its public key must be
    `0QSthlXxuG/55EhRmxk1kToluJ2rYeXO179tRUcriEs=`, what `wg show public-edge` prints.
  - The AppRole `role_id` and a new `secret_id` in `/var/lib/openbao-agent/approle/`.
- Public traffic stops from the moment Docker stops until Caddy runs on NixOS. Forgejo SSH, every public name and
  Alertmanager's heartbeat to this Gatus are all down during that time.
- home-ops at the install:
  - the `comin` scrape target `public-edge.internal.greyrock.io:4243`;
  - `public-edge-doco-cd.greyrock.io` goes with doco-cd;
  - office-gw's rules, per the Cleanup checklist (the `public-edge to attic on builder` difference included);
  - `nixos_hosts.yaml` gets the entry above.

#### Install (step 28)

Since 2026-12-24 this host's sshd listens on 22, and Forgejo was removed on 2026-12-28: Caddy passes no SSH home, and a
reinstall uses port 22 wherever the steps below say 22222 and skips every `forge` and `git.greyrock.io` check. The rest is as run on 2026-12-22.

[Install (step 16)](#install-step-16) with this host's values, plus what only public-edge has: every public name
passes through it, its Caddy keeps the container's ACME account and certificate, and
home-ops' `docker/public-edge` and `ansible/public-edge` go in the same step (step 11; nothing is left on Fedora once
it is installed). Every block runs from a desktop, in fish, where `nix` is installed; the agent runs them at the owner's
go with tank's key, except step 1's OpenBao block and the AppRole destroy in step 10, which the owner runs.

The outage, from the `systemctl stop` in step 3 until Caddy runs after the first boot (resolver-01's took about 6
minutes):

- Every public name (`*.greyrock.io` and `*.cadshosting.com` on envoy-external) and Forgejo SSH on port 22 are down;
  inside home, split DNS sends the same names to envoy-external directly, so they keep working there.
- Alertmanager's Watchdog cannot reach this Gatus (`https://status-public-edge.greyrock.io`), and this Gatus checks
  nothing; the resolvers' Gatus keep their own heartbeats.
- Alerts that fire meanwhile (no silences): `TargetDown` for `public-edge.internal.greyrock.io:9100` (node-exporter
  stops with Docker), and the cluster Gatus's `public-edge | ping` while the VPS reboots.
- After it: `AlertmanagerFailedToSendAlerts` and `AlertmanagerClusterFailedToSendAlerts` (critical) for integration
  `webhook`, receiver `gatus-heartbeat`: the Watchdog's pushes to this Gatus fail during the outage, and the rule's
  15-minute `rate` keeps both firing until 15 minutes after the last failed push, then they resolve by themselves. On
  2026-12-22 the last failure was at 22:13:22Z, both fired at 22:18:49Z and were resolved at 22:28:39Z.

Read 2026-12-22, before the install, as tank, changing nothing (SSH to `todd@public-edge.vps.greyrock.io` port 22222):
Fedora Linux 44 (IoT Edition); one disk, `vda` 35G (`vda1` 1M, `vda2` 1G swap, `vda3` 34G ext4); 1953 MiB, 1309 MiB
available; containers `caddy-l4`, `gatus`, `crowdsec`, `crowdsec-bouncer`, `node-exporter`, `doco-cd` and
`doco-cd-openbao-agent`; `ss -tlnp`: `docker-proxy` on 22, 80 and 443, sshd on 22222, node-exporter on
`10.254.45.2:9100`. `sudo du -sh` of the volumes: `03-caddy-l4_caddy-data` 100K, `04-gatus_gatus-config` 4.4M,
`03-caddy-l4_caddy-config` 16K, `01-crowdsec_crowdsec-config` 3.0M, `01-crowdsec_crowdsec-db` 57M, `doco-cd_data` 114M.
`03-caddy-l4_caddy-data/_data/caddy/` holds 10 files, all root, 0600: the account
`acme/dv.acme-v02.api.pki.goog-directory/users/acme@greyrock.io/` (`acme.json`, `acme.key`), the certificates of
`status-public-edge.greyrock.io` and `public-edge-doco-cd.greyrock.io` (`.crt`, `.json`, `.key` each; both `CN=` the
name, issuer `C=US, O=Google Trust Services, CN=WR1`, `notAfter=Mar 12 14:08:31 2027 GMT`), `instance.uuid` and
`last_clean.json`; the directory `caddy/` is mode 1777. The account directory is named after the e-mail address, and
`kv/shared/public-edge-acme` `username` equals it (compared by sha256), so NixOS's Caddy finds the account. The
container sets `XDG_DATA_HOME=/data`, the volume's mount point. `04-gatus_gatus-config/_data` holds `config.yaml`
(not carried), `gatus.db` (323584 bytes), `gatus.db-shm` and `gatus.db-wal` (4177712), root, 0644. `wg show public-edge`
gives public key `0QSthlXxuG/55EhRmxk1kToluJ2rYeXO179tRUcriEs=`, and `kv/ansible/public-edge/wireguard-mikrotik`
`private_key` gives the same (`wg pubkey`). `bao kv list`: `kv/hosts/public-edge/` `gatus`, `google-trust-services-eab`;
`kv/ansible/public-edge/` `doco-cd`, `wireguard-mikrotik`. Evaluated on `main` (`e2bea07`): the system is
`ygzkwr2y9zrp6gmldpp6nnv79l33rij9-nixos-system-public-edge-…`, in niks3 (narinfo 200); the `caddy` user and group are
uid and gid 239 (static, `config.ids`), its home and `services.caddy.dataDir` `/var/lib/caddy`, the unit's
`StateDirectory` `caddy`; Gatus runs with `DynamicUser` and `StateDirectory` `gatus` (so `/var/lib/private/gatus`).
nixos-anywhere copies `--extra-files` as root and `--chown <path> <uid:gid>` changes a path's owner recursively on the
target (upstream `docs/cli.md`, `docs/howtos/extra-files.md`), so the Caddy tree gets `--chown /var/lib/caddy 239:239`;
systemd would also hand a `StateDirectory` whose owner differs to the unit's user at start. Through the VPS (`curl
--resolve <name>:443:104.168.59.58`), every name on envoy-external answered: `crowdsec-lapi` 403 (the LAPI admits only
the VPSs), `flux-webhook` 404, `gatus` 200, `git` 200, `id` 200, `kromgo` 200, `plex` 401, `requests` 307 (all
`.greyrock.io`), `status.cadshosting.com` 200, `trusttracker.cadshosting.com` 200, `status-public-edge.greyrock.io` 200;
HTTP on 80 for `git.greyrock.io` 301 to HTTPS, and for `status-public-edge.greyrock.io` 400 (above). `ssh -T -p 22
git@104.168.59.58` with tank's key answered `Hi there, tank!`. Gatus: all eight endpoints `true` with 50 results each,
`home_heartbeat` at 21:55:22Z. The cluster's LAPI shows machine `public-edge` and bouncer `public_edge@10.244.0.136` with
a fresh heartbeat and pull (the `@<address>` entries are CrowdSec's per-source copies of one key; the NixOS host
reuses the machine and the key, so no registration changes).

1. Owner: note the Fedora host's `secret_id` accessors (destroyed in step 10), mint a new `secret_id` for AppRole
   `public-edge`, store both IDs in `kv/admin/approle/public-edge` (a new version), and put them in the `--extra-files`
   tree:

   ```fish
   set -x BAO_ADDR https://bao.greyrock.io
   set D $XDG_RUNTIME_DIR/public-edge-files
   set A $D/var/lib/openbao-agent/approle
   install -d -m 755 $D $D/var $D/var/lib; install -d -m 700 $D/var/lib/openbao-agent $A
   bao list -format=json auth/approle/role/public-edge/secret-id > $XDG_RUNTIME_DIR/public-edge-old-accessors.json
   bao read -field=role_id auth/approle/role/public-edge/role-id > $A/role_id
   bao write -f -field=secret_id auth/approle/role/public-edge/secret-id > $A/secret_id
   chmod 400 $A/role_id $A/secret_id
   jq -n --rawfile r $A/role_id --rawfile s $A/secret_id '{role_id: ($r | rtrimstr("\n")), secret_id: ($s | rtrimstr("\n"))}' | bao kv put -mount=kv admin/approle/public-edge - >/dev/null
   jq length $XDG_RUNTIME_DIR/public-edge-old-accessors.json; wc -c $A/role_id $A/secret_id
   ```

   The accessor count is at least 1 and neither file is empty. The functions the next steps use: `on` runs a command
   on a home host (as in step 19), `pe` on public-edge (sshd on 22222), `names` asks every public name through the
   VPS's address, whatever DNS says at home, and `forge` greets Forgejo through port 22:

   ```fish
   set O -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key
   function on --argument-names h; command ssh $O todd@$h.internal.greyrock.io $argv[2..-1]; end
   function pe; command ssh $O -p 22222 todd@public-edge.vps.greyrock.io $argv; end
   set -x KUBECONFIG ~/src/greyrock-labs/home-ops/kubeconfig
   set N (kubectl get httproute -A -o json | jq -r '.items[] | select(any((.spec.parentRefs // [])[]; .name == "envoy-external" or .name == "envoy-external-cadshosting")) | (.spec.hostnames // [])[]' | sort -u) status-public-edge.greyrock.io
   function names
       for n in $N; echo "$n "(curl -sS -o /dev/null -m 15 -w '%{http_code}' --resolve $n:443:104.168.59.58 https://$n/); end
       echo "http "(curl -sS -o /dev/null -m 15 -w '%{http_code} %{redirect_url}' --resolve git.greyrock.io:80:104.168.59.58 http://git.greyrock.io/)
   end
   function forge; command ssh -T $O -o HostKeyAlias=git.greyrock.io -o StrictHostKeyChecking=yes -p 22 git@104.168.59.58; end
   function gatus; curl -s --resolve status-public-edge.greyrock.io:443:104.168.59.58 https://status-public-edge.greyrock.io/api/v1/endpoints/statuses | jq -r '.[] | "\(.key) \(.results[-1].success) \(.results[-1].timestamp) \(.results | length)"'; end
   ```

2. Before Docker stops, record the answers to compare after the boot, and check that `main`'s system is in niks3:

   ```fish
   names | tee $XDG_RUNTIME_DIR/public-edge-names.before
   forge; gatus
   set S (nix eval --raw git+https://github.com/greyrock-labs/nix-config#nixosConfigurations.public-edge.config.system.build.toplevel.outPath)
   echo $S; curl -sS -o /dev/null -w '%{http_code}\n' https://niks3.greyrock.io/(string sub -s 12 -l 32 $S).narinfo
   ```

   The names answer as read above (a route added since adds a line; what matters is that step 7 gives the same file);
   `forge` prints `Hi there, tank!`; every Gatus endpoint `true`; the narinfo answers `200`. Do not go on otherwise.

3. Check the disk, stop Docker (every container, doco-cd included, so the state stays as copied), copy the Caddy and
   Gatus state into a tar on the desktop and to dns-02 (the second copy), and compare the checksums. The outage starts
   here. doco-cd's certificate stays behind (its name goes in step 11), and so does Gatus's `config.yaml`:

   ```fish
   echo 'lsblk -o NAME,SIZE,TYPE,FSTYPE; sudo systemctl stop docker.socket docker.service; systemctl is-active docker' | pe bash -s
   set T $XDG_RUNTIME_DIR/public-edge-state.tar
   set X 03-caddy-l4_caddy-data/_data/caddy/certificates/dv.acme-v02.api.pki.goog-directory/public-edge-doco-cd.greyrock.io
   pe sudo tar -C /var/lib/docker/volumes -cf - --exclude=$X --exclude=04-gatus_gatus-config/_data/config.yaml 03-caddy-l4_caddy-data/_data 04-gatus_gatus-config/_data > $T
   echo "cd /var/lib/docker/volumes && find 03-caddy-l4_caddy-data/_data 04-gatus_gatus-config/_data \( -path $X -o -name config.yaml \) -prune -o -type f -print0 | xargs -0 sha256sum" | pe sudo bash -s > $T.sums
   on dns-02 sudo install -m 0600 /dev/stdin /root/public-edge-state.tar < $T
   on dns-02 sudo sha256sum /root/public-edge-state.tar; sha256sum $T; count < $T.sums
   ```

   One disk, `vda`, 35G. `docker` is `inactive`. The two tar checksums match; `$T.sums` has 10 lines (Caddy's 7:
   the account's 2, `status-public-edge`'s 3, `instance.uuid`, `last_clean.json`; Gatus's 3).

4. Unpack the state into the `--extra-files` tree, place the tunnel key, and compare every file with the Fedora
   checksums:

   ```fish
   set L $D/var/lib
   install -d -m 700 $L/private $L/private/gatus $L/caddy $L/caddy/.local $L/caddy/.local/share $L/wireguard
   tar -C $L/caddy/.local/share --strip-components=2 -xf $T 03-caddy-l4_caddy-data/_data
   chmod 700 $L/caddy/.local/share/caddy
   tar -C $L/private/gatus --strip-components=2 -xf $T 04-gatus_gatus-config/_data
   op read op://Infrastructure/wireguard-public-edge/private_key | install -m 400 /dev/stdin $L/wireguard/wg-home.key
   nix shell nixpkgs#wireguard-tools -c wg pubkey < $L/wireguard/wg-home.key
   function sums; env LC_ALL=C sort -k2; end
   function localsums; env -C $L sh -c 'find caddy/.local/share/caddy private/gatus -type f -print0 | xargs -0 sha256sum' | sums; end
   diff (string replace 03-caddy-l4_caddy-data/_data caddy/.local/share < $T.sums | string replace 04-gatus_gatus-config/_data private/gatus | sums | psub) (localsums | psub); and echo state matches
   find $L/caddy -type f
   ```

   The public key is `0QSthlXxuG/55EhRmxk1kToluJ2rYeXO179tRUcriEs=`, the diff prints `state matches`, and `find`
   lists the 7 Caddy files under `caddy/.local/share/caddy/` (no `public-edge-doco-cd`). `--strip-components=2` turns
   the volume's `caddy/` into `/var/lib/caddy/.local/share/caddy/`, Caddy's data directory on NixOS (`$HOME/.local/share/caddy`).

5. Install, without the reboot (this wipes the disk). nixos-anywhere reaches Fedora's sshd on 22222 and, after the
   kexec, the installer's on 22 (`--post-kexec-ssh-port` defaults to 22); `--chown` hands the Caddy tree to `caddy`:

   ```fish
   nix run nixpkgs#nixos-anywhere -- --flake git+https://github.com/greyrock-labs/nix-config#public-edge --target-host todd@public-edge.vps.greyrock.io --ssh-port 22222 -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key --phases kexec,disko,install --extra-files $D --chown /var/lib/caddy 239:239 --ssh-option ControlMaster=no --ssh-option ControlPath=none --ssh-option IdentityAgent=none --ssh-option IdentitiesOnly=yes
   ```

   It ends `installation finished!` with `ygzkwr2y…-nixos-system-public-edge` (or the system of a later `main`) from
   niks3. The kexec installer keeps `104.168.59.58` (static, written back). If it runs out of memory, run it again with
   `--no-disko-deps`; if the VPS does not answer after the kexec, RackNerd's VNC console shows the installer.

6. Check the placed files in the installer, then boot the system. The installer answers on port 22 with the Fedora
   host's key (Installing, above), which `known_hosts` has under `[public-edge.vps.greyrock.io]:22222`. `-p 22` is needed:
   the owner's `~/.ssh/config` sets port 22222 for this host, and without it the installer refuses the connection:

   ```fish
   function inst; command ssh $O -p 22 -o "HostKeyAlias=[public-edge.vps.greyrock.io]:22222" -o StrictHostKeyChecking=yes root@public-edge.vps.greyrock.io $argv; end
   echo 'ls -ld /mnt /mnt/var/lib/private /mnt/var/lib/private/gatus /mnt/var/lib/wireguard /mnt/var/lib/openbao-agent/approle /mnt/var/lib/caddy/.local/share/caddy; ls -l /mnt/var/lib/wireguard /mnt/var/lib/openbao-agent/approle; find /mnt/var/lib/caddy \( ! -uid 239 -o ! -gid 239 \) -print | wc -l' | inst bash -s
   echo 'cd /mnt/var/lib && find caddy/.local/share/caddy private/gatus -type f -print0 | xargs -0 sha256sum' | inst bash -s | sums | diff - (localsums | psub); and echo state matches
   inst 'umount -R /mnt; reboot'
   ```

   `/mnt` is `drwxr-xr-x`; `private`, `private/gatus`, `wireguard`, the AppRole directory and the Caddy data
   directory `drwx------` (the last owned by 239, the others root); the key and both AppRole files `-r-------- root
   root`; `0` paths under `/var/lib/caddy` not owned by 239:239; the last line prints `state matches`.

7. After the first boot (the host key is new), check the host, then every public name, Forgejo SSH, the carried-over
   certificate, Gatus and the heartbeat:

   ```fish
   ssh-keygen -R '[public-edge.vps.greyrock.io]:22222'
   echo 'systemctl --failed --no-legend; systemctl is-active systemd-networkd openbao-agent-host caddy gatus crowdsec crowdsec-firewall-bouncer prometheus-node-exporter comin; systemctl show -p Result wg-home-endpoint; sudo wg show wg-home latest-handshakes; ip route show dev wg-home; sudo ls /run/secrets; sudo ss -tlnp | grep -E ":(22|80|443|8080|8081|8443|22222|9100|4243) "; sudo ipset list countries-blocked | head -8; sudo cscli metrics show acquisition; sudo cscli scenarios list | grep gafam; free -m' | pe bash -s
   names > $XDG_RUNTIME_DIR/public-edge-names.after; diff $XDG_RUNTIME_DIR/public-edge-names.{before,after}; and echo names unchanged
   forge
   curl -sv -o /dev/null --resolve status-public-edge.greyrock.io:443:104.168.59.58 https://status-public-edge.greyrock.io/ 2>&1 | grep -E 'SSL connection using|subject:|issuer:|expire date:'
   gatus
   kubectl -n crowdsec exec deploy/crowdsec-lapi -c crowdsec-lapi -- cscli machines list -o json | jq -r '.[] | select(.machineId == "public-edge") | "\(.machineId) \(.last_heartbeat)"'
   kubectl -n crowdsec exec deploy/crowdsec-lapi -c crowdsec-lapi -- cscli bouncers list -o json | jq -r '.[] | select(.name | startswith("public_edge")) | "\(.name) \(.last_pull)"'
   ```

   Expected: no failed units; every unit `active`; `wg-home-endpoint` `Result=success` and a handshake within two
   minutes; the five routes `10.1.20.10`, `10.1.25.21`, `10.1.25.41`, `10.1.25.42` and `10.254.45.1` on `wg-home`,
   each `scope link src 10.254.45.2`; `/run/secrets` holds `caddy-env`, `crowdsec-bouncer`, `crowdsec-lapi` and
   `gatus-env` (the AppRole login from `10.254.45.2` works); Caddy on `*:22`, `*:80`, `*:443`, `127.0.0.1:8080` and
   `:8443`, Gatus on `127.0.0.1:8081`, sshd on 22222, node-exporter and comin on 9100 and 4243; networks in
   `countries-blocked` (2 minutes after boot); lines read for the sshd journal source and `custom/gafam-asn` listed.
   `names unchanged` (each name answers through the VPS as before: Envoy accepts PROXY v2 only from `10.254.45.2`, so
   this also proves the tunnel's source address); `forge` prints `Hi there, tank!`; the certificate is TLS 1.3 with
   `X25519MLKEM768`, subject `CN=status-public-edge.greyrock.io`, issuer `C=US; O=Google Trust Services; CN=WR1`,
   expire date `Mar 12 14:08:31 2027 GMT` (the carried-over one; a later date means Caddy issued a new one, which works
   but shows the data directory was not found: check `/var/lib/caddy/.local/share/caddy` before step 8 deletes the
   copies). Gatus: every endpoint `true` with the carried-over history (50 results each), and `home_heartbeat`'s
   timestamp after the boot (the Watchdog pushes about every 4 minutes; wait 5 and ask again). On the LAPI, machine `public-edge` has a heartbeat and a `public_edge@…` bouncer a pull after the boot. If Caddy did
   not start, `sudo journalctl -b -u caddy` names the cause (a `permission denied` under `.local/share/caddy` is the
   ownership: `sudo chown -R caddy:caddy /var/lib/caddy` and restart it).

8. Remove the copies once every check passed:

   ```fish
   on dns-02 sudo rm -v /root/public-edge-state.tar
   rm -r $D $T $T.sums $XDG_RUNTIME_DIR/public-edge-names.{before,after}
   ```

   `$XDG_RUNTIME_DIR/public-edge-old-accessors.json` stays for step 10.

9. comin and Prometheus: `pe comin status` shows `main` deployed. The agent merges the home-ops pull request that adds
   `public-edge.internal.greyrock.io:4243` to the `comin` scrape config
   (`kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/comin.yaml`), then checks Prometheus: `up` is
   1 for `public-edge.internal.greyrock.io:9100` and `:4243`, and `comin_deployment_info` for the host shows `main`.

10. Cleanup ([Cleanup checklist](#cleanup-checklist-every-host); the list under public-edge in Status). The NixOS host
    reads `kv/hosts/public-edge/google-trust-services-eab`, `kv/shared/public-edge-acme`, `kv/cluster/gatus`,
    `kv/cluster/pushover`, `kv/cluster/pushover-gatus` and `kv/cluster/crowdsec` (the templates in
    `nixos/modules/public-edge.nix` and `nixos/modules/crowdsec.nix`), plus the tunnel key
    `kv/ansible/public-edge/wireguard-mikrotik`; every one stays (`kv/shared/public-edge-acme` is also fluxer's).
    Fedora read, besides those, `kv/hosts/public-edge/gatus` (`home_heartbeat_ddns_hostname`, never used by the Gatus
    configuration) and, from the playbook, `kv/ansible/public-edge/doco-cd`. Neither is a credential issued elsewhere
    (doco-cd's API and webhook secrets were made for it), so nothing is revoked first. Only home-ops
    `docker/public-edge/.doco-cd.yaml` and `ansible/public-edge/playbook.yaml` name them (`git grep` of both
    repositories), and nothing runs those once Docker is gone. The agent soft-deletes both with its own token:

    ```fish
    for p in hosts/public-edge/gatus ansible/public-edge/doco-cd; bao kv delete kv/$p; end
    ```

    It proves that safe: `echo 'sudo systemctl restart openbao-agent-host; sleep 5; sudo journalctl -u openbao-agent-host --since -1min --no-pager | grep -E "authentication successful|error|denied"; systemctl --failed --no-legend; ls /run/secrets' | pe bash -s`
    shows `authentication successful` and no error, no failed units and the four files; `names`, `forge` and `gatus`
    answer as in step 7. Nobody hard-deletes by hand: the purge CronJob removes the metadata after 30 days (home-ops
    side, above). The owner destroys the Fedora host's `secret_id`:

    ```fish
    for a in (jq -r '.[]' $XDG_RUNTIME_DIR/public-edge-old-accessors.json); bao write auth/approle/role/public-edge/secret-id-accessor/destroy secret_id_accessor=$a; end
    bao list auth/approle/role/public-edge/secret-id
    rm $XDG_RUNTIME_DIR/public-edge-old-accessors.json
    ```

    One accessor is left, the NixOS host's; after `pe sudo systemctl restart openbao-agent-host` the agent logs
    `authentication successful`. office-gw (over SSH as tank, `admin@office-gw.internal.greyrock.io`), `/ip firewall
    filter print stats where comment~"public"` read before step 3 and again now, and `nat` (none on 2026-12-22): read
    2026-12-22, `wireguard public edge` (22 packets), `public edge: public-edge to envoy-external` (895211), `public
    edge: public-edge doco-cd to NAS OpenBao` (65205), `public edge: public-edge to niks3 on envoy-internal` (1) and
    `public edge: drop everything else` (73675). All five stay: the tunnel, the public traffic, the NixOS agent's logins
    to OpenBao (`10.1.25.21`; its counter rises after the boot), comin's downloads from niks3 (it rises when comin
    fetches a closure) and the drop. `docs/network/tools/gen_office_gw.py` also has `public edge: public-edge to attic
    on builder` (`10.1.20.27:8080`), which office-gw does not (`print count-only where comment~"attic"`: 0) and nothing
    else in home-ops names (no attic, no `10.1.20.27`; `git grep`): the generator line goes in step 11, so generator and
    router agree. No webhook can reach the old doco-cd: the NixOS host runs none, and `public-edge-doco-cd.greyrock.io`
    goes in step 11; the owner removes any home-ops repository webhook that points at that name (tank cannot list hooks).
    CrowdSec: the machine `public-edge` and the bouncer key are reused (step 7), so no registration goes.

11. home-ops, agent, one pull request once steps 7 to 10 passed (before it, over SSH, the host shows NixOS, no
    `docker`, `dockerd`, `containerd` or `podman` binary and no `/var/opt/doco-cd` or `/var/lib/docker`, so removing
    the stack deletes nothing live):
    - remove `docker/public-edge` and `ansible/public-edge`, and add public-edge's entry to
      `scripts/openbao/nixos_hosts.yaml` (the list under [public-edge](#public-edge)); `scripts/openbao/host_policies.py
      --check` passes and `host-public-edge.hcl` differs only in its header comment (read 2026-12-22, it grants
      `kv/data/hosts/public-edge/*` and the entry's five paths, no more). If the generated file changes otherwise, the
      owner reapplies it (`scripts/openbao/apply.py policies`);
    - remove `public-edge-doco-cd.greyrock.io` from `kubernetes/apps/network/external-dns/cloudflare/public-edge-dnsendpoint.yaml`
      (external-dns then deletes the Cloudflare record; `dig +short @aida.ns.cloudflare.com public-edge-doco-cd.greyrock.io`
      answers nothing after the merge);
    - remove `172.18.0.1/32` (public-edge's Docker bridge gateway, the containerised agent's source) from
      `kubernetes/apps/crowdsec/crowdsec/app/securitypolicy.yaml` and its comment: the NixOS agent and bouncer both arrive
      as `104.168.59.58`, and `cscli machines list` shows a fresh heartbeat for `public-edge` after the merge;
    - remove the `public-edge to attic on builder` line from `docs/network/tools/gen_office_gw.py` (step 10);
    - move what `ansible/public-edge/README.md` keeps true (the EAB key's `gcloud publicca external-account-keys create`
      command) to `docs/network/public-edge.md`, and update every doc naming `docker/public-edge`, `ansible/public-edge`,
      the containers or `172.18.0.1` (`docs/network/public-edge.md`, `docs/{README,operations,overview,runbooks}.md`,
      `docs/monitoring/{README,alerting}.md`, `scripts/openbao/README.md`); `git grep -n 'docker/public-edge\|ansible/public-edge'`
      then finds nothing.

    After the merge, `pe sudo systemctl restart openbao-agent-host` logs `authentication successful` and no `denied`,
    and the four `/run/secrets` files are present.

#### fluxer

`nixos/hosts/fluxer/` and `nixos/modules/fluxer/` (trait `fluxer`), step 29, 2026-12-22. Written from home-ops
`ansible/fluxer/` (playbook, `public.nmconnection`, `wg-home.conf.j2`, the `fluxer-backup-sweep` script and units,
`geo-block.service.j2`) and `docker/fluxer/` (`01-crowdsec` to `05-exporters`, `.doco-cd.yaml`, the README). Facts were
read on the Fedora host over SSH as tank (port 22) without changing anything: `hostnamectl`, `ip -br link`, `ip -br a`,
`ip route`, `resolvectl dns`, `lsblk`, `sudo sfdisk -d /dev/vda`, `/proc/cmdline`, `free -m`, `nproc`, `sudo sshd -T`,
`sudo firewall-cmd --list-all-zones`, `sudo ss -tulnp`, `sudo docker ps`, `docker volume ls` and `du`, `docker inspect
fluxer` (user, mounts, environment names only, health check), `ss -tulnp` in the Fluxer container's network namespace
(`nsenter`), `sudo wg show wg-home`, `/etc/wireguard/wg-home.conf` without its key, `sysctl net.core.rmem_max`,
`journalctl -u fluxer-backup-sweep`, `docker logs fluxer` (the e-mail worker lines). The image's digest is the one
ghcr.io answers for its tag (`docker-content-digest` of the manifest request, an OCI index). CrowdSec, the country
blocks (the same seven countries as the playbook), comin and node-exporter are the modules the other VPSs use; CrowdSec's
machine is `fluxer` and its bouncer key `bouncer_key_fluxer`, as in the containers.

| Part | Fedora today | NixOS |
|---|---|---|
| Hardware, disk | KVM guest (i440FX + PIIX), 4 vCPUs, 3901 MiB, `/dev/vda` 60 GiB (MBR: 58 GiB ext4, 2 GiB swap not in use), interface `ens3` | `disk-bios.nix` (GPT; the MBR does not carry over); `hardware.nix` as public-edge's |
| Network | static `192.3.55.67/25` via `192.3.55.1` on `ens3` (MAC `00:16:3c:d1:35:f6`), DNS Quad9, IPv6 auto (link-local only) | `mySystem.network.static` with these values |
| Tunnel | wg-quick `wg-home`: `10.254.46.2/32`, MTU 1420, peer office-gw (`7II+pDSP…`, endpoint `home-wan.greyrock.io:51833`, keepalive 25), allowed IPs `10.254.46.1`, `10.1.20.10`, `10.1.25.21`, each a route `dev wg-home` | `wg-home.nix` with the same values; allowed IPs the same plus niks3 `10.1.25.42/32`, each a route (no `Table = off` here). `networking.hosts` maps `bao.greyrock.io` and `niks3.greyrock.io` |
| Firewall | firewalld public: ssh, 80, 443, 443/udp, 7881, 7882/udp (and Fedora's `dhcpv6-client`, `mdns`); zone `wg-home`: node-exporter (9100) from k8s-01 only | TCP 22, 80, 443, 7881 and UDP 443, 7882 open; on `wg-home` 9100 and comin's 4243 from k8s-01 only (`monitoring.nix`); `wg-home` is not trusted |
| sshd | port 22 (`sshd -T`), post-quantum key exchange only | port 22 (`ssh.nix`), `server.nix`'s hardening |
| Caddy | container, 80, 443 and 443/udp published; `fluxer.cadshosting.com` to `fluxer:8080` with the static `/terms`, `/privacy`, `/guidelines` and `/legal/*`; `fluxer-doco-cd.greyrock.io` to doco-cd; access log `/var/log/caddy/access.log` (10 MiB, 5 kept) | `services.caddy` (nixpkgs' Caddy) with the same site block, upstream `127.0.0.1:8080`, the pages from `nixos/modules/fluxer/site/` (copied from `docker/fluxer/02-caddy/site/`; `03-fluxer/branding/` was mounted nowhere and is not copied); doco-cd's name goes; new entries in Caddy's logs have `REDACTED` for the secrets in Fluxer's URLs (`?token=`, and the paths of password resets, login handoffs and webhooks) in the request URI, `Referer` and `Location`; the access log in the same place, mode 0640 so the `caddy` group (CrowdSec) reads it |
| Fluxer | container `ghcr.io/fluxerapp/fluxer:2026.1221.184102` (digest `sha256:169505f5…`), user 65532, on bridge `fluxer` (`192.168.250.0/29`) with Caddy, trusting that subnet's forwarded addresses; 7881/tcp and 7882/udp published; volume `fluxer-data` at `/var/lib/fluxer`; stop grace 130 s; health check `fluxerd health` | `virtualisation.oci-containers` (podman), the same image and environment, on the host's network: in its namespace only fluxerd's 8080 and LiveKit's 7881 and 7882 listen beyond loopback (the rest on 127.0.0.1, ports 14222 to 18094), so no NAT, and the INPUT chain's country blocks and CrowdSec bans cover voice too. `FLUXER_EDGE_TRUSTED_PROXIES` is `127.0.0.1/32` (Caddy); 8080 is closed in the firewall. Data at `/var/lib/fluxer` (65532, 0700); `--stop-timeout=130`, unit stop timeout 150 s |
| `net.core.rmem_max` | 5000000 (LiveKit) | the same (`boot.kernel.sysctl`) |
| Backup | Fluxer's daily 09:00 UTC backup into `backups/`; `fluxer-backup-sweep` (path unit plus hourly timer) encrypts each archive with age, uploads it to R2 `bonk-squad-fluxer` and pushes the cadshosting Gatus heartbeat; uploads on 20, 21 (twice) and 22 December | the same sweep, path unit and timer (`nixos/modules/fluxer/`), watching `/var/lib/fluxer/backups` |
| Mail | Cloudflare Email Sending, `smtp.mx.cloudflare.net:465`, as `noreply@cadshosting.com`; Fluxer's e-mail worker lane runs | the same environment |
| node-exporter | container, `10.254.46.2:9100` | `monitoring.nix` on 9100, plus comin on 4243; both reach k8s-01 over the tunnel |
| CrowdSec, bouncer, country blocks | containers (agent: sshd journal and `/var/log/caddy/*.log`, collections `linux`, `sshd`, `iptables`, `caddy`, `custom/gafam-asn`; bouncer chains INPUT, FORWARD, DOCKER-USER) and `geo-block.timer` | `crowdsec.nix` plus the `caddy` collection, the Caddy log acquisition, group `caddy` and `/var/log/caddy` read-only; bouncer in INPUT and FORWARD; `geo-block.nix` |

The R2 backup and the mail stay: the sweep uploaded every day it ran (`journalctl`), it is the only copy of Fluxer's data
off the host, and Fluxer is set to deliver mail over SMTP (account e-mails), with its e-mail worker running.

Checked on the evaluated configuration: open ports TCP `[22 80 443 7881]` and UDP `[443 7882]`, trusted only `lo`, sshd
on `[22]`, the tunnel's allowed IPs `10.1.20.10/32`, `10.254.46.1/32`, `10.1.25.21/32`, `10.1.25.42/32` with
`allowedIPsAsRoutes` true, the scrape rules for 9100 and 4243 from `10.1.20.10` on `wg-home`, the country-block rule,
GRUB on `/dev/vda`, podman as the backend, the container unit's `TimeoutStopSec` 150, the CrowdSec acquisitions and
collections, and secrets `caddy-env`, `crowdsec-bouncer`, `crowdsec-lapi`, `fluxer-backup-heartbeat`,
`fluxer-backup-rclone`, `fluxer-env`. The generated Caddyfile was adapted with the host's Caddy (`caddy adapt`, test
values for the environment): one server on `:443` for `fluxer.cadshosting.com`, the GTS issuer with EAB, and the access
log writer `/var/log/caddy/access.log` with mode `0640`, 10 MB, 5 kept. No other host's system changed:
`system.build.toplevel.drvPath` is the same on `main` and the branch for the eight existing hosts. The Renovate
manager's pattern, run with Python's `re` on `nixos/modules/fluxer/default.nix`, gives depName
`ghcr.io/fluxerapp/fluxer`, currentValue `2026.1221.184102` and the digest.

Secrets. The host's policy `host-fluxer` allows `kv/hosts/fluxer/*`, `kv/cluster/crowdsec`,
`kv/shared/public-edge-acme` and `kv/cluster/gatus-fluxer-backup-heartbeat` (granted in step 1 of the
[install](#install-step-30)):

| File (`/run/secrets/`) | Read by | From |
|---|---|---|
| `caddy-env` | `caddy.service` | `kv/shared/public-edge-acme` `username` (the ACME account's e-mail, also public-edge's; not a credential); `kv/hosts/fluxer/google-trust-services-eab` `kid`, `hmac` (the key fluxer's account registered with) |
| `fluxer-env` | `podman-fluxer.service` | `kv/hosts/fluxer/smtp2go` `password`: Fluxer's own SMTP2GO user `cadshosting-fluxer` (issued and revoked in SMTP2GO, Sending > SMTP Users), for sending mail as `noreply@cadshosting.com` |
| `fluxer-backup-rclone` | `fluxer-backup-sweep.service` | `kv/hosts/fluxer/backblaze-b2-backups` `endpoint`, `region`, `access_key_id`, `secret_access_key`: the B2 key `bonk-squad-fluxer`, recorded below |
| `fluxer-backup-heartbeat` | `fluxer-backup-sweep.service` | `kv/cluster/gatus-fluxer-backup-heartbeat` `token` (the heartbeat's two ends: this sweep and the cluster's gatus-cadshosting, as with Ansible) |
| `crowdsec-lapi`, `crowdsec-bouncer` | `crowdsec.service`, `crowdsec-firewall-bouncer.service` | `kv/cluster/crowdsec` `fluxer_machine_password`, `bouncer_key_fluxer` |

The B2 key's record, also in the path's custom metadata:

- **Name at the issuer:** `bonk-squad-fluxer`, limited to the bucket of that name and without `deleteFiles`.
- **Issuer:** Backblaze, B2 application keys.
- **Stored at:** `kv/hosts/fluxer/backblaze-b2-backups#access_key_id`, `#secret_access_key` (and `#endpoint` and `#region`, not
  credentials).
- **Used by:** fluxer's `fluxer-backup-sweep`.

home-ops `scripts/openbao/nixos_hosts.yaml` entry, from `grep -rhoE 'secret "kv/data/[^"]+"' nixos/modules/
nixos/hosts/fluxer/` read against the evaluated templates (the modules build paths from the hostname), added in
home-ops #1900:

```yaml
fluxer:
  - cluster/crowdsec
  - cluster/gatus-fluxer-backup-heartbeat
  - shared/public-edge-acme
```

What the install needed (the runbook, [Install (step 30)](#install-step-30), did each on 2026-12-23):

- State, from `/var/lib/docker/volumes/` with Docker stopped:
  - `fluxer-data` (76M: `postgres`, `objects`, `secrets.env`, `meilisearch`, `nats`, `valkey`, `VERSION` and the rest;
    owner 65532, mode 0700) goes to `/var/lib/fluxer/` with its owner and modes. A Fluxer backup was taken first and
    checked in R2.
  - `02-caddy_caddy-data` (96K: `caddy/acme`, `caddy/certificates`, `instance.uuid`) goes, from its `caddy/`, to
    `/var/lib/caddy/.local/share/caddy/` (owner `caddy`). It keeps the ACME account bound to the EAB key.
  - Not carried over: `01-crowdsec_crowdsec-config` (3.4M) and `01-crowdsec_crowdsec-db` (58M), because the
    credentials come from OpenBao and the hub downloads again; `02-caddy_caddy-config` (12K, autosave);
    `doco-cd_data` (92M); the Caddy access logs.
- Files placed with `--extra-files`:
  - The tunnel's private key at `/var/lib/wireguard/wg-home.key` (root, 0400), from `kv/ansible/fluxer/wireguard-mikrotik`
    `private_key`. Its public key must be `i2kWJLlYiUyexz1WqSMR3HmBsteOCVaJUVkZ7bCDDUs=`, what `wg show wg-home` prints.
  - The AppRole `role_id` and a new `secret_id` in `/var/lib/openbao-agent/approle/`.
- The heartbeat path in the policy `host-fluxer`, and the R2 token at `kv/hosts/fluxer/cloudflare-r2-backups` (above),
  before the first boot.
- podman pulled the Fluxer image from ghcr.io at the first start. Fluxer was down from the moment Docker stopped until it
  answered on NixOS, about 4 minutes.
- home-ops (#1909 the scrape target, #1900 the rest):
  - the `comin` scrape target `fluxer.internal.greyrock.io:4243`;
  - `fluxer-doco-cd.greyrock.io` went with doco-cd;
  - office-gw's rules, per the Cleanup checklist (`fluxer doco-cd to NAS OpenBao` carries the NixOS agent's logins);
  - `nixos_hosts.yaml` got the entry above.

#### Install (step 30)

[Install (step 28)](#install-step-28) with this host's values, plus what only fluxer has: Fluxer's data, a backup proven
in R2 before Docker stops, sshd on port 22 (Fedora, the installer and NixOS alike), a policy that must be widened first
(step 1) and an R2 token that changes its path (step 2). home-ops' `docker/fluxer` and `ansible/fluxer` go in the same
step (step 12). Every block runs from a desktop, in fish, where `nix` is installed; the agent runs them at the owner's
go with tank's key, except the blocks marked "Owner". Run on 2026-12-23; the results are in Status. The agent ran step 4's
restore check too: its own OpenBao login reads the age key.

The outage, from the `systemctl stop` in step 5 until Fluxer is healthy after the first boot:

- `fluxer.cadshosting.com` is down: web, API, voice and the legal pages. Nothing at home depends on it. public-edge's
  outage took 4 min 15 s; here podman also pulls the Fluxer image (821 MB compressed, 3.23 GB unpacked) at the first start.
- Alerts that fire meanwhile (no silences): gatus-cadshosting's `fluxer.cadshosting.com` and `fluxer.cadshosting.com
  api` (Pushover after 3 failures, one a minute; resolved after 2 successes), `TargetDown` for
  `fluxer.internal.greyrock.io:9100`, and the cluster Gatus's `fluxer | ping` while the VPS reboots. `fluxer backup`
  stays green: its limit is 25 hours without a push.

Read 2026-12-23, before the install, as tank, changing nothing (SSH to `todd@fluxer.vps.greyrock.io` port 22): Fedora
Linux 44 (IoT Edition), kernel 7.2.13; one disk, `vda` 60G (`vda1` 58G ext4, `vda2` 2G swap); 3901 MiB, 2672 MiB
available; `kexec_load_disabled` 0; containers `fluxer` (`2026.1221.184102`, healthy), `caddy`, `crowdsec`,
`crowdsec-bouncer`, `node-exporter`, `doco-cd` and `doco-cd-openbao-agent`. `sudo du -sh` of the volumes: `fluxer-data`
75M, `02-caddy_caddy-data` 96K, `02-caddy_caddy-config` 12K, `01-crowdsec_crowdsec-config` 3.4M,
`01-crowdsec_crowdsec-db` 58M, `doco-cd_data` 92M. `fluxer-data/_data` (mode 0700) holds 1393 files and 97 directories,
every one owned 65532:65532, with no symbolic link, hard link, socket or pipe; the modes are not uniform (files 0600,
0640, 0644 and 0660; directories 0700, 0755, 0770 and, under `objects`, 2770), so step 6 unpacks with `tar -p` (without
it, GNU tar run as a user made 2770 into 750 and 660 into 640 in a test). `backups/` is empty: the sweep deletes what it
uploaded. `02-caddy_caddy-data/_data/caddy/` holds 10 files, all root, 0600: the account
`acme/dv.acme-v02.api.pki.goog-directory/users/acme@greyrock.io/` (`acme.json`, `acme.key`), the certificates of
`fluxer.cadshosting.com` and `fluxer-doco-cd.greyrock.io` (`.crt`, `.json`, `.key` each; issuer `C=US, O=Google Trust
Services, CN=WR1`, `notAfter=Mar 15 14:51:38 2027 GMT`), `instance.uuid` and `last_clean.json`; `caddy/` is mode 1777.
The account directory's name equals `kv/shared/public-edge-acme` `username` (sha256), and the container sets
`XDG_DATA_HOME=/data`. `wg show wg-home` gives public key `i2kWJLlYiUyexz1WqSMR3HmBsteOCVaJUVkZ7bCDDUs=`, and
`kv/ansible/fluxer/wireguard-mikrotik` `private_key` gives the same (`wg pubkey`). `bao kv list`: `kv/hosts/fluxer/`
`cloudflare-email`, `google-trust-services-eab`; `kv/ansible/fluxer/` `cloudflare-r2-fluxer-backups` (`endpoint`,
`access_key_id`, `secret_access_key`), `doco-cd`, `wireguard-mikrotik`.

The sweep: `journalctl -u fluxer-backup-sweep` shows an upload at 09:00 UTC every day from 16 to 23 December, and `rclone
lsl` in R2 has the last one, `fluxer-fluxer.cadshosting.com-20261223-090000.tar.zst.age` (7712919 bytes; a full backup is
about 7.7 MB, a pre-upgrade one about 40 KB). Public checks: `/_health` and `/api/v1/_health` 200 `OK`, `/terms` 200,
HTTP 308 to HTTPS; the certificate is the one above, TLS 1.3 with `X25519MLKEM768`; 7881/tcp accepts, 8080 is refused,
7882/udp gives no answer to a STUN request (LiveKit answers only a known session), so step 9 checks voice on the host
and with a real call. gatus-cadshosting: all four endpoints `true`, `fluxer backup` pushed at 09:00:02Z. CrowdSec read
`file:/var/log/caddy/access.log` and the sshd journal. The LAPI shows machine `fluxer` and bouncer
`fluxer@10.244.0.136` fresh. Prometheus: `up` 1 for `fluxer.internal.greyrock.io:9100`.

Evaluated on `main` (`601e23d`, `scripts/nix-in-container.sh`): the system is
`qd5py4ydr0jh182w09nsr9gmr4k5swyy-nixos-system-fluxer-…`, in niks3 (narinfo 200); `caddy` is uid and gid 239 with home and
`services.caddy.dataDir` `/var/lib/caddy`; the container's unit is `podman-fluxer.service`; open ports TCP 22, 80, 443,
7881 and UDP 443, 7882. nixos-anywhere copies `--extra-files` with `tar -cpf-` and unpacks as root with
`--no-same-owner`, which keeps the modes, then runs `chown -R` for each `--chown` (its script), so the Fluxer tree gets
`--chown /var/lib/fluxer 65532:65532` and the Caddy tree `--chown /var/lib/caddy 239:239`.

1. The host's policy, before anything else. `host-fluxer` grants `kv/hosts/fluxer/*`, `kv/cluster/crowdsec` and
   `kv/shared/public-edge-acme`, but not `kv/cluster/gatus-fluxer-backup-heartbeat`, which only Ansible read so far (home-ops
   `scripts/openbao/policies/host-fluxer.hcl`). The NixOS agent exits when a template cannot be read
   (`exit_on_retry_failure`), so without the grant it would restart in a loop. `host_policies.py` refuses a host that is
   in both `docker/fluxer/.doco-cd.yaml` and `nixos_hosts.yaml`, so the grant comes from step 12's pull request: the
   agent opens it now, from branch `fluxer-nixos`, and does not merge it before step 12 (merging it makes doco-cd delete
   the running stacks). `git diff origin/main -- scripts/openbao/policies/` there shows, in `host-fluxer.hcl`, the header
   comment and the one added path, and no other policy. It only adds a grant, so the Fedora host is not affected. Owner:

   ```fish
   git -C ~/src/greyrock-labs/home-ops fetch origin fluxer-nixos
   git -C ~/src/greyrock-labs/home-ops worktree add --detach $XDG_RUNTIME_DIR/home-ops-fluxer FETCH_HEAD
   $XDG_RUNTIME_DIR/home-ops-fluxer/scripts/openbao/apply.py plan policies
   $XDG_RUNTIME_DIR/home-ops-fluxer/scripts/openbao/apply.py policies
   git -C ~/src/greyrock-labs/home-ops worktree remove $XDG_RUNTIME_DIR/home-ops-fluxer
   ```

   The plan shows one change, `host-fluxer` with the heartbeat path; the second run ends `policies: applied`. Until step
   12 merges, do not apply policies from home-ops `main`: that would take the grant away again.

2. Owner: move the R2 token to the path the NixOS host may read, with its metadata. It is the token the sweep uses today
   (the owner's decision, 2026-12-23: no new token), for the same host and purpose. The prompt asks for the token's name
   as the Cloudflare dashboard shows it (R2, Manage API tokens: the one for `bonk-squad-fluxer`), which nothing records yet:

   ```fish
   set -x BAO_ADDR https://bao.greyrock.io
   read -P 'Name of the bonk-squad-fluxer token in the Cloudflare dashboard: ' R2NAME
   bao kv get -format=json kv/ansible/fluxer/cloudflare-r2-fluxer-backups | jq '.data.data | {endpoint, access_key_id, secret_access_key}' | bao kv put -mount=kv hosts/fluxer/cloudflare-r2-backups - >/dev/null
   bao kv metadata put -mount=kv -custom-metadata="issuer=Cloudflare, R2 API tokens (dashboard)" -custom-metadata="name=$R2NAME" -custom-metadata="used_by=fluxer: fluxer-backup-sweep" hosts/fluxer/cloudflare-r2-backups
   for p in ansible/fluxer/cloudflare-r2-fluxer-backups hosts/fluxer/cloudflare-r2-backups; bao kv get -format=json kv/$p | jq -cS '.data.data | {endpoint, access_key_id, secret_access_key}' | sha256sum; end
   bao kv metadata get -format=json kv/hosts/fluxer/cloudflare-r2-backups | jq .data.custom_metadata
   ```

   The two checksums are equal and the metadata has all three fields. The agent writes the name into the token's record
   above. The old path stays until step 11, because the Fedora sweep's configuration came from it.

3. Owner: note the Fedora host's `secret_id` accessors (destroyed in step 11), mint a new `secret_id` for AppRole
   `fluxer`, store both IDs in `kv/admin/approle/fluxer` (a new version), and put them in the `--extra-files` tree:

   ```fish
   set -x BAO_ADDR https://bao.greyrock.io
   set D $XDG_RUNTIME_DIR/fluxer-files
   set A $D/var/lib/openbao-agent/approle
   install -d -m 755 $D $D/var $D/var/lib; install -d -m 700 $D/var/lib/openbao-agent $A
   bao list -format=json auth/approle/role/fluxer/secret-id > $XDG_RUNTIME_DIR/fluxer-old-accessors.json
   bao read -field=role_id auth/approle/role/fluxer/role-id > $A/role_id
   bao write -f -field=secret_id auth/approle/role/fluxer/secret-id > $A/secret_id
   chmod 400 $A/role_id $A/secret_id
   jq -n --rawfile r $A/role_id --rawfile s $A/secret_id '{role_id: ($r | rtrimstr("\n")), secret_id: ($s | rtrimstr("\n"))}' | bao kv put -mount=kv admin/approle/fluxer - >/dev/null
   jq length $XDG_RUNTIME_DIR/fluxer-old-accessors.json; wc -c $A/role_id $A/secret_id
   ```

   The accessor count is at least 1 and neither file is empty. The functions the next steps use: `on` runs a command on a
   home host, `fx` on fluxer, `web` asks Fluxer from outside, `gatus` asks gatus-cadshosting:

   ```fish
   set D $XDG_RUNTIME_DIR/fluxer-files
   set O -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key
   function on --argument-names h; command ssh $O todd@$h.internal.greyrock.io $argv[2..-1]; end
   function fx; command ssh $O -p 22 todd@fluxer.vps.greyrock.io $argv; end
   set -x KUBECONFIG ~/src/greyrock-labs/home-ops/kubeconfig
   function web
       for u in _health api/v1/_health terms privacy guidelines legal/terms.html; echo "$u "(curl -sS -o /dev/null -m 15 -w '%{http_code}' https://fluxer.cadshosting.com/$u); end
       echo "http "(curl -sS -o /dev/null -m 15 -w '%{http_code} %{redirect_url}' http://fluxer.cadshosting.com/)
   end
   function gatus; curl -s https://status.cadshosting.com/api/v1/endpoints/statuses | jq -r '.[] | "\(.key) \(.results[-1].success) \(.results[-1].timestamp)"'; end
   ```

4. Before Docker stops: record the answers, check that `main`'s system is in niks3 and that Fedora runs the image this
   flake pins (data written by a newer Fluxer must not meet an older one; if they differ, bring the flake's image to
   Fedora's first), then take a backup. doco-cd is stopped first, so nothing redeploys Fluxer from here on:

   ```fish
   web | tee $XDG_RUNTIME_DIR/fluxer-web.before; gatus
   set S (nix eval --raw git+https://github.com/greyrock-labs/nix-config#nixosConfigurations.fluxer.config.system.build.toplevel.outPath)
   echo $S; curl -sS -o /dev/null -w '%{http_code}\n' https://niks3.greyrock.io/(string sub -s 12 -l 32 $S).narinfo
   nix eval --raw git+https://github.com/greyrock-labs/nix-config#nixosConfigurations.fluxer.config.virtualisation.oci-containers.containers.fluxer.image; echo
   echo 'sudo docker inspect -f "{{.Config.Image}}" fluxer; sudo docker stop doco-cd; sudo docker exec fluxer fluxerd backup; sleep 15; sudo journalctl -u fluxer-backup-sweep --since -2min --no-pager | grep -E "uploaded|rror"; sudo ls -A /var/lib/docker/volumes/fluxer-data/_data/backups; sudo rclone --config /etc/fluxer-backup/rclone.conf lsl r2:bonk-squad-fluxer/ | tail -1' | fx bash -s
   ```

   `web` prints 200 for every path and `http 308 https://fluxer.cadshosting.com/`; every Gatus endpoint `true`; the narinfo
   answers `200`; both images have the same tag. The sweep logs `uploaded fluxer-fluxer.cadshosting.com-<date>-<time>.tar.zst.age`,
   `backups` is empty, and R2's last object is that name, today's time, about 7.7 MB. Then the owner checks that the
   uploaded object can be restored (home-ops `docker/fluxer/README.md`, "Restore"; the age private key stays on the
   desktop, and `--check` changes nothing). Owner:

   ```fish
   set -x BAO_ADDR https://bao.greyrock.io
   set O -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key
   set B (command ssh $O todd@fluxer.vps.greyrock.io sudo rclone --config /etc/fluxer-backup/rclone.conf lsf r2:bonk-squad-fluxer/ | grep '^fluxer-fluxer' | sort | tail -1); echo $B
   command ssh $O todd@fluxer.vps.greyrock.io sudo rclone --config /etc/fluxer-backup/rclone.conf cat r2:bonk-squad-fluxer/$B | nix shell nixpkgs#age -c age -d -i (op read op://Infrastructure/fluxer-backups-age/password | psub) | command ssh $O todd@fluxer.vps.greyrock.io sudo docker exec -i fluxer fluxerd restore --check -
   ```

   `$B` is the object just uploaded and the check passes. Do not go on otherwise (`sudo docker start doco-cd` undoes this
   step).

5. Check the disk, stop Docker (Fluxer gets its 130 s to stop PostgreSQL), copy Fluxer's and Caddy's state into a tar on
   the desktop and to dns-02 (the second copy), and record every file's checksum and Fluxer's modes. The outage starts
   here. doco-cd's certificate stays behind (its name goes in step 12):

   ```fish
   echo 'lsblk -o NAME,SIZE,TYPE,FSTYPE; sudo systemctl stop docker.socket docker.service; systemctl is-active docker; sudo find /var/lib/docker/volumes/fluxer-data/_data -name postmaster.pid' | fx bash -s
   set T $XDG_RUNTIME_DIR/fluxer-state.tar
   set X 02-caddy_caddy-data/_data/caddy/certificates/dv.acme-v02.api.pki.goog-directory/fluxer-doco-cd.greyrock.io
   begin; umask 077; fx sudo tar -C /var/lib/docker/volumes -cf - --exclude=$X fluxer-data/_data 02-caddy_caddy-data/_data > $T; end
   echo "cd /var/lib/docker/volumes && find fluxer-data/_data 02-caddy_caddy-data/_data -path $X -prune -o -type f -print0 | xargs -0 sha256sum" | fx sudo bash -s > $T.sums
   echo 'cd /var/lib/docker/volumes/fluxer-data/_data && find . -printf "%y %m %p\n"' | fx sudo bash -s | env LC_ALL=C sort > $T.modes
   on dns-02 sudo install -m 0600 /dev/stdin /root/fluxer-state.tar < $T
   on dns-02 sudo sha256sum /root/fluxer-state.tar; sha256sum $T; count < $T.sums; grep -c 02-caddy $T.sums; count < $T.modes
   ```

   One disk, `vda`, 60G. `docker` is `inactive`, and no `postmaster.pid` is left (PostgreSQL stopped cleanly; if one is,
   start Docker and stop it again). The two tar checksums match; Caddy has 7 lines (the account's 2,
   `fluxer.cadshosting.com`'s 3, `instance.uuid`, `last_clean.json`); the rest is Fluxer's (about 1400 files; about 1490
   lines of modes with the directories).

6. Unpack the state into the `--extra-files` tree, place the tunnel key, and compare every file and mode with Fedora's:

   ```fish
   set L $D/var/lib
   install -d -m 700 $L/fluxer $L/caddy $L/caddy/.local $L/caddy/.local/share $L/wireguard
   tar -C $L/fluxer --strip-components=2 -xpf $T fluxer-data/_data
   tar -C $L/caddy/.local/share --strip-components=2 -xpf $T 02-caddy_caddy-data/_data
   chmod 700 $L/fluxer $L/caddy/.local/share $L/caddy/.local/share/caddy
   op read op://Infrastructure/wireguard-fluxer/private_key | install -m 400 /dev/stdin $L/wireguard/wg-home.key
   nix shell nixpkgs#wireguard-tools -c wg pubkey < $L/wireguard/wg-home.key
   function sums; env LC_ALL=C sort -k2; end
   function localsums; env -C $L sh -c 'find fluxer caddy/.local/share/caddy -type f -print0 | xargs -0 sha256sum' | sums; end
   diff (string replace 02-caddy_caddy-data/_data caddy/.local/share < $T.sums | string replace fluxer-data/_data fluxer | sums | psub) (localsums | psub); and echo state matches
   diff $T.modes (env -C $L/fluxer find . -printf '%y %m %p\n' | env LC_ALL=C sort | psub); and echo modes match
   find $L/caddy -type f
   ```

   The public key is `i2kWJLlYiUyexz1WqSMR3HmBsteOCVaJUVkZ7bCDDUs=`, the diffs print `state matches` and `modes match`, and
   `find` lists the 7 Caddy files under `caddy/.local/share/caddy/` (no `fluxer-doco-cd`).

7. Install, without the reboot (this wipes the disk):

   ```fish
   nix run nixpkgs#nixos-anywhere -- --flake git+https://github.com/greyrock-labs/nix-config#fluxer --target-host todd@fluxer.vps.greyrock.io --ssh-port 22 -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key --phases kexec,disko,install --extra-files $D --chown /var/lib/fluxer 65532:65532 --chown /var/lib/caddy 239:239 --ssh-option ControlMaster=no --ssh-option ControlPath=none --ssh-option IdentityAgent=none --ssh-option IdentitiesOnly=yes
   ```

   It ends `installation finished!` with step 4's system. The kexec installer keeps `192.3.55.67` (static, written back).
   If the VPS does not answer after the kexec, RackNerd's VNC console shows the installer.

8. Check the placed files in the installer, then boot the system. The installer answers on port 22 with the Fedora host's
   key, which `known_hosts` has:

   ```fish
   function inst; command ssh $O -p 22 -o StrictHostKeyChecking=yes root@fluxer.vps.greyrock.io $argv; end
   echo 'ls -ld /mnt /mnt/var/lib/fluxer /mnt/var/lib/wireguard /mnt/var/lib/openbao-agent/approle /mnt/var/lib/caddy/.local/share/caddy; ls -l /mnt/var/lib/wireguard /mnt/var/lib/openbao-agent/approle; find /mnt/var/lib/caddy \( ! -uid 239 -o ! -gid 239 \) -print | wc -l; find /mnt/var/lib/fluxer \( ! -uid 65532 -o ! -gid 65532 \) -print | wc -l' | inst bash -s
   echo 'cd /mnt/var/lib && find fluxer caddy/.local/share/caddy -type f -print0 | xargs -0 sha256sum' | inst bash -s | sums | diff - (localsums | psub); and echo state matches
   echo 'cd /mnt/var/lib/fluxer && find . -printf "%y %m %p\n"' | inst bash -s | env LC_ALL=C sort | diff $T.modes -; and echo modes match
   inst 'umount -R /mnt; reboot'
   ```

   `/mnt` is `drwxr-xr-x`; the four directories `drwx------` (Fluxer's owned by 65532, Caddy's by 239, the others root); the
   key and both AppRole files `-r-------- root root`; `0` paths with another owner under each tree; `state matches` and
   `modes match`.

9. After the first boot (the host key is new), check the host, then Fluxer from outside:

   ```fish
   ssh-keygen -R fluxer.vps.greyrock.io
   echo 'systemctl --failed --no-legend; systemctl is-active systemd-networkd openbao-agent-host podman-fluxer caddy crowdsec crowdsec-firewall-bouncer prometheus-node-exporter comin fluxer-backup-sweep.path fluxer-backup-sweep.timer; systemctl show -p Result wg-home-endpoint; sudo wg show wg-home latest-handshakes; ip route show dev wg-home; sudo ls /run/secrets; sudo podman exec fluxer fluxerd health; echo "health rc $?"; sudo ss -tulnp | grep -E ":(22|80|443|7881|7882|8080|9100|4243) "; sudo iptables -nvL nixos-fw | grep -E "dpt:(7881|7882)"; sudo ipset list countries-blocked | head -8; sudo cscli metrics show acquisition; sudo cscli scenarios list | grep gafam; free -m' | fx bash -s
   web > $XDG_RUNTIME_DIR/fluxer-web.after; diff $XDG_RUNTIME_DIR/fluxer-web.{before,after}; and echo web unchanged
   curl -sv -o /dev/null https://fluxer.cadshosting.com/_health 2>&1 | grep -E 'SSL connection using|subject:|issuer:|expire date:'
   bash -c 'timeout 5 bash -c "</dev/tcp/192.3.55.67/7881" && echo 7881 open; echo x > /dev/udp/192.3.55.67/7882; timeout 5 bash -c "</dev/tcp/192.3.55.67/8080" 2>/dev/null || echo 8080 closed'
   echo 'sudo iptables -nvL nixos-fw | grep dpt:7882' | fx bash -s
   kubectl -n crowdsec exec deploy/crowdsec-lapi -c crowdsec-lapi -- cscli machines list -o json | jq -r '.[] | select(.machineId == "fluxer") | "\(.machineId) \(.last_heartbeat)"'
   kubectl -n crowdsec exec deploy/crowdsec-lapi -c crowdsec-lapi -- cscli bouncers list -o json | jq -r '.[] | select(.name | startswith("fluxer")) | "\(.name) \(.last_pull)"'
   ```

   While podman pulls the image, `podman-fluxer` is `activating` and `/_health` answers 502: `sudo journalctl -b -u
   podman-fluxer` shows the pull; run the block again when it is done. Expected: no failed units; every unit `active`;
   `wg-home-endpoint` `Result=success` and a handshake within two minutes; routes `10.1.20.10`, `10.1.25.21`, `10.1.25.42`
   and `10.254.46.1` on `wg-home`; `/run/secrets` holds `caddy-env`, `crowdsec-bouncer`, `crowdsec-lapi`,
   `fluxer-backup-heartbeat`, `fluxer-backup-rclone` and `fluxer-env` (the AppRole login from `10.254.46.2` works, and so do
   steps 1 and 2); `health rc 0`; sshd on 22, Caddy on 80 and 443 (443 also UDP), `fluxerd` on 8080, `livekit-server` on
   7881/tcp and 7882/udp, node-exporter on 9100 and comin on 4243; networks in `countries-blocked` (2 minutes after
   boot); lines read for the sshd journal and for `/var/log/caddy/access.log` (after `web` has made some), and
   `custom/gafam-asn` listed. `web unchanged`; the certificate is TLS 1.3 with `X25519MLKEM768`, `CN=fluxer.cadshosting.com`,
   issuer `C=US; O=Google Trust Services; CN=WR1`, expire date `Mar 15 14:51:38 2027 GMT` (the carried-over one; a later
   date means Caddy issued a new one, which works but shows the data directory was not found). `7881 open`, `8080 closed`,
   and the 7882 rule's packet count rose. On the LAPI, machine `fluxer` has a heartbeat and a `fluxer@…` bouncer a pull
   after the boot (old entries without either stay as they were). The owner logs in, sees existing messages and an uploaded
   picture, and talks in a voice channel with a second client.

   If the OpenBao agent restarts in a loop, `sudo journalctl -b -u openbao-agent-host` names the path it was denied (step
   1) or misses (step 2). If Fluxer's data turns out damaged, stop `podman-fluxer`, unpack `/root/fluxer-state.tar` from
   dns-02 again, or restore the R2 object of step 4.

10. A backup from NixOS reaches R2 and the heartbeat, then comin and Prometheus:

    ```fish
    echo 'sudo podman exec fluxer fluxerd backup; sleep 15; sudo journalctl -u fluxer-backup-sweep --since -2min --no-pager | grep -E "uploaded|rror"; systemctl show -p Result fluxer-backup-sweep; sudo ls -A /var/lib/fluxer/backups; W=$(systemctl show -p ExecStart --value fluxer-backup-sweep | grep -oE "/nix/store/[^ ;]+/bin/fluxer-backup-sweep" | head -1); R=$(grep -oE "/nix/store/[^:\"]+-rclone-[^:\"]+/bin" $W); sudo $R/rclone --config /run/secrets/fluxer-backup-rclone lsl r2:bonk-squad-fluxer/ | tail -2; comin status' | fx bash -s
    gatus
    ```

    The sweep logs `uploaded …`, `Result=success`, `backups` is empty, R2's last two objects are step 4's and this one
    (about the same size), and `external_fluxer-backup` is `true` with this upload's time. `comin status` shows `main`
    deployed. The agent merges a home-ops pull request that adds `fluxer.internal.greyrock.io:4243` to the `comin` scrape
    config (`kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/comin.yaml`) and to the targets
    `docs/monitoring/README.md` and `docs/monitoring/alerting.md` list (the Docs check asks for them). Flux applies it by
    itself. Prometheus: `up` is 1 for `fluxer.internal.greyrock.io:9100` and `:4243`, and `comin_deployment_info` for the host
    shows `main`. Once every check of steps 9 and 10 passed, remove the copies, which hold Fluxer's keys:

    ```fish
    on dns-02 sudo rm -v /root/fluxer-state.tar
    rm -r $D $T $T.sums $T.modes $XDG_RUNTIME_DIR/fluxer-web.{before,after}
    ```

    `$XDG_RUNTIME_DIR/fluxer-old-accessors.json` stays for step 11.

11. Cleanup ([Cleanup checklist](#cleanup-checklist-every-host); the list under fluxer in Status). The NixOS host reads
    `kv/hosts/fluxer/` `cloudflare-email`, `cloudflare-r2-backups` and `google-trust-services-eab`,
    `kv/shared/public-edge-acme`, `kv/cluster/crowdsec` and `kv/cluster/gatus-fluxer-backup-heartbeat`, plus the tunnel key
    `kv/ansible/fluxer/wireguard-mikrotik`; every one stays, and so does `kv/workstation/fluxer-backups-age` (the owner's
    restores). Two paths go: `kv/ansible/fluxer/doco-cd` (doco-cd's API and webhook secrets, issued nowhere else) and
    `kv/ansible/fluxer/cloudflare-r2-fluxer-backups`, the old place of the R2 token. That token is not revoked: the
    NixOS sweep uses it (step 2), and step 10 proved it from the new path. Only home-ops `ansible/fluxer/playbook.yaml` and
    `docker/fluxer/README.md` name the two. The agent soft-deletes both with its own token:

    ```fish
    for p in ansible/fluxer/doco-cd ansible/fluxer/cloudflare-r2-fluxer-backups; bao kv delete kv/$p; end
    ```

    It proves that safe: `echo 'sudo systemctl restart openbao-agent-host; sleep 5; sudo journalctl -u openbao-agent-host
    --since -1min --no-pager | grep -E "authentication successful|error|denied"; systemctl --failed --no-legend; sudo ls
    /run/secrets' | fx bash -s` shows `authentication successful` and no error, no failed units and the six files; `web` and
    `gatus` answer as before. Owner, the Fedora host's `secret_id`:

    ```fish
    for a in (jq -r '.[]' $XDG_RUNTIME_DIR/fluxer-old-accessors.json); bao write auth/approle/role/fluxer/secret-id-accessor/destroy secret_id_accessor=$a; end
    bao list auth/approle/role/fluxer/secret-id
    rm $XDG_RUNTIME_DIR/fluxer-old-accessors.json
    ```

    One accessor is left, the NixOS host's; after `fx sudo systemctl restart openbao-agent-host` the agent logs
    `authentication successful`. office-gw (over SSH as tank, `admin@office-gw.internal.greyrock.io`), `/ip firewall filter
    print stats where comment~"fluxer"`, read before step 5 and again now (`nat`: none). Read 2026-12-23: `wireguard
    fluxer` (2 packets), `fluxer: fluxer doco-cd to NAS OpenBao` (49493), `fluxer: fluxer to niks3 on envoy-internal` (1) and
    `fluxer: drop new from wg-fluxer` (0). All four stay: the tunnel, the NixOS agent's logins (`10.1.25.21`; its counter
    rises after the boot), comin's downloads and the drop. CrowdSec: the machine `fluxer` and the bouncer key are reused,
    so no registration goes. The owner removes any home-ops repository webhook that points at `fluxer-doco-cd.greyrock.io`
    (tank cannot list hooks).

12. home-ops, agent: finish and merge step 1's pull request once steps 9 to 11 passed (before it, over SSH, the host shows
    NixOS, no `docker`, `dockerd` or `containerd` binary and no `/var/opt/doco-cd` or `/var/lib/docker`, so removing the
    stacks deletes nothing live):
    - remove `docker/fluxer` and `ansible/fluxer`, and add fluxer's entry to `scripts/openbao/nixos_hosts.yaml` (the list
      under [fluxer](#fluxer)); `scripts/openbao/host_policies.py --check` passes. The live policy is already this one
      (step 1): the owner's `scripts/openbao/apply.py plan policies` from the merged `main` shows no change;
    - remove `fluxer-doco-cd.greyrock.io` from `kubernetes/apps/network/external-dns/cloudflare/fluxer-dnsendpoint.yaml`
      (external-dns then deletes the Cloudflare record: `dig +short @1.1.1.1 fluxer-doco-cd.greyrock.io` answers nothing);
    - the comment in `kubernetes/apps/crowdsec/crowdsec/app/securitypolicy.yaml` ("fluxer's host and containers"); its
      `192.3.55.67/32` stays, the address the NixOS agent and bouncer arrive from;
    - `docker/fluxer/**` in `.renovate/autoMerge.json5`: this repository holds the image back itself (Updates and review,
      above); close a home-ops Renovate pull request for `ghcr.io/fluxerapp/fluxer` that is still open;
    - move what stays true of `docker/fluxer/README.md` and `ansible/fluxer/README.md` to a new `docs/fluxer.md`: the
      backups and the restore, rewritten for NixOS (`podman exec`, `systemctl stop podman-fluxer`, `/var/lib/fluxer`, the
      sweep's rclone and `/run/secrets/fluxer-backup-rclone`), the first setup and the EAB key's `gcloud publicca` command;
    - update every doc naming `docker/fluxer`, `ansible/fluxer`, the containers or Fedora on fluxer:
      `docs/{README,operations,overview,platform,runbooks}.md`, `docs/backups/README.md`,
      `docs/monitoring/{README,alerting}.md`, `docs/network/{public-edge,router-baseline}.md`, `scripts/openbao/README.md`.
      `git grep -n 'docker/fluxer\|ansible/fluxer'` then finds only the tunnel key's OpenBao path.

    After the merge, `fx sudo systemctl restart openbao-agent-host` logs `authentication successful` and no `denied`, the
    six `/run/secrets` files are present, and the LAPI shows a fresh `fluxer` heartbeat.

### State to carry over

Per host, copied off before the reinstall and restored before the host takes traffic:

- dns-01/02: Technitium config and zones, Kea leases (a peer can also resync from its partner in
  hot-standby) and the last configuration kea-sync wrote ([dns-02](#dns-02); dns-02 also carried Traefik's `acme.json`,
  unused since Caddy replaced Traefik in step 20, and dns-01 does not: its Caddy registers its own account); on dns-01
  also the OpenBao unlocker's Raft data and, from the owner's 1Password, its static key and TLS files ([dns-01](#dns-01)).
- resolvers: Technitium config, Gatus data; the WireGuard private key (CrowdSec needs none:
  [resolver-02](#resolver-02)).
- public-edge: Gatus data, and Caddy's ACME account and certificates ([public-edge](#public-edge)); CrowdSec needs
  none (credentials from OpenBao, as on the resolvers).
- fluxer: the Fluxer data volume (PostgreSQL inside the container) and Caddy's ACME account and certificates
  ([fluxer](#fluxer)); CrowdSec needs none. The R2 backup is the second copy.
- tailscale-exit-01: Tailscale's node state, so the node keeps its identity and approved routes: the file
  `/var/lib/docker/volumes/02-tailscale_state/_data/tailscaled.state` on Fedora becomes
  `/var/lib/tailscale/tailscaled.state` (root, mode 0600) on NixOS ([below](#tailscale-exit-01)).

### home-ops side

- Removing a `docker/<host>` directory makes doco-cd delete that running stack. A host's
  `docker/<host>` and `ansible/<host>` are removed only after its NixOS replacement serves traffic,
  in a home-ops PR that also updates every doc naming them.
- The Prometheus scrape targets, Gatus checks, NetBox records and DNS names of each host stay; check
  each one still answers after the cutover.
- home-ops `scripts/openbao/host_policies.py` generates each `host-<host>` policy from `docker/<host>/.doco-cd.yaml`,
  or for a NixOS host from its entry in `scripts/openbao/nixos_hosts.yaml` (home-ops #1867), and removes the policy of
  a host with neither. Before a host's `docker/<host>` is removed, its entry goes into `nixos_hosts.yaml`: the shared
  paths `grep -rhoE 'secret "kv/data/[^"]+"' nixos/modules/ nixos/hosts/<host>/` lists besides `kv/hosts/<host>/*`,
  in the same PR (the script refuses a host in both sources), or the next run deletes the policy the converted host
  logs in with. `host_policies.py --check` must pass and the policy's grants must stay the same (only its header
  comment changes, naming the new source).
- Secrets a converted host no longer reads are cleaned up once its NixOS replacement serves traffic: the agent
  soft-deletes each path (`bao kv delete`, with its own token) and proves that safe (the host and everything else still
  healthy). Nobody hard-deletes by hand: home-ops' CronJob `security/openbao-kv-purge` deletes a path's metadata 30 days
  after its soft delete, and until then `bao kv undelete` brings it back. A Cloudflare API
  token is also revoked in the Cloudflare dashboard, and a Technitium API token is deleted in dns-01's Technitium
  (user's sessions), before its path is soft-deleted. Google Trust Services EAB keys need nothing outside OpenBao:
  one already bound to an ACME account cannot register another. The host's section lists its paths.

#### Cleanup checklist (every host)

A host's "Cleaned up" item (Status) lists what was found for it when it was written; this checklist is what the
session that converts the host runs, so nothing the Fedora host left is missed even if the list is out of date.
resolver-02 is the worked example (its Status item and [Install (step 13)](#install-step-13)).

1. List everything the Fedora host read from OpenBao: `external_secrets` in home-ops `docker/<host>/.doco-cd.yaml`, the
   `kv:` lookups in its playbook (`grep -rhoE "kv:kv:[^ ]+" ansible/`, including `ansible/{{ inventory_hostname }}/…`),
   and every path under `kv/hosts/<host>/` and `kv/ansible/<host>/` (`bao kv list`), since a path nothing references
   is a leftover too.
2. List what the NixOS host reads: `grep -rhoE 'secret "kv/data/[^"]+"' nixos/modules/ nixos/hosts/<host>/`, plus files
   placed at install (the tunnel key from `kv/ansible/<host>/wireguard-mikrotik`).
3. Each path in the first list and not the second goes, unless something else reads it: grep home-ops (cluster
   ExternalSecrets, other hosts) and this repository for it. Shared paths (`kv/cluster/*`, `kv/shared/*`) usually stay.
   `kv/ansible/<host>/doco-cd` (doco-cd's API and webhook secrets) always goes.
4. Revoke each credential where it was issued before its path is soft-deleted, and check the old value is refused:
   Cloudflare API and R2 tokens in the Cloudflare dashboard (owner; the API then answers `Invalid access token`),
   Technitium API tokens in dns-01's Technitium (user's sessions; the token then answers `invalid-token`), NetBox API
   tokens in NetBox. Check a credential the NixOS host keeps still works.
5. Soft-delete with the agent's token, prove it safe (no failed units, the OpenBao agent without errors, the host's
   services answering). No hard delete by hand: the purge CronJob removes the metadata 30 days later (home-ops side,
   above).
6. AppRole: the owner destroys the Fedora host's `secret_id` by accessor (Secrets, above); `bao list
   auth/approle/role/<host>/secret-id` then lists none of the saved accessors (normally only the NixOS host's is
   left), and `systemctl restart openbao-agent-host` logs `authentication successful`.
7. office-gw: `/ip firewall filter print stats where comment~"<host>"` (and `nat`). A rule the NixOS host uses shows
   its counter rising after the first boot and stays; one whose counter stays flat and whose purpose is gone is
   removed (`remove <id>`, the id read just before), and home-ops `docs/network/router-baseline.md`,
   `docs/network/upstream-dns.md` and `docs/network/tools/gen_office_gw.py` are brought in line with the router.
8. Anything else issued for the Fedora host's services: a webhook to its doco-cd (the owner checks the repository's
   hooks; tank cannot list them), CrowdSec LAPI registrations the NixOS host does not reuse, DNS records of services
   that are gone.
9. The "Cleaned up" item names every path, token and rule with what was done (removed, or kept and why) and the check.

## How this work runs

How the plan was carried out, one step per session; no step is left:

1. Each session read `AGENTS.md`, this file (and [nas](nas.md) for NAS work) and did the step
   named under "Next step", nothing beyond it.
2. It ended by ticking what it verified (with the command and result), updating "Next step" and
   "Last updated", and merging that with its change.
3. Its last message gave the owner the prompt for the following session, in one code block.
4. Cleanup was part of the step that caused it, never a later one, and still is (`AGENTS.md`): secrets, tokens, router rules and records left
   with no user are removed in the same session (the rule under "home-ops side", and `AGENTS.md`), by running the
   [Cleanup checklist](#cleanup-checklist-every-host) for the host, and each host has a "Cleaned up" item below that
   is ticked only with what was removed or kept and how that was checked.

## Next step

Nothing is left in this plan. Step 49, the last one, ended the way back to TrueNAS on 2026-12-24 ([nas](nas.md#status)). Every server and the NAS run NixOS, deployed by comin.

## Status

A box is ticked only when it was verified; the line says how.

### Before any host

- [x] comin module added; both desktops switched from `autoUpgrade` to comin; each desktop's
  deployment shows in comin's status and a merged change arrives without a reboot. 2026-12-21, #94: the owner
  started the last `nixos-upgrade` run on each desktop, which installed comin and removed `nixos-upgrade.timer`
  (`systemctl cat nixos-upgrade.timer` fails on both). comin then fetched `38c970e` (#94) from `origin/main` and
  deployed it itself: `comin status` on both shows `Deployment succeeded`, `Operation switch`, `Commit ID 38c970e…`,
  and `/run/current-system` is that deployment's outpath (on `todds-desktop` the same `c4i8yp6…` closure CI built and
  pushed, so it came from the cache). No reboot: `/run/current-system` and `/run/booted-system` have the same kernel
  and initrd. The `comin-desktop` notification user service starts with the graphical session; in sessions already
  running at the switch it was started by hand (`systemctl --user is-active comin-desktop`: `active`).
- [x] comin's exporter scraped by the cluster Prometheus, with an alert. 2026-12-21, nix-config #96 and home-ops
  #1834: the NixOS firewall admits port 4243 from the cluster nodes only (`nixos/modules/comin.nix`); comin deployed
  #96 itself (`comin status` on `todds-workstation`: `Deployment succeeded`, commit `f3d2bb2…`). home-ops added
  `scrapeconfigs/comin.yaml` (job `comin`), `prometheusrules/comin.yaml` (`CominDeploymentFailed`: a failed deployment,
  evaluation or build; quiet while a host is not scraped) and a silence-operator silence for `TargetDown{job="comin"}`,
  since the desktops sleep. Prometheus: `up{job="comin"}` is 1 for `todds-desktop.internal.greyrock.io:4243` and
  `todds-workstation.internal.greyrock.io:4243`, `comin_deployment_info` shows `status="done"` at `f3d2bb2…` on both,
  `/api/v1/rules` lists `CominDeploymentFailed` with health `ok`, state `inactive`; silence-operator logged
  `Successfully synced silence with Alertmanager` for `comin-target-down`.
- [x] CI builds every host's closure and posts the per-host version diff on lock PRs. 2026-12-21, #103: the `Flake
  check` job on #103 (run 8609) logged `hosts: todds-desktop todds-workstation`, built both system closures and pushed
  them (`Uploading 56 paths … (2654 already cached)`, the workstation's system among them). Test PR #104 (#103 plus
  `flake.lock` with nixpkgs one nixos-unstable channel step back, `23bf328` → `0e38b80`; closed, not merged) built
  both hosts on the older nixpkgs (run 8611, 4 min 45 s) and posted comment 16987 as `forgejo-actions` with a
  `nvd diff` per host against `47aeab1` (for example `firefox 162.0.1 -> 162.0`, `xwayland 26.1.0 -> 24.1.15` on
  both), so the job's automatic token may comment on a same-repository pull request. `scripts/flake-diff.sh HEAD~2` run
  locally (2 min 21 s) printed both hosts' diff against `ce5bfbb` (`comin-boot-entry` added by #100).
- [x] dexd-technitium packaged in `pkgs/` and built. 2026-12-21, #106: `pkgs/dexd-technitium` builds v2.0.1 with
  `buildGoModule`; the locked nixpkgs' Go is 1.27.4 (`nix eval` of `go.version`, also on nixpkgs `master`) and its
  `go.mod` says `go 1.27.5`, so without the package's `postPatch` the build stops with `go.mod requires go >= 1.27.5
  (running go 1.27.4; GOTOOLCHAIN=local)`. With it, all seven test packages pass (`ok` for `internal/config` through
  `internal/source`), and the binary starts and reports its missing `TECHNITIUM_BASEURL`. `Flake check` run 8617
  logged `packages: claude-desktop dexd-technitium xivlauncher-rb`, `built: …/1cccxhxs…-dexd-technitium-2.0.1` and
  `Uploading 1cccxhxskwl4jkgln7qpkvxy4a5vs7h7-dexd-technitium-2.0.1 (10.2MB)`;
  `https://niks3.greyrock.io/1cccxhxskwl4jkgln7qpkvxy4a5vs7h7.narinfo` answers 200.
- [x] Caddy with the layer4 module built with `withPlugins`. 2026-12-21, #107: `pkgs/caddy-l4` is nixpkgs' Caddy 2.11.9
  (the release home-ops runs, `ghcr.io/bjw-s-labs/caddy-l4:2.11.9`, whose Dockerfile builds `caddy-l4` unpinned) with
  `caddy-l4` v0.1.3, the newest tag. `scripts/nix-in-container.sh shell .#packages.x86_64-linux.caddy-l4 -c caddy
  list-modules --versions --skip-standard` listed 44 non-standard modules, all `layer4…` and `caddy.listeners.layer4` at
  v0.1.3 (among them `layer4.handlers.proxy`, `layer4.matchers.tls` and `layer4.matchers.http`, which public-edge's
  Caddyfile uses); `caddy version` printed `v2.11.9`. `Flake check` run 8624 logged `packages: caddy-l4 claude-desktop
  dexd-technitium xivlauncher-rb`, `built: /nix/store/q1k836cql17vf76ssvx2p85m84ldkg08-caddy-2.11.9` and `Uploading
  q1k836cql17vf76ssvx2p85m84ldkg08-caddy-2.11.9 (49.6MB)`; `https://niks3.greyrock.io/q1k836cql17vf76ssvx2p85m84ldkg08.narinfo`
  answers 200.
- [x] Per-host AppRoles in OpenBao, and the openbao-agent module rendering a test secret. 2026-12-22, #113: the
  owner's `bao list auth/approle/role` lists `dns-01`, `dns-02`, `fluxer`, `public-edge`, `resolver-01`, `resolver-02`
  (with `claude-code` and `nas`), the AppRoles the converted hosts keep (Secrets above; tailscale-exit-01 has none,
  by decision). Test: the agent wrote a random value to `kv/test/openbao-agent-workstation` (version 1); the owner made
  policy and AppRole `test-openbao-agent-workstation` (bound to `10.1.10.15/32`) and placed its `role_id` and
  `secret_id` in `/var/lib/openbao-agent/approle/`; branch `testing-todds-workstation` (#113 plus the trait and one
  secret owned by `todd`) was deployed by comin (`Operation test`, commit `c9c6650`). `journalctl -u openbao-agent-host`
  logged `rendered "(dynamic)" => "/run/openbao-agent/staging/openbao-agent-test"` and the exec hook;
  `/run/secrets/openbao-agent-test` is `todd:root 400`, its sha256 (`b981459a…`) equals that of the stored value, and
  `openbao-secret-openbao-agent-test` is `active`. Afterwards the branch was deleted (comin keeps the testing
  deployment until `main` moves; it returned with this PR's merge), the agent soft-deleted the path, and the owner
  deleted the test AppRole, policy, the path's metadata and the files.
- [x] VPS checks: memory for the kexec installer, disko layout for BIOS and MBR. 2026-12-22: the readings and the
  installer's requirement are under "VPS readings" (every VPS has more than the 1.5 GB it needs). The layout is GPT
  with a BIOS boot partition, not MBR (decision above): `nixos/modules/disk-bios.nix`. `scripts/flake-check.sh`
  logged `checking derivation checks.x86_64-linux.disk-bios-system` and `…disk-bios-disko`, each `derivation
  evaluated to`, and `all checks passed!`. Evaluated in a minimal server with the module: `boot.loader.grub.devices`
  is `["/dev/vda"]`, GRUB on and systemd-boot off, `/` is `/dev/disk/by-partlabel/disk-main-root` (ext4), swap is
  `disk-main-swap` plus zram, and disko's create script runs `sgdisk --clear "/dev/vda"`, then `--new=1:0:+1M
  --typecode=1:EF02`, `--new=2:0:+4G --typecode=2:8200` and the root partition. Both desktops' system derivations are
  unchanged (same `drvPath` before and after). Nothing was installed.
- [x] office-gw forward rule from each VPS tunnel to niks3, and the internal name resolving on the VPSs. 2026-12-22,
  home-ops #1855: the owner approved the four rules; added over SSH (`/ip firewall filter add … place-before=[find
  where comment="<the tunnel's drop rule>"]`) and listed directly above `upstream dns: drop new from wg-resolver-01`,
  `… wg-resolver-02`, `public edge: drop everything else` and `fluxer: drop new from wg-fluxer`. Before, from each
  VPS, `getent hosts niks3.greyrock.io` returned nothing and `ip route get 10.1.25.42` left through `ens3`. Test, on
  each VPS over SSH with tank's key: `10.1.25.42/32` added to the tunnel peer at runtime (`wg set … allowed-ips`)
  with a route through the tunnel, then `curl --resolve niks3.greyrock.io:443:10.1.25.42
  https://niks3.greyrock.io/nix-cache-info` answered `HTTP 200 from 10.1.25.42` with `StoreDir: /nix/store` on
  `resolver-01.vps.greyrock.io` (0.17 s), `resolver-02.vps.greyrock.io` (0.16 s), `public-edge.vps.greyrock.io`
  (0.28 s) and `fluxer.vps.greyrock.io` (0.23 s); each rule's counter showed 1 packet. The test was undone (each
  peer's allowed IPs and `ip route get 10.1.25.42` back as before), so the name and route are made by the NixOS host
  configurations (Builds and the binary cache, above), not on the Fedora hosts.

### Hosts, in order

For each host: configuration in this flake, evaluated and built in CI; state copied off; install;
state restored; every service checked (answers, scraped, its Gatus check green); home-ops
`docker/<host>` and `ansible/<host>` removed in a PR.

- [x] tailscale-exit-01
  - [x] Configuration in this flake, evaluated and built in CI. 2026-12-22, #116: `scripts/flake-check.sh` logged
    `checking NixOS configuration 'nixosConfigurations.tailscale-exit-01'` and `all checks passed!`. `Flake check` run 8742
    logged `hosts: tailscale-exit-01 todds-desktop todds-workstation`, `built:
    /nix/store/d6zqyv4n2v3ybigm5gn3snwxccacsdnl-nixos-system-tailscale-exit-01-…` and `Uploading 89 paths … (637 already
    cached)`, that system among them; `https://niks3.greyrock.io/d6zqyv4n2v3ybigm5gn3snwxccacsdnl.narinfo` answers 200.
    Both desktops' system derivations are the same on `main` (929b1ff) and on the branch (`nix eval` of
    `config.system.build.toplevel.drvPath`: `62h1rlj…-todds-desktop`, `lqj0zxm…-todds-workstation`). The disk's by-id
    path is in `disko.nix`, read on the host.
  - [x] State copied off, installed, state restored. 2026-12-22, run by the agent as tank at the owner's request
    ([Install (step 10)](#install-step-10)): `lsblk` showed one disk, `nvme0n1` 931.5G WD_BLACK SN770 1TB `24101J810574`
    (Fedora's vfat and xfs). After `systemctl stop docker.socket docker.service` (both `inactive`), the state's sha256
    began `33f7bb9b83f91f2c` on Fedora, on dns-02 and in the tmpfs directory (2726 bytes). `lease4-del` on both Kea
    servers deleted the Fedora lease (client id `01:3c:ec:ef:57:eb:24`); the kexec installer then took `10.1.20.20`
    (`lease4-get`: `nixos-installer`). nixos-anywhere (`--phases kexec,disko,install`) ended `installation finished!`,
    `### Done! ###`, exit 0. In the installer: `/mnt/var/lib/tailscale/tailscaled.state` `-rw------- root:root`, sha256
    `33f7bb9b…`, `/mnt` `drwxr-xr-x`; `BootOrder: 0000,…` with `Boot0000* Linux Boot Manager`. The installer's lease was
    deleted on both servers before the reboot; the system answered SSH 100 s later and holds `10.1.20.20` (`lease4-get`:
    `tailscale-exit-01`). The owner set `todd`'s password. Both copies were deleted (`rm -v` on dns-02:
    `removed '/root/tailscaled.state'`). `efibootmgr` after the boot lists no `Fedora` entry.
  - [x] Every service checked (Tailscale routes and exit node from a remote device, scraped, comin deploys). 2026-12-22:
    `tailscale status --self` shows `100.96.213.69 tailscale-exit-01 … offers exit node`; `tailscale debug prefs` has
    `AdvertiseRoutes` `0.0.0.0/0`, `::/0` and the seven prefixes, `NoSNAT` false, `NoStatefulFiltering` true, `CorpDNS`
    false, `RunSSH` false; `tailscale status --json` `Self.AllowedIPs` lists the seven prefixes and `0.0.0.0/0` and
    `PrimaryRoutes` the seven, so the approvals carried over with the state. tailscaled chose `netfilter running in
    iptables mode`. `tailscaled`, `comin` and both exporters `active`, `tailscaled-set` `Result=success`, no failed units.
    The owner's phone, off Wi-Fi, reached a home address and used the exit node. comin deployed `cb70c5b` itself
    (`Deployment succeeded`, `Operation switch`); `/run/current-system` is `d6zqyv4n…-nixos-system-tailscale-exit-01`,
    the closure CI built and cached. home-ops #1857 merged (comin scrape target); Prometheus: `up` 1 for
    `tailscale-exit-01.internal.greyrock.io:9100` (node-exporter), `:9633` (smartctl-exporter) and `:4243` (comin),
    `smartctl_device{device="nvme0",serial_number="24101J810574"}`, `comin_deployment_info{status="done"}` at `cb70c5b`.
  - [x] home-ops `docker/tailscale-exit-01` and `ansible/tailscale-exit-01` removed in a PR. 2026-12-22, home-ops #1858
    (merged, `3335368`): over SSH as tank the host showed `PRETTY_NAME="NixOS 27.05 (Axolotl)"`, no `docker`, no
    `/var/opt/doco-cd`, so removing the stack deleted nothing live. Docs now point here: `docs/overview.md`,
    `docs/README.md`, `docs/operations.md` (new "NixOS hosts"), `docs/platform.md`, `docs/runbooks.md`,
    `docs/monitoring/README.md`, the add-docker-app skill; `grep -rn 'docker/tailscale-exit-01\|ansible/tailscale-exit-01'`
    finds nothing. `scripts/openbao/host_policies.py --check` exited 0 and a write run changed nothing (`7 host
    policies`, none for tailscale-exit-01). Webhook: tank cannot list home-ops hooks (`GET …/hooks`: 403, admin
    needed), so none was looked for; none matters, since the old doco-cd published no port, firewalld never opened
    8880 and it polled the GitHub mirror, and the host no longer runs doco-cd. The unused doco-cd secret
    `kv/ansible/tailscale-exit-01/doco-cd` is gone: the agent soft-deleted it (2026-12-22 16:07 UTC), then the owner
    deleted its metadata; `bao kv metadata get kv/ansible/tailscale-exit-01/doco-cd` with the agent's token answers
    `No value found` (2026-12-22).
- [x] resolver-02
  - [x] Configuration in this flake, evaluated and built in CI. 2026-12-22, #120: `scripts/flake-check.sh` logged
    `checking NixOS configuration 'nixosConfigurations.resolver-02'` and `all checks passed!`. Evaluated (`nix eval`):
    no warnings; `boot.loader.grub.devices` `["/dev/vda"]`, `/` on `disk-main-root`, swap `disk-main-swap`; networkd
    `10-wan` matches `00:16:3c:97:22:4d` with `64.188.8.13/24` via `64.188.8.1` and Quad9; netdev `wg-home` with the
    peer's seven allowed IPs and `Endpoint home-wan.greyrock.io:51832`, its key through `LoadCredential`; the firewall's
    extra rules are the geo-block drop first, then 53 and 443 on `wg-home` from the sources above and 9100 and 4243 from
    `10.1.20.10`. The generated Traefik, Gatus and CrowdSec files were built and read (Traefik since replaced by Caddy, the
    next item). The other three hosts' system
    derivations are the same on `main` and on the branch (`62h1rlj…-todds-desktop`, `lqj0zxm…-todds-workstation`,
    `mkcc44v…-tailscale-exit-01`). `Flake check` run 8765 logged `hosts: resolver-02 tailscale-exit-01 todds-desktop
    todds-workstation`, `built: /nix/store/728zfpjawnzlk1lm1xwzzzlrpbqiky0z-nixos-system-resolver-02-…` and `Uploading 116
    paths … (664 already cached)`, that system among them; `https://niks3.greyrock.io/728zfpjawnzlk1lm1xwzzzlrpbqiky0z.narinfo`
    answers 200.
  - [x] Names at home from a DNSEndpoint instead of dexd. 2026-12-22, home-ops #1860 (merged `e080064c`: `dexd.enabled`
    removed from Traefik on both resolvers) and #1862 (merged `83d8c647`: DNSEndpoint `resolvers`, label `dns-scope:
    internal`; both `05-dexd` stacks and `DEXD_TECHNITIUM_TOKEN` removed). After #1860 each dexd logged `deleted=2`
    and `dig @10.1.20.23` answered nothing for `resolver-01.greyrock.io`, `status-resolver-01.greyrock.io`,
    `resolver-02.greyrock.io` and `status-resolver-02.greyrock.io` and their `a-` TXT records. After #1862 `docker
    inspect dexd` fails on both hosts; dns-01 and dns-02 answer `10.254.53.2` and `10.254.53.6` for those names with TXT
    `k8s.main.a-<name>` `resource=crd/network/resolvers`; `dig @aida.ns.cloudflare.com` answers nothing for them;
    `https://resolver-02.greyrock.io/` answers 200.
  - [x] Caddy replaces Traefik in the configuration. 2026-12-22: `pkgs/caddy-cloudflare` built (`caddy version`
    `v2.11.9`, `dns.providers.cloudflare v0.2.4`); resolver-02 evaluates with no warnings; its generated Caddyfile was
    built, read and adapted by that Caddy with stand-in values (`caddy adapt`, exit 0): one server on
    `10.254.53.6:443`, protocols `h1` `h2`, redirects off, TLS policy `protocol_min` `tls1.3` with curves
    `x25519mlkem768`, `x25519`, `secp256r1`, and `*.greyrock.io` from the GTS directory with the Cloudflare DNS
    challenge, EAB and key type `p384`.
  - [x] dexd's secrets cleaned up. 2026-12-22: in dns-01's Technitium, `/api/user/profile/get` with each resolver's
    token listed user `dexd`'s API tokens `dexd-resolver-01`, `dexd-resolver-02`, `dexd-dns-01`, `dexd-dns-02` and
    `dexd-nas`; `/api/user/session/delete` removed `dexd-resolver-02` (`status ok`; its token now answers
    `invalid-token`). `dexd-resolver-01` cannot delete itself (`cannot delete current session`), so the agent logged in as
    `admin` (`kv/shared/technitium`) and `/api/admin/sessions/delete` removed it (`status ok`); `/api/admin/sessions/list`
    then lists only `dexd-nas`, `dexd-dns-02` and `dexd-dns-01` for `dexd`, and dns-02's Technitium never had a resolver
    token. `bao kv delete` soft-deleted version 1 of `kv/hosts/resolver-01/technitium-dexd` and
    `kv/hosts/resolver-02/technitium-dexd` (2026-12-22T17:02Z), and the owner deleted their metadata: `bao kv metadata
    get` answers `No value found` for both. The user `dexd` stays for dns-01, dns-02 and the NAS.
  - [x] State copied off, installed, state restored. 2026-12-22, run by the agent as tank at the owner's go
    ([Install (step 13)](#install-step-13), runbook #126): the owner minted the new `secret_id` and stored it in
    `kv/admin/approle/resolver-02` (1 old accessor saved, neither file empty). `lsblk` showed one
    disk, `vda` 35G. Docker stopped at 17:21:56 UTC (`inactive`). The state tar's sha256 was `82f43fa4…` on the
    workstation and on dns-02, and all 265 files matched the Fedora checksums (`state matches`); the placed tunnel key
    gives `ow74GK4j…`, Fedora's public key. nixos-anywhere (`--phases kexec,disko,install`; the kexec installer kept
    `64.188.8.13`) ended `installation finished!`, `### Done! ###`, exit 0. In the installer: `/mnt` `drwxr-xr-x`,
    `var/lib/private`, `var/lib/wireguard` and the AppRole directory `drwx------ root root`, the key and both AppRole
    files `-r-------- root root`, the 265 checksums equal again, `vda1` 1M `disk-main-boot`, `vda2` 4G swap, `vda3` 31G
    ext4. Rebooted at 17:26:15; NixOS answered SSH at 17:26:42. The copies were deleted (`rm -v` on dns-02:
    `removed '/root/resolver-02-state.tar'`; the tmpfs directory, tar and sums on the workstation).
  - [x] Every service checked (home resolves through it, Gatus green, CrowdSec reads and reports, scraped, comin deploys).
    2026-12-22, after the first boot: no failed units; `systemd-networkd`, `openbao-agent-host`,
    `technitium-dns-server`, `technitium-settings`, `caddy`, `gatus`, `crowdsec`, `crowdsec-firewall-bouncer`,
    `prometheus-node-exporter` and `comin` `active`; `wg-home` `10.254.53.6/32` with a handshake; the OpenBao agent
    rendered all five files (the AppRole login from the tunnel address works); `Technitium settings applied`. From
    dns-01 and dns-02, `scripts/dns-query.py cloudflare.com 10.254.53.6` gave `rcode 0 answers 2` at 17:27:04 (the
    outage lasted about 5 minutes). From the workstation, `https://resolver-02.greyrock.io/` and
    `https://status-resolver-02.greyrock.io/` answered `200` over HTTP/2 with a verified certificate, TLS 1.3 with
    `X25519MLKEM768`, `CN=*.greyrock.io`, issuer `C=US; O=Google Trust Services; CN=WR1`, valid to 2027-03-22 (Caddy's
    own ACME account with the new EAB key); `--tls-max 1.2` is refused and another name is reset. Gatus: every endpoint
    `true` with the carried-over history (50 results each), the heartbeat at 17:27:22. `geo-block` at boot plus 2
    minutes: `countries-blocked: 23458 entries`, its drop rule first in `nixos-fw`. CrowdSec: the sshd journal source
    read 23 lines, `custom/gafam-asn` enabled, `cscli lapi status` logs in as `resolver-02`; the bouncer added 28140
    decisions; on the cluster LAPI machine `resolver-02` (heartbeat 17:28:04) and bouncer `resolver_02` (pull 17:28:51).
    comin deployed `5b7a993` itself (`Deployment succeeded`, `Operation switch`, outpath `43iqvrk5…`, the closure CI
    cached); its first evaluation peaked at 900 MiB (Memory, above). home-ops #1865 merged (comin scrape target):
    Prometheus has `up` 1 for `resolver-02.internal.greyrock.io:9100` and `:4243`, `comin_deployment_info{status="done"}`
    at `5b7a993`, and `probe_success` 1 for blackbox's `dns_upstream` (`10.254.53.6:53`) and `wg_upstream`. public-edge's
    Gatus: `resolver-02 no public dns (tcp 53)`, `no public dns-over-tls (tcp 853)` and `not an open resolver (udp)`
    `true`.
  - [x] home-ops `docker/resolver-02` removed in a PR (`ansible/dns-upstream` stays until resolver-01 is converted).
    2026-12-22, home-ops #1867 (merged, `396aff16`): before it, over SSH as tank, the host showed `PRETTY_NAME="NixOS
    27.05 (Axolotl)"`, no `docker`, `dockerd`, `containerd` or `podman` binary, no `docker*` or `containerd*` units,
    no `/var/opt/doco-cd` or `/var/lib/docker` and no failed units, so removing the stack deleted nothing live. The PR
    removed `docker/resolver-02`, resolver-02's inventory host and `templates/resolver-02.nmconnection` in
    `ansible/dns-upstream` (its README now names resolver-01), and moved `host-resolver-02`'s source to the new
    `scripts/openbao/nixos_hosts.yaml` (`cluster/crowdsec`, `cluster/gatus`, `cluster/pushover`,
    `cluster/pushover-gatus`, matching `grep -rhoE 'secret "kv/data/[^"]+"' nixos/modules/`); `host_policies.py
    --check` exited 0, a write run printed `7 host policies` and left `host-resolver-02.hcl` unchanged, and against
    `main` the policy differs only in line 1, its header comment (the owner's `scripts/openbao/apply.py plan policies`
    shows that comment change; the grants are the same). After Kritika's review the script also refuses a malformed
    host name or path (`''`, `*`, `cluster/*`, `cluster/../admin/x`, `cluster`, `cluster//gatus`, an empty list: exit 1
    each on a scratch copy). Docs updated: `docs/overview.md`, `docs/operations.md`, `docs/platform.md`,
    `docs/runbooks.md`, `docs/network/upstream-dns.md`, `docs/network/public-edge.md`, `docs/monitoring/README.md`,
    `docs/monitoring/alerting.md`, `scripts/openbao/README.md`; `grep -rn 'docker/resolver-02\|resolver-02.nmconnection'`
    finds nothing. All 7 checks passed (`OpenBao host policies` among them). After the merge, `systemctl restart
    openbao-agent-host` (13:09:10 EST) logged `authentication successful` and `renewed auth token`, with no error or
    permission denial, and the host has no failed units. Nothing was left without a user: `kv/hosts/resolver-02/` holds
    `cloudflare-caddy`, `google-trust-services-eab-caddy` and `technitium`, `kv/ansible/resolver-02/` only
    `wireguard-mikrotik` (both read by the NixOS host); no webhook could have reached the old doco-cd (it polled the
    GitHub mirror, published no port, and firewalld opened only SSH and the tunnel's 53 and 443), and tank cannot list
    home-ops hooks (`GET …/hooks`: 403).
  - [x] Cleaned up: the Fedora Traefik's Cloudflare token revoked (owner), `kv/hosts/resolver-02/cloudflare-traefik`
    and `kv/hosts/resolver-02/google-trust-services-eab` soft-deleted and their metadata deleted (owner), and any
    other path, token or rule only the Fedora host used. 2026-12-22: the owner revoked the Traefik token; with it the
    Cloudflare API answers `Invalid access token` (9109), while Caddy's token still lists the `greyrock.io` zone. The
    agent soft-deleted version 1 of `kv/hosts/resolver-02/google-trust-services-eab` and
    `kv/ansible/resolver-02/doco-cd` (17:34:11Z) and of `kv/hosts/resolver-02/cloudflare-traefik` (17:34:40Z); a minute
    later the host had no failed units, the agent no errors, home still resolved through it, the console answered
    `200` and Gatus was all `true`. The owner then destroyed the Fedora host's `secret_id` (its one accessor) and
    deleted the three paths' metadata: `bao list auth/approle/role/resolver-02/secret-id` shows one accessor, and after
    `systemctl restart openbao-agent-host` the agent logged `authentication successful`, so it is the NixOS host's;
    `bao kv metadata get` answers `No value found` for all three; `kv/hosts/resolver-02/` holds only `cloudflare-caddy`,
    `google-trust-services-eab-caddy` and `technitium`, `kv/ansible/resolver-02/` only `wireguard-mikrotik`. office-gw's
    `upstream dns: resolver-02 dexd to dns-01 Technitium API` (3663 packets at the start of the session and at removal)
    was removed over SSH as tank (`/ip firewall filter remove *38`); home-ops #1866 updated `router-baseline.md` and
    `upstream-dns.md`. Kept: `kv/ansible/resolver-02/wireguard-mikrotik` (the NixOS tunnel key), the rule `upstream dns:
    resolver-02 doco-cd to NAS OpenBao` (the NixOS agent's logins; its counter rose 96889 to 97011 after the boot) and
    `kv/admin/approle/resolver-02` (the new `secret_id`). The last references to the deleted paths, home-ops
    `docker/resolver-02/.doco-cd.yaml` and resolver-02's `dns-upstream` inventory entry (the playbook's doco-cd lookup),
    went with home-ops #1867.
- [x] resolver-01
  - [x] Configuration in this flake, evaluated and built in CI. 2026-12-22, #131: `scripts/flake-check.sh`
    logged `checking NixOS configuration 'nixosConfigurations.resolver-01'` and `all checks passed!`. Evaluated (`nix
    eval`): no warnings; `boot.loader.grub.devices` `["/dev/vda"]`; networkd `10-wan` matches `00:16:3c:d7:2b:b4` with
    `192.210.150.84/25` via `192.210.150.1` and Quad9; `wg-home` `10.254.53.2/32` with peer `gD4kVXvy…`,
    `Endpoint home-wan.greyrock.io:51831` and seven allowed IPs (niks3 `10.1.25.42/32` among them); Caddy binds
    `10.254.53.2` for `resolver-01.greyrock.io` and `status-resolver-01.greyrock.io`; Gatus title `Gatus (resolver-01)`;
    the firewall's extra rules are the geo-block drop first, then 53 and 443 on `wg-home` and 9100 and 4243 from
    `10.1.20.10`. The other four hosts' system derivations are the same on `main` and on the branch (`nix eval` of
    `config.system.build.toplevel.drvPath`: `g9dlhgi…-todds-desktop`, `lqj0zxm…-todds-workstation`,
    `mkcc44v…-tailscale-exit-01`, `4vp47px…-resolver-02`). `Flake check` run 8837 logged `hosts: resolver-01 resolver-02
    tailscale-exit-01 todds-desktop todds-workstation`, `built:
    /nix/store/k907bccmwl1b7a8i9nsham6y5zhbif4r-nixos-system-resolver-01-…` and `Uploading 25 paths … (754 already
    cached)`; `https://niks3.greyrock.io/k907bccmwl1b7a8i9nsham6y5zhbif4r.narinfo` answers 200.
  - [x] State copied off, installed, state restored. 2026-12-22, run by the agent as tank at the owner's go
    ([Install (step 16)](#install-step-16), runbook #132). Before anything stopped: Caddy's two paths, minted by the owner,
    differ by sha256 of `password`, `kid` and `hmac` from the Traefik ones and from resolver-02's, and Caddy's token lists
    the `greyrock.io` zone; the tunnel key gives `6bPbx796…`, as the Fedora host's `wg show`; main's system
    `k907bccm…` is in niks3 (200); dns-01 and dns-02 got `rcode 0 answers 2` from resolver-02. The owner minted the new
    `secret_id` and stored it in `kv/admin/approle/resolver-01` (1 old accessor saved, both files 36 bytes). `lsblk`:
    one disk, `vda` 35G. Docker stopped at 18:38:24 UTC (`inactive`). The state tar's sha256 was `1a077cea…` on the
    workstation and on dns-02, and all 265 files matched the Fedora checksums (`state matches`). nixos-anywhere
    (`--phases kexec,disko,install`) ended `installation finished!`, `### Done! ###`, exit 0. In the installer, reached
    with strict host-key checking against the Fedora host's key: `/mnt` `drwxr-xr-x`, `var/lib/private`,
    `var/lib/wireguard` and the AppRole directory `drwx------ root root`, the key and both AppRole files `-r-------- root
    root`, the 265 checksums equal again, `vda1` 1M `disk-main-boot`, `vda2` 4G swap, `vda3` 31G ext4. Rebooted at
    18:41:55; NixOS answered SSH at 18:42:17. The copies were deleted (`rm -v` on dns-02:
    `removed '/root/resolver-01-state.tar'`; the tmpfs directory, tar and sums on the workstation).
  - [x] Every service checked (home resolves through it, Gatus green, CrowdSec reads and reports, scraped, comin deploys).
    2026-12-22. At the first boot the tunnel never shook hands: systemd-networkd had resolved `home-wan.greyrock.io` to
    its AAAA record (`2602:107:…`; the VPS has only a link-local IPv6 address), and the OpenBao agent logged `dial tcp
    10.1.25.21:443: i/o timeout`, so the units waiting on secrets stayed `inactive`. `wg set wg-home peer … endpoint
    home-wan.greyrock.io:51831` (18:44:10) set the house's public address and every unit was `active` by 18:44:43; #133 made that
    permanent (`wg-home-endpoint`, in [resolver-02](#resolver-02)'s table), and after comin deployed it (`6c3959b`)
    `wg-home-endpoint` had `Result=success` on both resolvers with IPv4 endpoints and fresh handshakes. Its run at boot
    is not yet observed: neither resolver has rebooted since. The outage lasted about 6 minutes (18:38:24 to 18:44:15,
    when `technitium-settings` finished). Then: no failed units; the ten units of step 6 `active`; the OpenBao agent
    rendered every file; `countries-blocked` 23458 entries with its drop rule first; CrowdSec's sshd journal source read
    26 lines, `custom/gafam-asn` enabled, `cscli lapi status` logs in as `resolver-01`; on the cluster LAPI machine
    `resolver-01` (heartbeat 18:45:27) and bouncer `resolver_01` (pull 18:46:24). From dns-01 and dns-02,
    `scripts/dns-query.py cloudflare.com 10.254.53.2` gave `rcode 0 answers 2`. `https://resolver-01.greyrock.io/` and
    `https://status-resolver-01.greyrock.io/` answered `200` over HTTP/2, TLS 1.3 with `X25519MLKEM768`,
    `CN=*.greyrock.io`, issuer `C=US; O=Google Trust Services; CN=WR1`, valid to 2027-03-22. Gatus: every endpoint
    `true` with the carried-over history (50 results each). comin deployed `7555237` itself (`Deployment succeeded`,
    `Operation switch`, outpath `k907bccm…`, the closure CI cached); its first evaluation peaked at 924 MiB
    (`MemoryPeak` 969281536) with no swap in use. home-ops #1868 merged (comin scrape target): Prometheus has `up` 1 for
    `resolver-01.internal.greyrock.io:9100` and `:4243`, `comin_deployment_info{status="done"}` at `7555237`, and
    `probe_success` 1 for `dns_upstream` (`10.254.53.2:53`) and `wg_upstream`. public-edge's Gatus: `resolver-01 no
    public dns (tcp 53)`, `no public dns-over-tls (tcp 853)` and `not an open resolver (udp)` `true`.
  - [x] home-ops `docker/resolver-01` and `ansible/dns-upstream` removed in a PR (step 17). 2026-12-22, home-ops #1870
    (merged, `e9fce724`): before it, over SSH as tank, `resolver-01.vps.greyrock.io` showed `PRETTY_NAME="NixOS 27.05
    (Axolotl)"`, no `docker`, `dockerd`, `containerd` or `podman` binary, no `docker*` or `containerd*` unit files or
    units, no `/var/opt/doco-cd` or `/var/lib/docker` and no failed units, so removing the stack deleted nothing live.
    The PR removed `docker/resolver-01` and `ansible/dns-upstream` (no resolver is left on Fedora) and added resolver-01
    to `scripts/openbao/nixos_hosts.yaml` (`cluster/crowdsec`, `cluster/gatus`, `cluster/pushover`,
    `cluster/pushover-gatus`; `grep -rhoE 'secret "kv/data/[^"]+"' nixos/modules/` lists those four besides the
    `kv/hosts/${host}/` paths and the option's example); `host_policies.py --check` exited 0 after a write run that printed
    `7 host policies`, and against `main` `host-resolver-01.hcl` differs only in line 1, its header comment (`NixOS host
    resolver-01: what its OpenBao Agent reads (scripts/openbao/nixos_hosts.yaml).`). Docs updated: `docs/overview.md`,
    `docs/operations.md`, `docs/platform.md`, `docs/runbooks.md`, `docs/network/upstream-dns.md` (the VPS setup now
    describes the NixOS hosts), `docs/network/public-edge.md`, `docs/monitoring/README.md`, `docs/monitoring/alerting.md`,
    `scripts/openbao/README.md` and `docker/dns-01/README.md` (its reinstall linked the removed README for the EAB
    command); `grep -rn 'docker/resolver-01\|ansible/dns-upstream\|resolver-01.nmconnection'` finds nothing. All 7
    checks passed (`OpenBao host policies` among them; Kritika's first run ended `review incomplete, no findings` and
    passed on `@lab-assistant review`). After the merge, `sudo systemctl restart openbao-agent-host` (14:09:06 EST)
    logged `authentication successful` and `renewed auth token`, with no error or permission denial, and the host has
    no failed units.
  - [x] Cleaned up ([Cleanup checklist](#cleanup-checklist-every-host)). Done 2026-12-22 (steps 16 and 17): the owner revoked
    the Fedora Traefik's Cloudflare token (with it the API answers `9109 Invalid access token`, while Caddy's token still
    lists `greyrock.io`). The agent soft-deleted version 1 of `kv/hosts/resolver-01/google-trust-services-eab` and
    `kv/ansible/resolver-01/doco-cd` (18:51:10Z) and of `kv/hosts/resolver-01/cloudflare-traefik` (18:59:07Z); at 19:00
    the host had no failed units, the agent no errors in 5 minutes, home resolved through it, the console answered `200`
    and Gatus was all `true`. The owner then deleted the three paths' metadata (`bao kv metadata get` answers `No value
    found` for each) and destroyed the Fedora host's `secret_id`: `bao list auth/approle/role/resolver-01/secret-id`
    shows one accessor, and after `systemctl restart openbao-agent-host` the agent logged `authentication successful`, so
    it is the NixOS host's. `kv/hosts/resolver-01/` holds only `cloudflare-caddy`, `google-trust-services-eab-caddy` and
    `technitium`, `kv/ansible/resolver-01/` only `wireguard-mikrotik`. office-gw's `upstream dns: resolver-01 dexd to
    dns-01 Technitium API` (3672 packets at the start and at removal) was removed over SSH as tank (`/ip firewall filter
    remove *3A`); home-ops #1869 updated `router-baseline.md` and `upstream-dns.md` (`gen_office_gw.py` never had it).
    Kept: `kv/ansible/resolver-01/wireguard-mikrotik` (the tunnel key), `kv/hosts/resolver-01/technitium`, the rule
    `upstream dns: resolver-01 doco-cd to NAS OpenBao` (the NixOS agent's logins; its counter rose 98281 to 98286 after the
    boot) and `kv/admin/approle/resolver-01` (the new `secret_id`). The last references to the deleted paths, home-ops
    `docker/resolver-01` and `ansible/dns-upstream`, went with home-ops #1870 (step 17). Checked after it, with the
    agent's token: `bao kv list kv/hosts/resolver-01` gives `cloudflare-caddy`, `google-trust-services-eab-caddy` and
    `technitium` (all three read by the NixOS host's templates, `kv/data/hosts/${host}/…`, rendered to `caddy-env` and
    `technitium-admin` in `/run/secrets`), `bao kv list kv/ansible/resolver-01` only `wireguard-mikrotik` (the tunnel key
    the install runbook places), and `bao kv metadata get` answers `No value found` for the three deleted paths. No
    webhook could reach the old doco-cd: its compose published no port (`HTTP_PORT` 8880 only inside the container)
    and polled the GitHub mirror, and the NixOS host listens publicly only on SSH (`ss -tlnp`: 22, with 53 and 443 on
    the tunnel address and 9100 and 4243 behind the firewall); tank cannot list home-ops hooks (`GET …/hooks`: 403). Originally found 2026-12-22: `kv/hosts/resolver-01/`
    `cloudflare-traefik` (Cloudflare token: revoke), `google-trust-services-eab` and `technitium` (kept: the NixOS host
    reads it); `kv/ansible/resolver-01/` `doco-cd` (goes) and `wireguard-mikrotik` (kept: the tunnel key); the Fedora
    `secret_id`; office-gw rules `upstream dns: resolver-01 dexd to dns-01 Technitium API` (unused since dexd left the
    resolvers: remove) and `upstream dns: resolver-01 doco-cd to NAS OpenBao` (kept: the NixOS agent logs in through
    it); home-ops `ansible/dns-upstream` (removed with `docker/resolver-01`, no resolver being left on Fedora).
- [x] dns-02 (Kea moves to the stable series here; it is not rolled back under doco-cd first; ticked in step 25, when
  home-ops #1880 removed `ansible/dns`, the last part its items left open)
  - [x] Configuration in this flake, evaluated and built in CI. 2026-12-22, #136: `scripts/flake-check.sh` logged
    `checking NixOS configuration 'nixosConfigurations.dns-02'` and `all checks passed!`. Evaluated (`nix eval`): no
    warnings; NetworkManager off; networkd `10-wan` matches `48:21:0b:5a:4a:ef` with `10.1.20.25/24`, `10.1.20.30/24`
    (`AddPrefixRoute=false`), a default route via `10.1.20.1` with `PreferredSource=10.1.20.25`, DNS `10.1.20.23` and
    `10.1.20.25`, NTP `10.1.20.16` to `.19`; the firewall opens TCP 22, 53, 80, 443 and UDP 53, 67, admits 53443 from
    `10.1.20.23` and 8005 from `10.1.20.23` and `10.1.20.29`, and 9100, 9633 and 4243 from the three cluster nodes; Kea's
    `/etc/kea/dhcp4-server.conf` is `/var/lib/kea/kea-dhcp4.conf`; kea-sync has `KEA_INTERFACE` `enp85s0/10.1.20.30`,
    `KEA_SERVER_NAME` `dns-02`, `LISTEN` `10.1.20.30:8090`; the agent renders `kea-sync-env` and `traefik-env`; no
    home-manager users; the LTS kernel. Traefik's static and dynamic TOML were built and read (entry points on
    `10.1.20.25:80` and `:443`, the `gts` resolver with the EAB placeholders envsubst fills, the two routers). With
    `dnsSync` switched on through `extendModules` (not committed) the system evaluates, with router
    `dns-02-dns-sync.greyrock.io` and `LISTEN` `10.1.20.25:8091`. The other five hosts' system derivations are the same
    on `main` (368b2ce) and on the branch (`nix eval` of `config.system.build.toplevel.drvPath`:
    `g9dlhgi…-todds-desktop`, `lqj0zxm…-todds-workstation`, `mkcc44v…-tailscale-exit-01`, `0svljpd…-resolver-01`,
    `h3884si…-resolver-02`). `Flake check` run 8873 logged `hosts: dns-02 resolver-01 resolver-02
    tailscale-exit-01 todds-desktop todds-workstation`, `built:
    /nix/store/cs5833myfjpchsvmgakjf6jgnfpdya33-nixos-system-dns-02-…` and `Uploading 48 paths … (709 already cached)`,
    that system among them; `https://niks3.greyrock.io/cs5833myfjpchsvmgakjf6jgnfpdya33.narinfo` answers 200.
  - [x] Names at home from a DNSEndpoint instead of dexd. 2026-12-22, home-ops #1871 (merged `db14eb6b`: `dexd.enabled`
    removed from dns-02's Traefik) and #1872 (merged `70f4a8f0`: DNSEndpoint `dns-hosts`, label `dns-scope: internal`,
    in `kubernetes/apps/network/external-dns/technitium/`). doco-cd polls the GitHub mirror, so the first `docker restart
    doco-cd` still saw the old commit; after the mirror had it, a second restart relabelled Traefik and dexd logged
    `deleted=2` (19:42:33Z), after which `dig @10.1.20.23` answered nothing for `dns-02.greyrock.io`,
    `dns-02-kea-sync.greyrock.io` or their `a-` TXT records. After #1872 (Flux `externaldns-technitium` reconciled)
    dns-01 and dns-02 answer `10.1.20.25` for both names, with TXT `k8s.main.a-<name>`
    `external-dns/resource=crd/network/dns-hosts`. The dexd stack stays in `docker/dns-02` until it is removed.
  - [x] State copied off, installed, state restored. 2026-12-22, run by the agent as tank at the owner's go
    ([Install (step 19)](#install-step-19)). The owner minted the new `secret_id` (1 old accessor saved; `role_id` and
    `secret_id` 36 bytes each). Before the stop, `dig @10.1.20.23` answered `cloudflare.com` and
    `dns-02.internal.greyrock.io` and dns-01's Kea was `hot-standby` (scope `dns-01`). Docker stopped at 14:46:15 EST
    (`inactive`; one disk, `sda` 745.2G, serial `PHWL52240391800RGN`). The tar (254791680 bytes, 340 files) had sha256
    `fb4b1283…` on dns-01 and on the workstation; unpacked, all 340 files matched the Fedora checksums, and again in
    the installer (`state matches`), with `var/lib/private`, its two directories, `var/lib/traefik` and the AppRole
    directory `drwx------` and the AppRole files `-r-------- root root`. nixos-anywhere (kexec, disko, install) ended
    `installation finished!`, exit 0, with the system `cs5833my…-nixos-system-dns-02` (CI's, from niks3); the kexec
    installer kept `10.1.20.25`. Rebooted at 14:49:44; NixOS answered SSH at 14:50:20. The copies were deleted (`rm -v`
    on dns-01: `removed '/root/dns-02-state.tar'`; the tmpfs tree, the tar and its checksum files on the workstation).
  - [x] Every service checked (DNS and DHCP answer, the Technitium cluster and Kea HA back, Traefik's names, scraped,
    comin deploys). 2026-12-22, after the first boot: `systemctl --failed` empty; `systemd-networkd`,
    `openbao-agent-host`, `technitium-dns-server`, `kea-dhcp4-server`, `kea-sync`, `traefik`,
    `prometheus-node-exporter`, `prometheus-smartctl-exporter` and `comin` all `active`; `enp85s0` has `10.1.20.25/24`
    and `10.1.20.30/24`; the agent logged `authentication successful` (from `10.1.20.25`) and rendered `traefik-env` and
    `kea-sync-env`; kea-sync logged `listening on 10.1.20.30:8090`. `dig @10.1.20.25` answers `cloudflare.com`,
    `dns-01.internal.greyrock.io` (`10.1.20.23`) and `dns-02.greyrock.io` (`10.1.20.25`). `scripts/kea-command.py
    ha-heartbeat` gave `hot-standby` on dns-01 (scope `dns-01`) and on dns-02 (no scope) at 14:50:36. dns-01's
    `admin/cluster/state` shows `dns-02.dns.internal.greyrock.io Secondary Connected`, `lastSeen` 19:50:22Z, with no
    Update IP Address needed. Traefik first served its default certificate (`acme.json` root-owned, the tmpfiles rule
    refused: [Install (step 19)](#install-step-19), step 8); after `chown traefik:traefik` and a restart,
    `https://dns-02.greyrock.io/` answers `HTTP/2 200`, TLS 1.3 with `X25519MLKEM768`, subject `CN=*.greyrock.io`, issuer
    `O=Google Trust Services`, expire date `Mar 12 16:46:37 2027 GMT` (the carried-over certificate), and Traefik logs no
    `ERR` since. NetBox's `kea-sync dns-02` webhook: with `tcpdump -i lo 'tcp src port 8090'` running, creating and
    deleting `198.51.100.1/32` (NetBox IP 193) gave `HTTP/1.0 202 Accepted` twice. comin deployed `main` (`0671b83`,
    `cs5833my…`). home-ops #1873 (merged `197bd64d`) added `dns-02.internal.greyrock.io:4243` to the `comin` scrape
    config; Prometheus has `up` 1 for `dns-02.internal.greyrock.io:9100`, `:9633` and `:4243`,
    `comin_deployment_info{commit_id="0671b83…",status="done"}`, and blackbox `probe_success` 1 for `10.1.20.25:53`
    (`dns_home`, `dns_home_public`).
  - [x] Caddy replaces Traefik (step 20, Decisions). Configuration, #139, 2026-12-22: `nixos/modules/dns/default.nix` runs
    `services.caddy` with `pkgs/caddy-cloudflare` and secret `caddy-env`; Traefik, its `acme.json` tmpfiles rule and
    `traefik-env` are gone, and dns-sync's route is a `mySystem.dns.webhooks` entry (`mySystem.internalCaddy.sites` since 2026-12-23). `scripts/flake-check.sh` logged
    `checking NixOS configuration 'nixosConfigurations.dns-02'` and `all checks passed!`; `scripts/flake-build.sh dns-02`
    built `/nix/store/lipwdzqaqvh281b3yfa1npfn5q1g4msr-nixos-system-dns-02-…`. Evaluated: `services.traefik.enable`
    false, no tmpfiles rule naming Traefik or Caddy, secrets `caddy-env` (units `caddy.service`) and `kea-sync-env`, TCP
    22, 53, 80 and 443 open. The generated Caddyfile was read: `default_bind 10.1.20.25`, the Google Trust Services
    directory with `acme_eab`, `key_type p384`, protocols `h1 h2`, and one `*.greyrock.io` site with the Cloudflare DNS
    challenge, `protocols tls1.3`, `curves x25519mlkem768 x25519 secp256r1`, `dns-02.greyrock.io` to `10.1.20.25:5380`,
    `dns-02-kea-sync.greyrock.io` with `path /hook` to `10.1.20.30:8090`, anything else `abort`. `caddy adapt --validate`
    (the built `caddy-2.11.9` with the plugin, stand-in values for the three variables; the plugin refuses a stand-in
    token that does not look like one) exits 0 with one server on `10.1.20.25:443`. With `dnsSync` switched on through
    `extendModules` (not committed) the site also routes `dns-02-dns-sync.greyrock.io` `/hook` to `10.1.20.25:8091`. The
    other five hosts' system derivations are the same on `main` (f0bc600) and on the branch (`nix eval` of
    `config.system.build.toplevel.drvPath`: `0svljpd…-resolver-01`, `h3884si…-resolver-02`, `mkcc44v…-tailscale-exit-01`,
    `g9dlhgi…-todds-desktop`, `lqj0zxm…-todds-workstation`); dns-02's moved from `828anmz…` to `zj86a16…`.
    Secrets: the owner created the Cloudflare token `caddy - dns-02` and the EAB key (`gcloud publicca
    external-account-keys create`) into `kv/hosts/dns-02/cloudflare-caddy` and `google-trust-services-eab-caddy`
    (version 1 each, custom metadata `issuer`, `name`, `used_by` set); by sha256, none is empty and `password`, `kid`
    and `hmac` each differ from `kv/hosts/dns-02/cloudflare-traefik`, `google-trust-services-eab` and both resolvers'
    Caddy paths. The new token lists `greyrock.io` and reads its DNS records at the Cloudflare API (`/user/tokens/verify`
    answers `Invalid API Token` for it, as for any token not owned by a user, so the zones endpoint is the check).
    `Flake check` run 8893 logged `hosts: dns-02 resolver-01 resolver-02 tailscale-exit-01 todds-desktop
    todds-workstation`, `built: /nix/store/lipwdzqaqvh281b3yfa1npfn5q1g4msr-nixos-system-dns-02-…` and `Uploading 23
    paths … (733 already cached)`. Deployed: after `systemctl restart comin`, comin built `87f75e4` and switched at
    15:07:42 EST (`switch successfully terminated`; user and group `traefik` removed, `caddy` and
    `openbao-secret-caddy-env` started); `comin status` shows `Deployment succeeded`, outpath `lipwdzqa…`. Then:
    `systemctl --failed` empty; `caddy`, `openbao-agent-host`, `technitium-dns-server`, `kea-dhcp4-server` and `kea-sync`
    `active`; `traefik.service` not found; Caddy listens on `10.1.20.25:80` and `:443` only. From the workstation,
    `https://dns-02.greyrock.io/` answers `HTTP/2 200`, TLS 1.3 with `X25519MLKEM768`, subject `CN=*.greyrock.io`,
    issuer `C=US; O=Google Trust Services; CN=WR1`, expire date `Mar 22 19:07:56 2027 GMT` (a new certificate on Caddy's
    own account); `http://dns-02.greyrock.io/` gives `308` to HTTPS; `--tls-max 1.2` is refused; another path on the
    kea-sync name is reset; a GET of `/hook` reaches kea-sync (`503`, its answer to any GET but `/healthz`, `via: 1.0
    Caddy`). NetBox's `kea-sync dns-02` webhook: with `tcpdump -i lo 'tcp src port 8090'` running, creating and deleting
    `198.51.100.1/32` (NetBox IP 194) gave `HTTP/1.0 202 Accepted` twice. `scripts/kea-command.py ha-heartbeat` gave
    `hot-standby` on dns-01 (scope `dns-01`) and dns-02 (no scope) at 20:09:51Z; dns-01's `admin/cluster/state` shows
    `dns-02.dns.internal.greyrock.io Secondary Connected`, `lastSeen` 20:09:52Z.
  - [x] Cleaned up ([Cleanup checklist](#cleanup-checklist-every-host)) for the install (step 19); the Traefik
    secrets follow with Caddy (step 20). 2026-12-22: in dns-01's Technitium, as `admin`, `/api/admin/sessions/delete`
    removed `dexd-dns-02` (partial token `9d7a3992…`, `status ok`); `/api/admin/sessions/list` then lists only
    `dexd-nas` and `dexd-dns-01` for `dexd`, and the old token answers `invalid-token` at `/api/user/profile/get`. The
    agent soft-deleted version 1 of `kv/hosts/dns-02/technitium-dexd` and `kv/ansible/dns-02/doco-cd` (19:53:56Z); at
    19:55Z dns-02 had no failed units, `openbao-agent-host` no warnings in 15 minutes, both `/run/secrets` files
    rendered, DNS answering, the console `200` and Kea `hot-standby`. The owner then deleted both paths' metadata (`bao
    kv metadata get` answers `No value found` for each; `kv/ansible/dns-02/` is empty) and destroyed the Fedora host's
    `secret_id` by its saved accessor: `bao list auth/approle/role/dns-02/secret-id` shows one accessor, and after
    `systemctl restart openbao-agent-host` the agent logged `authentication successful` (14:56:40), so it is the NixOS
    host's. office-gw: `/ip firewall filter` and `nat print count-only where comment~"dns-02"` both give 0. No webhook
    could reach the old doco-cd (the NixOS host listens only on SSH, DNS, Traefik, Technitium, Kea, kea-sync and the
    exporters, `ss -tlnp`). Kept: `kv/hosts/dns-02/cloudflare-traefik` and `google-trust-services-eab` (Traefik reads
    them until Caddy replaces it in step 20, which revokes and deletes them), `kv/hosts/dns-02/kea-sync` (kea-sync's
    NetBox token and webhook secret), `kv/shared/technitium` (dns-01 and the cluster), `kv/admin/approle/dns-02` (the
    new `secret_id`). home-ops `docker/dns-02` still names the deleted paths until step 21 removes it; nothing runs it.
    Step 20 (Caddy), 2026-12-22: the owner revoked the Traefik Cloudflare token in the Cloudflare dashboard; its value
    (`kv/hosts/dns-02/cloudflare-traefik` `password`) then answers `Invalid access token` at `/zones?name=greyrock.io`,
    and Caddy's token still lists `greyrock.io`. The EAB key needs nothing outside OpenBao. `git grep` of both
    repositories for the two paths finds only home-ops `docker/dns-02/.doco-cd.yaml` (not run; step 21 removes it). The
    agent soft-deleted version 1 of `kv/hosts/dns-02/google-trust-services-eab` (20:10:27Z) and `cloudflare-traefik`
    (20:10:32Z); after `systemctl restart openbao-agent-host` (`authentication successful`, no errors) dns-02 had no
    failed units, the five services `active`, `/run/secrets` holding only `caddy-env` and `kea-sync-env`, the console
    `200` and DNS answering. The owner then deleted both paths' metadata: `bao kv metadata get` answers `No value found`
    for each, and `bao kv list kv/hosts/dns-02` gives `cloudflare-caddy`, `google-trust-services-eab-caddy` and
    `kea-sync`. On dns-02, `rm -rv` removed `/var/lib/traefik` (20K, the carried-over `acme.json`) and the stale
    `/run/secrets/traefik-env` (the agent's last render; nothing removes a file whose template is gone).
  - [x] home-ops `docker/dns-02` removed in a PR (step 21; `ansible/dns` stays until dns-01 is converted). 2026-12-22,
    home-ops #1875 (merged `8e2458df`): removed `docker/dns-02` and dns-02 from `ansible/dns/inventory.yaml`, added
    `dns-02: []` to `scripts/openbao/nixos_hosts.yaml` (`grep -rhoE 'secret "kv/data/[^"]+"' nixos/modules/dns/
    nixos/hosts/dns-02/` lists only `kv/data/hosts/${host}/…`), and let `host_policies.py` accept an empty list.
    `host_policies.py --check` passed locally and in CI (`Lint / OpenBao host policies` success, with Docs check,
    yamllint, actionlint, Konflate `No rendered changes` and Kritika). `host-dns-02`'s header now names
    `nixos_hosts.yaml`, and the generated file drops `kv/data/shared/technitium`, which only the Fedora stack's
    `TECHNITIUM_ADMIN_PASSWORD` read (`nixos/modules/dns/default.nix` does not), so the grants are not unchanged: the
    owner reapplies it (`scripts/openbao/apply.py policies`; the agent's token gets 403 on `sys/policies/acl`). Docs
    naming `docker/dns-02` updated in the same PR (`docker/dns-01/README.md`, `docs/{README,operations,overview,platform,
    runbooks}.md`, `scripts/openbao/README.md`, the add-docker-app skill). Cleanup checklist for what `docker/dns-02`
    read: `kv/hosts/dns-02/cloudflare-traefik`, `technitium-dexd`, `google-trust-services-eab` and
    `kv/ansible/dns-02/doco-cd` answer `No value found` (`bao kv metadata get`; removed in steps 19 and 20);
    `kv/hosts/dns-02/kea-sync` stays (read by `nixos/modules/dns/default.nix`), `kv/shared/technitium` stays (home-ops
    `docker/dns-01/.doco-cd.yaml` reads it); `bao kv list kv/hosts/dns-02` gives `cloudflare-caddy`,
    `google-trust-services-eab-caddy` and `kea-sync`. After the merge, on dns-02 at 15:18:43 EST,
    `systemctl restart openbao-agent-host` logged `authentication successful`, no errors; no failed units;
    `/run/secrets/caddy-env` and `kea-sync-env` present; `caddy`, `kea-sync`, `kea-dhcp4-server` and
    `technitium-dns-server` active.
- [x] dns-01 (with the OpenBao unseal bootstrap, run by the owner)
  - [x] Install runbook ([Install (step 23)](#install-step-23)). 2026-12-22, read as tank over SSH and the APIs,
    changing nothing: `nix eval` of dns-01's `toplevel.outPath` on `main` (`9d16e59`) gives
    `85jm1f54sq48c5zzb8dc5mkzkil8ka36-nixos-system-dns-01-…`, whose narinfo answers 200 in niks3; `lsblk` shows one disk,
    `sda` 745.2G, serial `PHWL4343005F800RGN`; `sudo du -sh` of the volumes gives `02-technitium_config` 1.0G,
    `05-kea_leases` 16K, `05-kea_config` 36K, `openbao-unseal_data` 424K (`vault.db`, `raft/raft.db`; `docker inspect
    openbao-unseal` mounts it at `/openbao/file`, the Raft `path` in `config.hcl`); `scripts/kea-command.py
    ha-heartbeat` gives `hot-standby` on dns-01 (scope `dns-01`) and dns-02 at 20:37:50Z; `admin/cluster/state` shows
    dns-02 `Secondary Connected` from dns-01 and dns-01 `Primary Connected` from dns-02; the unlocker's
    `sys/seal-status` is `sealed false`, `static`, `2.7.4`, the NAS OpenBao's `sealed false`, `transit`. The locked
    nixpkgs has OpenBao 2.7.3 (`nix eval`); the 2.7.4 changelog lists no storage change (its items are under
    [dns-01](#dns-01)). dns-01's names are dexd's (TXT `a-<name>`, owner `dexd-dns-01`) and `dns-01.greyrock.io` is
    external-dns's own Technitium address (`TECHNITIUM_URL` in home-ops
    `kubernetes/apps/network/external-dns/technitium/helmrelease.yaml`), so the runbook has external-dns adopt them
    (step 4) instead of the delete-then-add used for dns-02; the ownership TXT is copied from dns-02's
    (`zones/records/get`, `characterStringsBase64`), and the record API's parameters are from Technitium's
    `APIDOCS.md`; none of these writes has been run. dexd v2.0.1's source deletes nothing on SIGTERM. NetBox has the
    event rules `dns-sync dns-01` (IP addresses and services) and `kea-sync dns-01` (IP addresses). Nothing was
    installed.
  - [x] Configuration in this flake (step 22, [dns-01](#dns-01)). 2026-12-22: `nixos/hosts/dns-01/` on the dns role with
    `dnsSync` and the new traits `netboot`, `technitiumBackup` and `openbaoUnseal`, and `pkgs/netbootxyz-snponly`
    (the release's file, sha256 `8ccb8ca9…`, equal to the one the container serves). `scripts/flake-check.sh` logged
    `checking NixOS configuration 'nixosConfigurations.dns-01'` and `all checks passed!`; `scripts/flake-build.sh dns-01`
    built `/nix/store/85jm1f54sq48c5zzb8dc5mkzkil8ka36-nixos-system-dns-01-…`. The other six hosts' system derivations
    are the same on `main` (0caee7d) and on the branch (`nix eval` of `config.system.build.toplevel.drvPath`:
    `zj86a16…-dns-02`, `0svljpd…-resolver-01`, `h3884si…-resolver-02`, `mkcc44v…-tailscale-exit-01`,
    `g9dlhgi…-todds-desktop`, `lqj0zxm…-todds-workstation`). The evaluated firewall, secrets and webhooks and the
    container smoke test of the TFTP server and OpenBao are under [dns-01](#dns-01). Secrets: the owner created the
    Cloudflare token `caddy - dns-01` and the EAB key into `kv/hosts/dns-01/cloudflare-caddy` and
    `google-trust-services-eab-caddy` (version 1 each, custom metadata `issuer`, `name`, `used_by` read back); by
    sha256 none is empty, `password` differs from `kv/hosts/dns-01/cloudflare-traefik` and the `cloudflare-caddy` of
    dns-02, resolver-01 and resolver-02, and `kid` and `hmac` each differ from `kv/hosts/dns-01/google-trust-services-eab`
    and the other three hosts' `google-trust-services-eab-caddy`. The new token lists `greyrock.io` at
    `/zones?name=greyrock.io`. The owner also revoked the Fedora Traefik's token (`cloudflare-traefik`): its value
    answers `Invalid access token` there. That Traefik's certificate (`CN=*.greyrock.io`, Google Trust Services) expires
    `Mar 12 17:32:07 2027 GMT`, so it needs no renewal before the install; the path stays until home-ops `docker/dns-01`
    no longer names it (doco-cd resolves it on each deploy), then goes in the cleanup. Nothing was installed.
  - [x] Names at home adopted by external-dns from dexd (steps 2 and 4). 2026-12-22, home-ops #1877 (merged `2f139c54`,
    CI green: lint, labeler, Docs check, Konflate, Kritika) added `dns-01.greyrock.io`, `dns-01-dns-sync.greyrock.io`
    and `dns-01-kea-sync.greyrock.io` (A `10.1.20.23`) to the DNSEndpoint `dns-hosts`; after `flux reconcile ks
    externaldns-technitium` each name still answered `10.1.20.23` with dexd's TXT and no `k8s.main.a-` record
    (external-dns: `All records are already up to date`). Pre-checks before step 1 (20:50 to 20:51Z) matched the readings
    under [Install (step 23)](#install-step-23): `85jm1f54…` on `main` (`5a2d643`, docs only since `9d16e59`) with
    narinfo 200, the disk, the four volumes, Kea `hot-standby` on both, the cluster Connected both ways, the unlocker
    `sealed false` `static` `2.7.4`, the NAS `sealed false` `transit`. Step 4: `docker stop doco-cd dexd` (both `Exited
    (0)`), then in dns-01's Technitium every `zones/records/add` of the `k8s.main.a-` TXT (copied from dns-02's) and
    every `delete` of dexd's `a-` TXT and of `dns-01-netboot` (A and TXT) answered `ok`. After `rollout restart
    deploy/externaldns-technitium`, on `10.1.20.23` and `10.1.20.25` the three names answer `10.1.20.23` with only
    `"heritage=external-dns,external-dns/owner=main,external-dns/resource=crd/network/dns-hosts"`,
    `dns-01-netboot.greyrock.io` answers nothing, and external-dns logged only `All records are already up to date`.
  - [x] State copied off, installed, state restored. 2026-12-22, run by the agent as tank at the owner's go (steps 1
    and 5 to 8). The owner minted the new `secret_id` (1 old accessor saved; `role_id` and `secret_id` 36 bytes each)
    and wrote the unlocker's three files from 1Password; their sha256 equal the Fedora host's (`unlocker files match`),
    `static.key` 64 bytes, modes 700/400. Docker stopped at 15:57:52 EST (`inactive`; `lsblk` one disk `sda` 745.2G,
    serial `PHWL4343005F800RGN`); the tar (1.1G, 341 files) has sha256 `2ea63d44…` on the workstation and on dns-02;
    unpacked, `state matches` against the Fedora checksums. nixos-anywhere ended `installation finished!` at 16:01:54
    with `85jm1f54…-nixos-system-dns-01` (11 paths from niks3; the workstation built 51 small configuration
    derivations, same outpath). In the installer the directory modes were as expected and both `state matches` and
    `unlocker files match` printed; reboot at 16:02:48, SSH back at 16:03:18. `/run/current-system` is `85jm1f54…`.
  - [x] Every service checked (DNS and DHCP, the Technitium cluster and Kea HA back, Caddy, the unlocker and the NAS's
    path to it, the backup, webhooks, TFTP, scraped, comin deploys). 2026-12-22, steps 9 to 13: no failed units;
    `systemd-networkd`, `openbao-agent-host`, `technitium-dns-server`, `kea-dhcp4-server`, `kea-sync`, `dns-sync`,
    `caddy`, `netboot-tftp`, `openbao`, both exporters, `comin` and `technitium-backup.timer` `active`; `10.1.20.23`
    and `10.1.20.29` on `enp85s0`; `authentication successful` once; `/run/secrets` holds `caddy-env`, `dns-sync-env`,
    `kea-sync-env`, `technitium-backup-env`. kea-sync logged only `listening on 10.1.20.29:8090` (it logs a sync only
    when the configuration it builds differs from the one carried over, as on dns-02), dns-sync `listening on
    10.1.20.23:8091`. `dig @10.1.20.23` answers `cloudflare.com`, `dns-02.internal.greyrock.io` (`10.1.20.25`) and
    `dns-01.greyrock.io` (`10.1.20.23`). Kea `hot-standby` on dns-01 (scope `dns-01`) and dns-02 at 21:03:58Z;
    dns-02 shows dns-01 `Primary Connected` (21:03:55Z) and dns-01 shows dns-02 `Secondary Connected`. The console
    answers `HTTP/2 200` over TLS 1.3 with `X25519MLKEM768`, `CN=*.greyrock.io`, Google Trust Services `WR1`,
    expiring `Mar 22 20:03:30 2027 GMT` (Caddy's own). The outage lasted about 5 min 25 s (15:57:52 to 16:03:17). The
    unlocker answers `{"sealed":false,"type":"static","version":"2.7.3","storage_type":"raft","initialized":true}`
    and logged `unsealed with stored key`, no error; the owner's `backup.sh now` on the NAS printed `unlocker
    certificate valid until 2036-12-13 21:41:23 UTC` and uploaded its snapshot, and Prometheus shows
    `openbao_unseal_tls_not_after_seconds` for `nas.internal.greyrock.io:9100`. `technitium-backup` ended
    `Result=success`, `ExecMainStatus=0`, uploaded `dns-01-20261222T210557Z.zip.age` (35095258 bytes) and wrote
    `technitium_backup_last_success_timestamp_seconds` `1797973579`, which Prometheus reads. NetBox `198.51.100.1/32`
    created and deleted: four `HTTP/1.0 202 Accepted` on `lo` from 8090 and 8091. TFTP from the workstation (VLAN
    10): `tftp -m binary` got `netboot.xyz-snponly.efi` with sha256 `8ccb8ca9…` and `netboot-tftp` logged `sent … to
    10.1.10.15` (tftp-hpa's default netascii mode changes the bytes, so step 11 now says `-m binary`). `comin status`:
    `Deployment succeeded` at `5a2d643`. home-ops #1878 (merged `daea0acd`, CI green) added
    `dns-01.internal.greyrock.io:4243` to the `comin` scrape config; Prometheus then gave `up` 1 for `:9100`, `:9633`,
    `:4243` and `10.1.20.23:9201` (`job="openbao"`), `vault_core_unsealed{openbao="unlocker"}` 1,
    `comin_deployment_info` `status="done"` at `5a2d6431…`, and `probe_success` 1 for `10.1.20.23:53` (`dns_home`,
    `dns_home_public`).
  - [x] Cleaned up ([Cleanup checklist](#cleanup-checklist-every-host)). 2026-12-22, step 14: in dns-01's Technitium,
    `admin/sessions/delete` of `dexd-dns-01` answered `ok`; `admin/sessions/list` then lists only `dexd-nas` for
    `dexd` (the user stays for the NAS) beside `dns-sync` and `technitium-backup`, and the old token answers
    `invalid-token` at `/api/user/profile/get`. The Fedora Traefik's Cloudflare token answers `Invalid access token`.
    The running agent's config (`host.json` and its templates) reads only `kv/hosts/dns-01/` `cloudflare-caddy`,
    `cloudflare-r2-technitium-backups`, `google-trust-services-eab-caddy`, `kea-sync`, `netbox-dns-sync`,
    `technitium-backup`, `technitium-backups-age` and `technitium-dns-sync`; every one stays. The agent soft-deleted
    `kv/hosts/dns-01/technitium-dexd`, `cloudflare-traefik`, `google-trust-services-eab` and
    `kv/ansible/dns-01/doco-cd` (only home-ops `docker/dns-01/.doco-cd.yaml` named them, and its doco-cd is gone),
    then proved it safe: `systemctl restart openbao-agent-host` with no errors and `authentication successful`, no
    failed units, the four `/run/secrets` files present, DNS and the console (200) answering, both webhooks reachable
    (`403` to an unsigned POST), Kea `hot-standby`. The owner hard-deleted the four (`bao kv metadata get` answers
    `No value found` for each; `bao kv list kv/hosts/dns-01` gives exactly the eight above) and destroyed the Fedora
    `secret_id` by accessor; `bao list auth/approle/role/dns-01/secret-id` lists one accessor, and after another
    restart the agent logged `authentication successful` with the new one. `kv/shared/technitium` stays (the
    Technitium `admin` login `tech` uses). office-gw: `/ip firewall filter print stats where comment~"dns-01"` lists
    nothing; the `dns: … to dns-01` NAT rules stay, and a query from the workstation to `9.9.9.9` over UDP and TCP
    raised their counters (masquerade 126613 to 126614 and 75 to 76, dst-nat 128143 to 128144 and 80 to 81). No
    doco-cd listens on dns-01 (`ss -tlnp`). DNS: `dns-01-netboot.greyrock.io` removed (step 4). The `kv/admin/approle/dns-01`
    version written in step 1 is the new `secret_id`'s record.
  - [x] home-ops `docker/dns-01` and `ansible/dns` removed in a PR (step 25, [Install (step 23)](#install-step-23), step 15).
    2026-12-22, home-ops #1880 (merged `23158e14`): removed `docker/dns-01` and `ansible/dns` (the last dns host) and
    added `dns-01: []` to `scripts/openbao/nixos_hosts.yaml`. dns-01 reads only `kv/hosts/dns-01/`: `grep -rhoE 'secret
    "kv/data/[^"]+"' nixos/modules/ nixos/hosts/dns-01/` gives only `kv/data/hosts/${host}/…` for the dns traits (the
    `kv/cluster/` paths are `resolver.nix`'s and `crowdsec.nix`'s, traits dns-01 does not have;
    `kv/data/hosts/dns-01/technitium` is the option example in `openbao-agent.nix`), and the running agent's `host.json` and templates on dns-01 read exactly the eight
    `kv/data/hosts/dns-01/` paths under [dns-01](#dns-01). `host_policies.py --check` passed locally and in CI;
    `host-dns-01` now names `nixos_hosts.yaml` and grants only `kv/data/hosts/dns-01/*` (it dropped
    `kv/data/shared/technitium`). The still-true parts of `docker/dns-01/README.md` moved to the new home-ops
    `docs/network/dns-dhcp.md`, rewritten for the NixOS units, and every reference to `docker/dns-01`, `ansible/dns` or
    netboot.xyz's container now points there or here (`docs/{README,operations,overview,platform,runbooks}.md`,
    `docs/backups/README.md`, `docs/monitoring/alerting.md`, `docs/network/{netbox,router-baseline}.md`,
    `docker/nas/README.md` and `07-openbao/config.hcl`, `scripts/openbao/README.md`, `.renovaterc.json5`, the
    `openbao.yaml` and `technitium-backup.yaml` alert comments with `alert-tests.yaml`, `scrapeconfigs/openbao.yaml`,
    the external-dns HelmRelease's "use the Traefik routes" comment, the `dns-hosts` DNSEndpoint's comment);
    `unlocker-init.sh` runs `bao` on the host (and `jq` in place of `python3`, which dns-01 lacks; both on its PATH),
    `unlocker-restore-check.sh` takes the NAS OpenBao's image. `git grep` for `docker/dns-01`, `ansible/dns`,
    `netbootxyz` and `09-openbao-unseal` then finds only this repository's package name in the new doc. CI green:
    Docs check, Labeler, actionlint, yamllint, OpenBao host policies, Konflate, Kritika (its one finding, that the
    certificate re-issue does not reinstall `static.key`, is not a defect: a re-issue does not change that key, which
    stays in `/var/lib/openbao-unseal/`). The owner's `scripts/openbao/apply.py policies` from `23158e14` printed
    `== policies: no change` and `policies: applied`, so the live `host-dns-01` equals the generated file. After it, on
    dns-01, `systemctl restart openbao-agent-host` logged `authentication successful` (16:28:39 EST) and no error or
    `denied`; no failed units; `/run/secrets` holds `caddy-env`, `dns-sync-env`, `kea-sync-env` and
    `technitium-backup-env` (root, 0400). The agent writes only changed files, so to see a fresh render the agent
    removed `/run/openbao-agent/staging/dns-sync-env` and restarted the agent: at 16:29:16 it logged `authentication
    successful`, wrote the staging file and `/run/secrets/dns-sync-env` again with the same sha256 as before, and
    `dns-sync` restarted (`listening on 10.1.20.23:8091`). Cleanup checklist for what `docker/dns-01` and the playbook
    read (`external_secrets`, the playbook's `kv:kv:ansible/{{ inventory_hostname }}/doco-cd`): `kv/hosts/dns-01/`
    `cloudflare-traefik`, `google-trust-services-eab`, `technitium-dexd` and `kv/ansible/dns-01/doco-cd` answer `No
    value found` (`bao kv metadata get`; removed in step 14), `kv/ansible/` has no `dns-01/`, and `bao kv list
    kv/hosts/dns-01` gives the eight the NixOS host reads; `kv/shared/technitium` stays (the Technitium `admin` login
    `tech` uses), `kv/admin/approle/dns-01` stays (the NixOS host's AppRole record). Nothing was left to soft-delete.
- [x] public-edge
  - [x] Install runbook ([Install (step 28)](#install-step-28), step 27). 2026-12-22, read as tank, changing nothing:
    over SSH on port 22222 the Fedora host shows one disk `vda` 35G, Docker's containers and volumes, the 10 files of
    `03-caddy-l4_caddy-data/_data/caddy/` (the ACME account `acme@greyrock.io` and both certificates, `notAfter=Mar 12
    14:08:31 2027 GMT`) and Gatus's `gatus.db` with `-wal` and `-shm` (`sudo find`, `openssl x509`), and `wg show
    public-edge` public key `0QSthlXx…`, which `kv/ansible/public-edge/wireguard-mikrotik` `private_key` gives too (`wg
    pubkey`); `kv/shared/public-edge-acme` `username` equals the account directory's name by sha256. `nix eval` on
    `main` (`e2bea07`, `scripts/nix-in-container.sh`): system `ygzkwr2y…-nixos-system-public-edge` (narinfo 200 in
    niks3), `caddy` uid and gid 239, `services.caddy.dataDir` `/var/lib/caddy`, Gatus `DynamicUser` with
    `StateDirectory` `gatus`. nixos-anywhere's `--chown` and `--post-kexec-ssh-port` are from its `docs/cli.md`. The
    `names` loop through `104.168.59.58` gave the codes the runbook lists for the 11 envoy-external names and
    `status-public-edge.greyrock.io` (`kubectl get httproute`), Forgejo SSH to `git@104.168.59.58` port 22 answered `Hi
    there, tank!`, and Gatus had all eight endpoints `true`. office-gw (`print stats`): the five public-edge rules with
    their counters, and no `attic` rule, which only `gen_office_gw.py` names. The LAPI lists machine `public-edge` and
    bouncer `public_edge@10.244.0.136` with fresh heartbeats; the SecurityPolicy still admits `172.18.0.1/32` (the
    Docker bridge), which step 11 removes. Nothing was installed.
  - [x] Configuration in this flake, evaluated and built in CI. 2026-12-22, #147: `scripts/flake-check.sh` logged
    `checking NixOS configuration 'nixosConfigurations.public-edge'` and `all checks passed!`;
    `scripts/flake-build.sh public-edge` ended `built: /nix/store/qfwdpsamq4da7m1p0dzxgjjz71aqks3h-nixos-system-public-edge-…`.
    `Flake check` run 8944 (#414) logged `hosts: dns-01 dns-02 public-edge resolver-01 resolver-02 tailscale-exit-01
    todds-desktop todds-workstation`, the same `built:` path and `Uploading 31 paths … (739 already cached)`;
    `https://niks3.greyrock.io/qfwdpsamq4da7m1p0dzxgjjz71aqks3h.narinfo` answers 200. The other seven hosts' `system.build.toplevel.drvPath` are the same on `main` and the branch. The checks on
    the generated configuration, the Caddyfile and the secrets are in [public-edge](#public-edge).
  - [x] State copied off, installed, state restored. 2026-12-22, run by the agent as tank at the owner's go ([Install
    (step 28)](#install-step-28), steps 1 to 6). The owner minted the new `secret_id` (1 old accessor saved; `role_id`
    and `secret_id` 36 bytes each). Step 2 at 22:06Z: the `names` loop through `104.168.59.58` gave the codes read in
    step 27 for the envoy-external names plus `status.greyrock.io` 200 (a route added since), `status-public-edge`
    200 and HTTP 301 to `https://git.greyrock.io/`; `forge` printed `Hi there, tank!`; all eight Gatus endpoints `true`
    with 50 results; `main` (`0b001e0`) gives `ygzkwr2y…-nixos-system-public-edge`, narinfo 200 in niks3. Docker
    stopped at 22:09:05Z (`inactive`; `lsblk` one disk `vda` 35G); the tar (4567040 bytes) has sha256 `81b332ec…` on the
    workstation and on dns-02, and the Fedora checksums list 10 files. Unpacked, `state matches`, 7 Caddy files (no
    `public-edge-doco-cd`), and the tunnel key's public key is `0QSthlXx…`. nixos-anywhere ended `installation
    finished!` at about 22:12Z with `ygzkwr2y…` (the workstation fetched 673 paths from the caches, built 30 derivations
    and copied the closure to the VPS). In the installer (`inst` needed `-p 22`, now in the runbook) the modes were as
    expected, 0 paths under `/var/lib/caddy` not owned by 239:239, `state matches`; reboot at 22:12:51Z. SSH and
    `status-public-edge` (200) answered at 22:13:20Z, so public traffic was down about 4 min 15 s.
  - [x] Every service checked (public names, Forgejo SSH, the carried-over certificate, Gatus and the heartbeat,
    CrowdSec, scraped, comin deploys). 2026-12-22, steps 7 and 9: `/run/current-system` is `ygzkwr2y…`; no failed units;
    `systemd-networkd`, `openbao-agent-host`, `caddy`, `gatus`, `crowdsec`, `crowdsec-firewall-bouncer`,
    `prometheus-node-exporter` and `comin` `active`; `wg-home-endpoint` `Result=success`, a handshake 78 s old; routes
    `10.1.20.10`, `10.1.25.21`, `10.1.25.41`, `10.1.25.42` and `10.254.45.1` on `wg-home`, each `scope link src
    10.254.45.2`; `/run/secrets` (`sudo ls`) holds `caddy-env`, `crowdsec-bouncer`, `crowdsec-lapi`, `gatus-env`; Caddy
    on `*:22`, `*:80`, `*:443`, `127.0.0.1:8080` and `:8443`, Gatus on `127.0.0.1:8081`, sshd on 22222, node-exporter on
    9100, comin on 4243; `countries-blocked` 23458 entries after `geo-block` ran at 22:15Z (`Result=success`);
    `cscli metrics show acquisition` shows lines read from the sshd journal and `custom/gafam-asn` is enabled; 852 MiB
    available. `diff` of the names before and after printed `names unchanged`; `forge` `Hi there, tank!`; the
    certificate is TLS 1.3 with `X25519MLKEM768`, `CN=status-public-edge.greyrock.io`, issuer `C=US; O=Google Trust
    Services; CN=WR1`, expire date `Mar 12 14:08:31 2027 GMT` (the carried-over one). Gatus: eight endpoints `true` with
    50 results, `home_heartbeat` at 22:17:22Z. LAPI: machine `public-edge` heartbeat 22:14:25Z, bouncer
    `public_edge@10.244.0.136` pull 22:14:52Z. `comin status`: `Deployment succeeded` at `0b001e0`. home-ops #1884
    (merged `abcaeda3`, CI green: Docs check, Labeler, actionlint, yamllint, OpenBao host policies, Konflate, Kritika)
    added `public-edge.internal.greyrock.io:4243` to the `comin` scrape config and the two monitoring docs that list its
    targets (the Docs check failed on the first push without them). The agent then ran `flux reconcile` on the
    `flux-system` source and `kube-prometheus-stack`, which home-ops `AGENTS.md` forbids after a merge (its webhook
    applies it); the Kustomization shows `abcaeda3` applied and Ready. Prometheus: `up` 1 for
    `public-edge.internal.greyrock.io:9100` and `:4243`, `comin_deployment_info` `status="done"` at `0b001e08…`. The
    Watchdog's failed pushes during the outage raised `AlertmanagerFailedToSendAlerts` and
    `AlertmanagerClusterFailedToSendAlerts` (webhook) until the 15-minute rate window passed; at 22:28:39Z only
    `Watchdog` is active.
  - [x] Cleaned up ([Cleanup checklist](#cleanup-checklist-every-host)). 2026-12-22, step 10. Fedora read
    (`docker/public-edge/.doco-cd.yaml` `external_secrets`, the playbook's `kv:` lookups, `bao kv list`):
    `kv/cluster/crowdsec`, `kv/cluster/gatus`, `kv/cluster/pushover`, `kv/cluster/pushover-gatus`,
    `kv/hosts/public-edge/gatus`, `kv/hosts/public-edge/google-trust-services-eab`, `kv/shared/public-edge-acme`,
    `kv/ansible/public-edge/doco-cd` and `wireguard-mikrotik`. The running agent's `host.json` and templates read
    `kv/data/cluster/{crowdsec,gatus,pushover,pushover-gatus}`, `kv/data/hosts/public-edge/google-trust-services-eab`
    and `kv/data/shared/public-edge-acme`; the tunnel key stays. The agent soft-deleted `kv/hosts/public-edge/gatus` and
    `kv/ansible/public-edge/doco-cd` at 22:22:35Z (only home-ops `docker/public-edge/.doco-cd.yaml` and
    `ansible/public-edge/playbook.yaml` named them; neither credential was issued elsewhere, so nothing was revoked),
    then proved it safe: `systemctl restart openbao-agent-host` logged `authentication successful` and no error, no
    failed units, the four `/run/secrets` files, the twelve names, `forge` and Gatus (`true=8`) as before. The owner
    destroyed the Fedora `secret_id` by accessor; `bao list auth/approle/role/public-edge/secret-id` lists one accessor
    (`ce997eab-…`), and after another restart the agent logged `authentication successful` (17:23:43 EST). office-gw
    (`print stats where comment~"public"`, before step 3 and after the boot): `wireguard public edge` 22 to 23 packets,
    `public-edge to envoy-external` 895515 to 895688, `public-edge doco-cd to NAS OpenBao` 65341 to 65362 (the NixOS
    agent's logins), `public-edge to niks3 on envoy-internal` 1 to 2, `drop everything else` 73832 to 73838: all five
    stay. No NAT rule; no `attic` rule (`count-only` 0), and the generator's attic line went in step 11. No doco-cd runs
    (no Docker; `ss -tlnp`), and its name went in step 11; the owner checks the home-ops repository's webhooks for one
    pointing at `public-edge-doco-cd.greyrock.io` (tank cannot list hooks). CrowdSec reuses the `public-edge` machine and
    bouncer key, so no registration goes. `kv/shared/public-edge-acme` stays (also fluxer's), `kv/admin/approle/public-edge`
    stays (the NixOS host's AppRole record).
  - [x] home-ops `docker/public-edge` and `ansible/public-edge` removed in a PR (step 11). 2026-12-22, before it over SSH:
    `NixOS 27.05`, no `docker`, `dockerd`, `containerd` or `podman`, no `/var/opt/doco-cd` or `/var/lib/docker`. home-ops
    #1885 (merged `dd0e16c7`, CI green: Docs check, Labeler, actionlint, yamllint, OpenBao host policies, Konflate,
    Kritika with no findings) removed both directories; added public-edge's entry (`cluster/crowdsec`, `cluster/gatus`,
    `cluster/pushover`, `cluster/pushover-gatus`, `shared/public-edge-acme`) to `scripts/openbao/nixos_hosts.yaml`
    (`host_policies.py --check` passed; `host-public-edge.hcl` changed only its header comment, so no reapply); removed
    `public-edge-doco-cd.greyrock.io` from the `public-edge` DNSEndpoint, `172.18.0.1/32` and its comment from the
    `crowdsec-lapi` SecurityPolicy, and the attic line from `gen_office_gw.py`; moved the EAB key command to
    `docs/network/public-edge.md`, rewritten for the NixOS host, and updated `docs/{README,operations,overview,platform,runbooks}.md`,
    `docs/monitoring/{README,alerting}.md`, `scripts/openbao/README.md` and the `add-docker-app` skill. `git grep
    docker/public-edge` finds nothing; `ansible/public-edge` remains only in the OpenBao path of the tunnel key. After
    Flux applied `dd0e16c` to `crowdsec` and `externaldns-cloudflare` by itself (both Ready): the live SecurityPolicy
    lists `104.168.59.58/32`, `192.3.55.67/32`, `192.210.150.84/32`, `64.188.8.13/32`; `dig +short
    @aida.ns.cloudflare.com public-edge-doco-cd.greyrock.io` answers nothing and `status-public-edge` still `104.168.59.58`;
    the LAPI shows a `public-edge` heartbeat at 22:28:25Z and a bouncer pull at 22:28:32Z; `systemctl restart
    openbao-agent-host` logged `authentication successful` (17:28:39 EST), no `denied`, the four `/run/secrets` files.
- [x] fluxer
  - [x] Install runbook ([Install (step 30)](#install-step-30), step 30). 2026-12-23, read as tank, changing nothing: over
    SSH on port 22 the Fedora host shows one disk `vda` 60G, `kexec_load_disabled` 0, `fluxer-data` (75M, 1393 files and 97
    directories, all 65532:65532, `sudo find -printf`; modes counted), the 10 files of `02-caddy_caddy-data/_data/caddy/`
    (both certificates `notAfter=Mar 15 14:51:38 2027 GMT`, `openssl x509`), the sweep's daily uploads (`journalctl`) and the
    same objects in R2 (`rclone lsl`, the last 7712919 bytes at 09:00 UTC today). `wg show wg-home` and
    `kv/ansible/fluxer/wireguard-mikrotik` `private_key` (`wg pubkey`) both give `i2kWJLlY…`; `kv/shared/public-edge-acme`
    `username` equals the account directory's name by sha256. `nix eval` on `main` (`601e23d`, `scripts/nix-in-container.sh`):
    system `qd5py4yd…-nixos-system-fluxer` (narinfo 200 in niks3), `caddy` uid and gid 239, unit `podman-fluxer`.
    nixos-anywhere's script (`tar -cpf-`, `--no-same-owner`, `chown -R`) and a local tar test show why `tar -p` is needed.
    From outside: `/_health` and `/api/v1/_health` 200 `OK`, 7881/tcp open, gatus-cadshosting's four endpoints `true`, `up` 1
    for `:9100`, the LAPI's `fluxer` machine and bouncer fresh. office-gw (`print stats`): the four fluxer rules. Found: the
    policy `host-fluxer` (home-ops `scripts/openbao/policies/host-fluxer.hcl`) lacks
    `kv/cluster/gatus-fluxer-backup-heartbeat`, so step 1 grants it before the install. Not tried: decrypting a backup and
    `fluxerd restore --check` (the owner's check in step 4). Nothing was installed.
  - [x] Configuration in this flake, evaluated and built in CI. 2026-12-22, step 29: `scripts/flake-check.sh` logged `checking NixOS configuration
    'nixosConfigurations.fluxer'` and `all checks passed!`; the eight other hosts' `system.build.toplevel.drvPath` are the
    same on `main` and the branch (`nix eval` of every `nixosConfigurations.<host>` in each tree). `Flake check` run 8970
    (#151) logged `hosts: dns-01 dns-02 fluxer public-edge resolver-01 resolver-02 tailscale-exit-01 todds-desktop
    todds-workstation`, `built: /nix/store/qd5py4ydr0jh182w09nsr9gmr4k5swyy-nixos-system-fluxer-…` and `Uploading 66 paths
    … (749 already cached)`; `https://niks3.greyrock.io/qd5py4ydr0jh182w09nsr9gmr4k5swyy.narinfo` answers 200. The checks
    on the generated configuration, the Caddyfile, the Renovate pattern and the secrets are in [fluxer](#fluxer).
  - [x] State copied off, installed, state restored. 2026-12-23, run by the agent as tank at the owner's go ([Install
    (step 30)](#install-step-30), steps 1 to 8). Owner: `apply.py policies` ended `policies: applied` (the plan showed
    `host-fluxer` and a header comment in `host-public-edge`); the R2 token's two paths gave equal checksums; 1 old
    accessor saved, `role_id` and `secret_id` 36 bytes each. Step 4 at 14:41Z: all `web` paths 200, four Gatus endpoints
    `true`, `main` (`8374889`) gives `qd5py4yd…-nixos-system-fluxer` (narinfo 200), both images `2026.1221.184102`; the
    sweep uploaded `…-20261223-144230.tar.zst.age` (7712596 bytes) and `fluxerd restore --check` on it, decrypted on the
    workstation, printed `can be restored here`. Docker stopped at 15:47:22Z (`inactive`, no `postmaster.pid`; one disk
    `vda` 60G). The tar has sha256 `ed95dae7…` on the workstation and on dns-02; 1397 files (7 Caddy's), 1487 lines of
    modes. Unpacked: `state matches`, `modes match`, tunnel public key `i2kWJLlY…`. nixos-anywhere ended `installation
    finished!` before 15:50:02Z with `qd5py4yd…`. In the installer the modes and owners were as expected, 0 paths with
    another owner under either tree, `state matches`, `modes match`. After the reboot SSH answered at 15:50:39Z and
    `/_health` 200 at 15:51:19Z (the image pull included), so Fluxer was down about 4 minutes.
  - [x] Every service checked (Fluxer, voice, the carried-over certificate, backup and heartbeat, CrowdSec, scraped, comin
    deploys). 2026-12-23, steps 9 and 10: `/run/current-system` is `qd5py4yd…`; no failed units; the ten units `active`;
    `wg-home-endpoint` `Result=success`, a handshake 65 s old; routes `10.1.20.10`, `10.1.25.21`, `10.1.25.42` and
    `10.254.46.1` on `wg-home`; the six `/run/secrets` files; `fluxerd health` `ready`, rc 0; the listeners as expected;
    `web unchanged`; TLS 1.3 with `X25519MLKEM768`, `CN=fluxer.cadshosting.com`, `CN=WR1`, expire date `Mar 15 14:51:38
    2027 GMT` (the carried-over one); 7881 open, 8080 closed, the 7882 rule 0 to 1 packets after the probe;
    `countries-blocked` 23458 entries after `geo-block` ran 2 minutes after boot; lines read from
    `/var/log/caddy/access.log` (18) and the sshd journal (10), `custom/gafam-asn` enabled; 2525 MiB available. LAPI:
    machine heartbeat 15:52:14Z, bouncer `fluxer@10.244.0.136` pull 15:51:41Z. The owner logged in, saw the old messages
    and a picture, and talked in a voice channel. Backup from NixOS: `uploaded …-20261223-155203.tar.zst.age` (7713434
    bytes in R2), `Result=success`, `backups` empty, Gatus `fluxer backup` `true` at 15:52:05Z; `restore --check` through
    `podman exec` passed on it too. `comin status`: `Deployment succeeded` at `8374889`. home-ops #1909 (merged
    `f29e13c6`, CI green, Kritika included) added the `comin` target; Prometheus: `up` 1 for
    `fluxer.internal.greyrock.io:9100` and `:4243`, `comin_deployment_info` `status="done"` at `83748897…`. The state
    copies on dns-02 and the workstation were then removed. Not tried: a full restore on NixOS (home-ops `docs/fluxer.md`).
  - [x] Cleaned up ([Cleanup checklist](#cleanup-checklist-every-host)). 2026-12-23, step 11. Kept, read by the NixOS host:
    `kv/hosts/fluxer/` `cloudflare-email`, `cloudflare-r2-backups` and `google-trust-services-eab`,
    `kv/shared/public-edge-acme`, `kv/cluster/crowdsec`, `kv/cluster/gatus-fluxer-backup-heartbeat`, and the tunnel key
    `kv/ansible/fluxer/wireguard-mikrotik`; also `kv/workstation/fluxer-backups-age` (restores) and
    `kv/admin/approle/fluxer`. The agent soft-deleted `kv/ansible/fluxer/doco-cd` and
    `kv/ansible/fluxer/cloudflare-r2-fluxer-backups` (both version 1) at 15:56:08Z: only home-ops `ansible/fluxer/playbook.yaml`
    and `docker/fluxer/README.md` named them, no ExternalSecret did, and the R2 token had the same checksum at both paths, so
    it is not revoked. Proved safe: `systemctl restart openbao-agent-host` logged `authentication successful` and no error, no
    failed units, the six files, `web unchanged`, Gatus `true`. The owner destroyed the Fedora `secret_id` by accessor; `bao
    list auth/approle/role/fluxer/secret-id` lists one (`bacfb8ab-…`), and the agent logged `authentication successful` after
    another restart (11:02:34 EST). office-gw (`print stats`, before step 5 and after the boot): `wireguard fluxer` 2 to 3
    packets, `fluxer doco-cd to NAS OpenBao` 49584 to 49596 (the NixOS agent's logins), `fluxer to niks3 on envoy-internal`
    1 to 2, `drop new from wg-fluxer` 0: all four stay; no NAT rule. CrowdSec reuses the machine and the bouncer key. The
    owner checks the home-ops repository's webhooks for one pointing at `fluxer-doco-cd.greyrock.io` (tank cannot list hooks).
  - [x] home-ops `docker/fluxer` and `ansible/fluxer` removed in a PR (step 12). 2026-12-23, before it over SSH: `NixOS
    27.05`, no `docker`, `dockerd` or `containerd`, no `/var/opt/doco-cd` or `/var/lib/docker`. home-ops #1900 (merged
    `1e0a925b`, CI green: Docs check, Labeler, actionlint, yamllint, OpenBao host policies, Konflate, Kritika) removed both,
    added fluxer to `scripts/openbao/nixos_hosts.yaml` (`host_policies.py --check` passed; the policy is the one applied in
    step 1), removed `fluxer-doco-cd.greyrock.io` from the DNSEndpoint and `docker/fluxer/**` from
    `.renovate/autoMerge.json5`, and moved what stays true to `docs/fluxer.md`. `git grep 'docker/fluxer\|ansible/fluxer'`
    finds only the tunnel key's OpenBao path. home-ops' Renovate pull request for the image (#1832) is closed. After Flux
    applied `1e0a925b` (`crowdsec`, `externaldns-cloudflare` Ready): `dig +short @aida.ns.cloudflare.com
    fluxer-doco-cd.greyrock.io` answers nothing and `fluxer.vps.greyrock.io` still `192.3.55.67`; the LAPI shows a `fluxer`
    heartbeat at 16:03:14Z; `systemctl restart openbao-agent-host` logged `authentication successful` (11:03:12 EST), no
    `denied`, the six files.

### After

- [x] home-ops docs no longer describe Ansible or doco-cd for these hosts, and no doco-cd host is left. 2026-12-23: the seven hosts' `docker/` and `ansible/` directories are gone; 2026-12-24 (home-ops #1948): the NAS's too,
  with `ansible/requirements.yaml`, the add-docker-app skill and Renovate's rules for them. The last two files, `ansible/tank.pub` and `ansible/todd.pub`,
  were copies of `nixos/keys/` that nothing read; home-ops #1949 removed them and the `ansible/` directory the same day.
- [x] This repository's README, `AGENTS.md` and `docs/README.md` describe servers as well as desktops (step 32). Checked
  2026-12-23 against the flake: `scripts/nix-in-container.sh eval --json path:/src#nixosConfigurations --apply …`, printing
  each host's traits, `services.comin`, `system.autoUpgrade.enable` and home-manager users, lists nine hosts:
  `todds-desktop` and `todds-workstation` with trait `desktop`, `homeBackup` and home-manager for `todd`; the seven servers
  with trait `server` and no home-manager user; on all nine comin is enabled with this repository as its remote and
  `autoUpgrade` is off (`path:/src`, because the container cannot follow a git worktree's `.git` file). Live:
  `comin_deployment_info` in the cluster Prometheus has all nine, each with status `done`. Also corrected in `AGENTS.md`:
  where a server's secrets and pre-wipe checks are documented, `nixos-anywhere` among the commands that need the owner's
  go, and what Renovate updates (compared with the `# renovate:` comments and `.renovate/autoMerge.json5`).
