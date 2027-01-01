# DNS without Technitium: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement one step file, task by task. Steps use checkbox (`- [ ]`)
> syntax for tracking. Tick a box only with the command and result that verified it, on the line below it.

**Goal:** dnsdist, Blocky, Knot Resolver and BIND on dns-01, dns-02 and dns-03 behind `10.1.25.22`, Kea and the internal zones on dhcp-01 and dhcp-02, netboot and
the OpenBao unlocker on util-01, BIND in the cluster for `greyrock.io`, Knot on the VPSs, and no Technitium. That makes twelve servers: today's eight, dns-03,
dhcp-01, dhcp-02 and util-01.

**Architecture:** the [design](dns-redesign.md). Its decisions are closed.

**Tech stack:** NixOS (`nixpkgs-stable`), dnsdist 2.1.3, Blocky 0.38.0, Knot Resolver 6.5.1, BIND 9.20, Kea 3.2.1, FRR, Vector, Flux, external-dns, Cilium.

**Read for a step:** this page, the design, the `AGENTS.md` of the repository you change, and the one step file. The step file names anything else.

## Steps

| Step | File | Repositories and pull requests | Owner's go | Before it starts | It leaves |
|---|---|---|---|---|---|
| 1 | [VPSs to Knot](dns-redesign-plan/step-1-vps-knot.md) | nix-config 2, home-ops 1 | no | nothing | Knot on both VPSs, the check name `upstream-check.internal.greyrock.io` |
| 2 | [The DHCP nodes](dns-redesign-plan/step-2-dhcp-nodes.md) | nix-config 11, home-ops 4 | **yes**, before Kea moves; the owner installs both | nothing | Kea on dhcp-01 and dhcp-02, writing names into BIND there; the static list; no Kea on dns-01 and dns-02 |
| 3 | [dns-03, the cluster's BIND, the NAS on DHCP](dns-redesign-plan/step-3-new-stack.md) | nix-config 4, home-ops 5 | no; the owner installs dns-03 and the NAS's switch waits for their word | step 1, and step 2's tasks 1 to 7, live; tasks 1, 2 and 4 earlier, see below | The whole new stack, serving nobody; both writers of `greyrock.io`; monitoring |
| 4 | [Compare](dns-redesign-plan/step-4-compare.md) | nix-config 1 | no | step 3 live, NAS on DHCP, a full day of renewals | The comparison script and an explained list of differences |
| 5 | [Shared address](dns-redesign-plan/step-5-shared-address.md) | nix-config 3, home-ops 1; router | **yes** | step 4 without an open difference; every result that blocks step 5 good | `10.1.25.22` from dns-03, VLAN 50 on it |
| 6 | [dns-02](dns-redesign-plan/step-6-dns-02.md) | nix-config 2, home-ops 1 | **yes** | step 5 live for a day; step 2's task 8 done | Two nodes, ECMP tested |
| 7 | [Everyone](dns-redesign-plan/step-7-everyone.md) | nix-config 1, home-ops 1; router, switches, Talos | **yes** | step 6 live for a day | Nothing asks dns-01's Technitium |
| 8 | [dns-01](dns-redesign-plan/step-8-dns-01.md) | nix-config 2, home-ops 2 | **yes** | a day without queries to dns-01's Technitium; step U live | Three equal nodes, no Technitium |
| 9 | [Clean-up, and cadshosting.com at home](dns-redesign-plan/step-9-clean-up.md) | nix-config 3, home-ops 3; Technitium's modules and the last secrets 30 days after step 8 | **yes** | step 8 live | No leftovers |
| U | [util-01](dns-redesign-plan/step-u-utility-node.md): netboot, then the OpenBao unlocker | nix-config 9, home-ops 3 | **yes**, before the NAS uses it; the owner installs it and handles all keys | step 2's tasks 1 and 2 live | dns-01 without netboot and unlocker |

A step is live when its last box is ticked. Then, and not before, the next one starts. The one exception is step 2's task 8, the removal of Kea from dns-01 and
dns-02 a week after the move: step 3 does not wait for it.

**Before the new machines are there** (two M720qs were still to be bought on 2026-12-31): step 1; step 2's tasks 1 to 3; step 3's tasks 1, 2 and 4, once step 1 is live and, for
task 2, step 2's task 3 is merged. They serve nobody, so they do not wait for Kea's move. Everything else keeps its order.

**In parallel:** steps 1 and 2 may run side by side. Step U runs beside any step from 2 to 7, but its change of `next-server` not during step 2's Kea move, and its
unlocker part (from the copy of the data on) not during the NAS's change to DHCP (step 3, task 3) or a change to dns-01. Inside a step its file has the order.
Nothing else overlaps.

## Global constraints

- A merge to nix-config `main` deploys by itself (comin): dns-02, dhcp-02 and resolver-02 at once; dns-01, dhcp-01, resolver-01 and util-01 after 30 minutes; dns-03
  after 45; the NAS after 60. A merge in home-ops deploys through Flux. Never merge a pull request that changes both hosts of a pair in a way that can break both;
  the step files split those.
- Reboots by themselves, each only while its check says the partner is well: dns-01 on odd days at 04:30, dhcp-01 at 05:00, util-01 at 06:00; dns-02 on even days at
  04:30, dhcp-02 at 05:00, dns-03 at 05:30. The NAS never does. **util-01 and the NAS never restart together**; until step U is done that holds for dns-01 and the
  NAS.
- **A Kea that is alone must not restart or get a new configuration**: it then serves nobody for 60 seconds. A change of `kea-base.json`, of a DHCP host or of a
  reservation needs both in `hot-standby`.
- No address is ever on two machines, except the shared address `10.1.25.22`, which every healthy DNS node announces: the one that lets go is live, and the address seen to be gone, before the other's pull request is merged.
- Every change is a pull request as `greyrock-agent-smith`, through `tgit` and `tgh`. One goal each, in its own worktree. Commits have no `Co-Authored-By`
  line (`AGENTS.md`).
- No full builds on this machine; CI builds every host. Run `scripts/flake-lint.sh`, `scripts/flake-check.sh` and, for step 2 on, the VM tests `dhcp` and, from step 3, `dns`.
- The owner runs disk steps, installs and `sudo` steps on servers, unless they ask the agent. Hand them one fish block with the values filled in.
- Watch a deployment with the metric `comin_deployment_info` in Prometheus. Never sit on SSH while a server switches.
- No alert silences. Tell the owner which alerts a step will fire.
- Each secret is new, has one consumer, and is recorded in the pull request that starts using it and in the path's metadata. Never print a value. How to make
  one: [below](#making-a-tsig-key). A path that loses its reader is revoked and soft-deleted in the same step.
- A pull request updates every document it makes stale, in its own repository. The step files name the known ones; `git grep` finds the rest.
- `10.1.25.22` and AS 64517 were free in NetBox on 2026-12-31. Check again before using them.

## Names used in every step

| What | Value |
|---|---|
| Shared address, AS | `10.1.25.22/32`, 64517; `addresses.dnsShared` |
| dns-03, dhcp-01, dhcp-02, util-01 | `addresses.<host>.address`, all four chosen in step 2, task 1 |
| Kea's addresses | `10.1.20.29` on dhcp-01, `10.1.20.30` on dhcp-02 (`addresses.<host>.kea`); until step 2, task 6 on dns-01 and dns-02 |
| Kea's names for the pair | `dns-01` for the primary at `.29`, `dns-02` for the standby at `.30`, whichever machine has the address; they never change |
| Cluster secondaries | `addresses.clusterDns` = `[ "10.1.25.45" "10.1.25.46" ]`, live |
| Traits | `dnsNode` (the new stack), `dhcpNode` (Kea with names, and BIND), `kea` (Kea and `kea-sync` alone; `dhcpNode` sets it), `netboot` and `openbaoUnseal` (util-01), `dns` (Technitium until step 8) |
| Options | `mySystem.dnsNode.{address,announce,clusterServers,fallback,peers}`; `mySystem.kea.{interface,address,syncListen,keaAddress,serverName,active,haSources,ddns,hostnames}`; `mySystem.bind.{enable,address,recursion,internal.{role,newZones,primaries,updaters,secondaries}}`; `mySystem.dhcpNode.partner`; `mySystem.netboot.address`; `mySystem.openbaoUnseal.{address,staticKey,previous}` |
| Ports on a DHCP node | DHCP 67; Kea's failover 8005, `kea-sync` 8090 on the own address, for the cluster nodes only, `kea-dhcp-ddns` `127.0.0.1:53001`; BIND 5301 on loopback and the node's own address |
| Ports on util-01 | TFTP 69; the unlocker 8200, for the NAS only, and 9201 for its metrics |
| Ports on a DNS node | dnsdist 53, and `127.0.0.1:5304` (always recursion, for Blocky and BIND); BIND 5301 on loopback and the node's address; Knot `127.0.0.1:5302`, and `127.0.0.1:5305` (old answers at once); Blocky `127.0.0.1:5303` |
| Metrics | DNS node: `http://<host>:9153/metrics`, all parts, from Vector, each with the label `part`. DHCP node: the exporters of Kea (9547) and BIND (9119) on the own address. VPS: `http://<tunnel address>:9153/knot/metrics`, from its Caddy |
| Check names | `blocky-check`, `knot-check` and `upstream-check`, each under `internal.greyrock.io`; held by Blocky, the node's Knot and the VPSs' Knot, in no zone |
| TSIG key names | `kea-<host>`, `transfer-<host>`, `cluster-<host>`, `external-dns`, `external-dns-crd`, `cluster-transfer`; all `hmac-sha256` |
| Field in OpenBao | `secret` (base64), the only one in each path of the design's "Secrets" |
| VM tests | `.#checks.x86_64-linux.dhcp` (step 2), `.dns` (step 3), `.nas` (exists; steps 3 and U add to it) |

## Making a TSIG key

With the agent's own token in `BAO_TOKEN` (home-ops `.agents/instructions/openbao.instructions.md`). Example for `kv/hosts/dhcp-01/kea-ddns-tsig`; first check that
the path does not exist and that nothing in either repository reads it.

```sh
openssl rand -base64 32 | tr -d '\n' | bao kv put -mount=kv hosts/dhcp-01/kea-ddns-tsig secret=- >/dev/null
bao kv metadata patch -mount=kv -custom-metadata=issuer="generated with openssl; checked by BIND on dhcp-01" \
  -custom-metadata=name=kea-dhcp-01 -custom-metadata=used_by="Kea on dhcp-01" hosts/dhcp-01/kea-ddns-tsig
bao kv get -mount=kv -field=secret hosts/dhcp-01/kea-ddns-tsig | base64 -d | wc -c   # 32
```

Compare its SHA-256 with the other TSIG paths' without printing either. The pull request's record: name, issuer, path with key, used by.

## Secrets that end

Compared on 2026-12-31 with the names in OpenBao under `kv/hosts/{dns-01,dns-02,resolver-01,resolver-02}`, `kv/shared` and `kv/cluster`: every path that loses its reader is here. The
step named does all of it: revoke at the issuer, soft-delete the path, delete what lies on a disk, and check that what used it stays healthy. **A step is not live while what is due in
it is open.** What the table gives to a later step, such as Technitium's state in step 9, does not hold it up.

| What goes | OpenBao path | Revoke at the issuer | Also delete | Step |
|---|---|---|---|---|
| Technitium on the VPSs | `kv/hosts/resolver-01/technitium`, `kv/hosts/resolver-02/technitium` | nothing, its server is gone | Technitium's state on both | 1; state 9 |
| Kea on dns-01 and dns-02 | `kv/hosts/dns-01/kea-sync`, `kv/hosts/dns-02/kea-sync` | NetBox: both tokens and both webhooks, each with its secret | `/var/lib/private/kea` on both | 2, task 8 |
| Caddy on dns-02 | `kv/hosts/dns-02/desec-caddy`, `google-trust-services-eab-caddy` | deSEC: `caddy - dns-02` | Caddy's state: the key of `*.greyrock.io` and the ACME account | 6 |
| Technitium on dns-02 | none | | its state | 9 |
| Caddy on dns-01 | `kv/hosts/dns-01/desec-caddy`, `google-trust-services-eab-caddy` | deSEC: `caddy - dns-01` | Caddy's state, the same | 8 |
| `dns-sync` | `kv/hosts/dns-01/netbox-dns-sync`, `technitium-dns-sync` | NetBox: its token and webhook with its secret | | 8 |
| The Technitium external-dns | `kv/cluster/technitium-external-dns` | nothing, its server is gone | the ExternalSecret and its Secret, by Flux | 8 |
| The Technitium backup | `kv/hosts/dns-01/technitium-backup` | nothing, its server is gone | | 8 |
| The way back to Technitium | `kv/shared/technitium`, `kv/hosts/dns-01/technitium-backups-age`, `backblaze-b2-technitium-backups` | Backblaze: the key and the bucket | the age key in 1Password; Technitium's state on dns-01 | 9, 30 days after step 8 |
| The unlocker on dns-01 | none, by design | | its data, static key, TLS key and certificate, on dns-01 and in 1Password | U, task 8 |

The AppRoles, WireGuard keys and Gatus credentials of these hosts stay in use, and so do the VPSs' Caddy credentials.

## Review focus

What the design implies, no single task would think of, and someone would notice. Each has its test in the step named.

1. An alias under `greyrock.io` whose target does not exist answers NXDOMAIN **with** the alias in it. It must not be asked again publicly (step 3, task 2).
2. A client that sends its own EDNS client subnet must not be able to pick another network's blocklists (step 3, task 2).
3. The house loses the internet: cached names must still come from Knot, although every health check of an upstream fails (step 3, task 2).
4. A device names itself `unleashed`, `dns-01` or like another device: it gets an address and no DNS name (step 2, tasks 3 and 7).
5. The NAS starts before Kea after a power cut: it must get its address and its services without help once Kea is there (step 3, task 3).
6. During Kea's move one server serves alone: anything that restarts it or hands it a new configuration, such as an edited reservation in NetBox or a pull request that
   merged by itself, stops DHCP for a minute (step 2, tasks 5 and 6).
7. Both machines of a Kea pair have the same address, because a revert went live in another order than the change (step 2, tasks 3 and 6).
8. dhcp-01 is reinstalled and starts with empty zones: every copy would follow it (step 2, task 3).
9. The NAS restarts between the unlocker's copy and its proof, or after the merge that points it at util-01 (step U, tasks 5 to 7).

## Handing over

The owner wants the implementation done with little context (2026-12-31). So **each step gets a fresh session**, step U one of its own beside them, and in steps 2
and 3 each task or group of tasks that runs beside the others. A Kea move, and the NAS's change to util-01, are done by one session from start to end. Inside a
session, subagents build and review the separate pieces, each with only its task's text and the files it names. The session keeps the pull requests, the merges, the
live checks and the talk with the owner. A session never goes on to the next step.

When it finishes:

1. Every box is ticked with command, result and date; what differed from the plan is written where it differed.
2. The step file's "Record" section is filled in. The next step reads only that, so an address, a port or an option that changed is also changed in
   [the table above](#names-used-in-every-step).
3. The ticks go in with the step's last pull request, or in a pull request with only documentation if that one is merged.
4. The report to the owner says what is live, what was proven, what is open, and the go the next step needs. The next session starts from this page.

A session that stops halfway leaves its branch pushed and a line under the task: what is done, what is not, and whether anything live is between two states.
