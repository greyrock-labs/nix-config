# DNS, router and secrets: the plan

From what runs today to the finished setup, in 12 steps. Where it ends:

- [DNS and DHCP](dns-redesign.md): three DNS nodes, Kea on the router, BIND in the cluster, no Technitium
- [The router](gateway.md): a NixOS machine in place of the RB5009
- [Secrets](secrets-plan.md): sops for the NixOS hosts, 1Password for the cluster, no OpenBao

Those three pages describe only the end and are settled; nothing in them says what exists yet. This page and the step files have everything about the way there.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement one step file, task by task. Steps use checkbox (`- [ ]`)
> syntax for tracking. Tick a box only with the command and result that verified it, on the line below it.

**Read for a step:** this page, the page that describes its end, the `AGENTS.md` of the repository you change, and the one step file. The step file names anything else.

## Where we are

On 2027-01-01.

### What serves the house

| Part | Now | At the end |
|---|---|---|
| Clients' DNS | Technitium on dns-01 and dns-02 | ns-01, ns-02, ns-03 |
| DNS for the internet | Knot on resolver-01 and resolver-02, **finished** | the same |
| DHCP | Kea, a pair on dns-01 and dns-02; reservations from NetBox through `kea-sync` | One Kea on the router; reservations in this repository |
| Names of devices | `dns-sync` writes them from NetBox into Technitium | Kea and a static list write them into BIND on the router |
| Names of the cluster's apps | external-dns writes them into Technitium, and since 2026-12-31 into the cluster's BIND too | The cluster's BIND only |
| Router | RB5009 (`office-gw`) | `gateway`, on the machine that runs Home Assistant now |
| Network boot | netboot.xyz on dns-01 | Matchbox on the router |
| Secrets | OpenBao on the NAS, unlocked by dns-01 | sops and 1Password |
| The NAS's address | hard-coded | from Kea |

### What is built already, and what has to change on it

All of it but sops (2027-01-01, step 1) was built on 2026-12-31 for an earlier plan. It stays, and is adapted. How it was built and proven: [the record](dns-redesign-plan/built.md).

| Built | State | Still to change | Where |
|---|---|---|---|
| Knot on both VPSs | **Live, in use** | Accept the three nodes as clients; send nothing to a private address | Step 2, task 3; steps 5 and 8 |
| The label `dns-scope` on every published name; `ingress-ext.greyrock.io` with its home address at home | **Live, in use** | Nothing; `cadshosting.com` follows | Step 11, task 5 |
| Kea on dns-01 and dns-02 starts from its own disk, without OpenBao or NetBox | **Live, in use** | Nothing; it goes when the router has taken over | Step 4, task 5 |
| The cluster's BIND, and two external-dns that write to it | Running; nobody asks it. Two addresses, `10.1.25.45` and `.46`, both by way of k8s-01 | One address, `10.1.25.45`, over all three pods and from all three cluster nodes; no copy for a DNS node | Step 2, task 2; step 3, task 4 |
| The module for a DNS node, with its VM test | Merged; no host uses it | The names ns-01 to ns-03; ask the cluster instead of keeping a copy; the rules for guests and Private Relay; zariel's health check; longer waiting for Blocky | Step 2, tasks 2 and 3 |
| The modules for DHCP with names and for BIND, with their VM test | Merged; no host uses them | One server instead of two; reservations from the encrypted file; Matchbox | Step 2, task 1 |
| sops for a host, beside OpenBao, with its VM test | Merged; no host uses it | Each host's key and files | Steps 2 to 5; step 12 |
| The static list | Merged; no host uses it | Other names in it | Step 2, tasks 1 and 2; step 11 |
| Access to OpenBao for dhcp-01, dhcp-02 and dns-03, and one stored key for dns-03 | In home-ops; no host uses it. The cluster's secondaries read the key | Removed, the key from the secondaries first: these machines do not come | Step 2, tasks 1 and 2 |
| `10.1.25.22`, AS 64517 and the nodes' addresses in NetBox | Reserved | Two names | Step 2, task 2 |

### Machines

| Machine | Now | At the end |
|---|---|---|
| Three M720qs | One here, two on the way | ns-01, ns-02, ns-03 |
| Supermicro A2SDV (Atom C3958) | Home Assistant. Its TPM module is ordered; the SFP+ card and the small switch are here | `gateway` |
| The spare NUC i7 | Empty | Home Assistant |
| dns-01, dns-02 (NUCs) | Technitium, Kea; dns-01 also the unlocker and network boot | Spares |
| RB5009 | The router | Out of service |

Today's eight servers become ten: without dns-01 and dns-02, with the router and the three nodes.

## The steps

A step is live when its last box is ticked, and then the next one starts. What may overlap is under the table.

| | Step | When it is done | The owner |
|---|---|---|---|
| 1 | [Sops and 1Password work](dns-redesign-plan/step-01-sops.md) | A host can read sops and the cluster 1Password, beside OpenBao | Makes the vault, the accounts and the keys |
| 2 | [Adapt what is built](dns-redesign-plan/step-02-adapt.md) | The built modules fit the end. Nobody uses them yet | Applies two changes of access in OpenBao |
| 3 | [The router](dns-redesign-plan/step-03-router.md) | The NixOS router is in place of the RB5009. The cluster's BIND has its one address | Moves Home Assistant, installs, **go for the swap** |
| 4 | [DHCP moves to the router](dns-redesign-plan/step-04-dhcp.md) | One Kea, writing names. The RB5009 is retired | **Go for the move**, and for retiring the RB5009 |
| 5 | [ns-01, the NAS on DHCP, monitoring](dns-redesign-plan/step-05-ns-01.md) | The whole new DNS runs once and serves nobody | Installs ns-01, **go for the NAS** |
| 6 | [Compare](dns-redesign-plan/step-06-compare.md) | Every difference to Technitium is explained | Nothing |
| 7 | [The shared address](dns-redesign-plan/step-07-shared-address.md) | `10.1.25.22` answers from ns-01; the owner's workstation uses it | **Go** |
| 8 | [ns-02 and ns-03](dns-redesign-plan/step-08-ns-02-ns-03.md) | Three equal nodes; any one can be off | Installs them, **go**, pulls the plugs |
| 9 | [Everyone](dns-redesign-plan/step-09-everyone.md) | Every client uses the new DNS; nobody asks Technitium | **Go** |
| 10 | [The end of Technitium](dns-redesign-plan/step-10-technitium-off.md) | Technitium is off, dns-02 too. dns-01 only unlocks OpenBao | **Go** |
| 11 | [Clean-up](dns-redesign-plan/step-11-clean-up.md) | `cadshosting.com` at home; names outside the cluster under `internal.greyrock.io`; Technitium's code and backups gone, a week after step 10; NetBox gone | **Go** |
| 12 | [OpenBao goes](dns-redesign-plan/step-12-openbao-off.md) | No OpenBao, no unlocker, dns-01 a spare | **Go** |

**What may overlap:**

- Step 3, tasks 1 and 2 (Home Assistant's move, building the router) beside step 2.
- Step 4's tasks 3 to 5 (the RB5009 retires, blocked addresses, Kea leaves dns-01 and dns-02) beside steps 5 to 9. They are done before step 10.
- Step 3, task 4 (the cluster's BIND at one address) beside step 4. It is done before step 5.
- Installing ns-02 and ns-03 (step 8, task 1) any time after ns-01 is installed.
- Step 12's tasks 1 to 3 (moving today's hosts, the cluster and the workstations off OpenBao) any time after step 1, never on a day another step changes the same host.
- Step 12, task 4 (OpenBao goes) beside step 11, task 7 (NetBox), whose last backup is kept for 30 days. Step 11's check with `bao kv list` is done before OpenBao is turned off.

## Going back

**There is none** (owner). A fault is repaired, and the plan goes on. Only if something is broken beyond repair and cannot work in any other way does the owner decide to back out, and then with what is there on that day. So no step has a rollback, keeps a credential, a machine or a backup for one, or tests one, and reviews do not ask for it. What the router does by itself after a bad change is part of the [finished router](gateway.md#safe-by-itself), not a way back to the old setup.

Nothing is imported into the new BINDs: their zones start empty and are filled by what fills them for good. Kea and external-dns would refuse to take over records that someone else wrote.

## To prove on the way

| What | If it fails |
|---|---|
| NXDOMAIN from the cluster's BIND restarts on recursion, and SERVFAIL from Knot on the fallback, within a client's 2-second timeout | Knot takes over the split between the cluster's and public names |
| An alias from `greyrock.io` to another name there gets a full answer from the cluster's BIND, which follows none that leads out of its zone | external-dns writes addresses instead |
| Multipath on `office-crs309` with hardware routing, for UDP and TCP. RouterOS has it [since 7.22](https://download.mikrotik.com/routeros/7.22/CHANGELOG). Step 5 reads the version and the manual; step 8, task 3 turns it on and proves it, for `10.1.25.22` and `10.1.25.45` | One node is preferred |
| The DNS nodes and the gateway start with nothing else running, the internet included: internal names, DHCP, and the NAS getting its address | Fix before step 7 |
| The 7-day lease for reserved devices | Longer leases for every client on those VLANs |
| Reserved hostnames, which Kea also sends to the client, do not rename a machine. The Talos nodes set their own name (`HostnameConfig`); check one worker first | Send them to DNS only, or make the machine ignore them; before Kea gets the hostnames |
| Kea's move: the gateway has every lease, and no client loses its address | Repaired before the relays change; dns-01 still has the lease files to copy again |
| The gateway reinstalled: BIND takes its zones back from a DNS node, and no name disappears | Fix before Kea writes names |
| With the cluster stopped, all nodes still answer `internal.greyrock.io` and public names; with the primary's volume emptied, no name disappears | Fix before step 7 |
| `kea-dhcp-ddns` against BIND with its policies: add, renew, expire, conflict | Adjust the policy |

## Rules for every step

- From step 4 on the router is NixOS: a change to it is a pull request here, live at 04:00 or when the owner confirms it there. `office-crs309` stays RouterOS, and its commands stay as written.
- A merge to nix-config `main` deploys by itself (comin): dns-02, ns-02 and resolver-02 at once; dns-01, ns-03 and resolver-01 after 30 minutes; ns-01
  after 45; the NAS after 60; **the gateway at 04:00, or at once when the owner confirms it there**. A merge in home-ops deploys through Flux. Never merge a pull request that changes both hosts of a pair in a way that can break both;
  the step files split those.
- Reboots by themselves, each only while its check says the partner is well: on odd days dns-01 at 04:30 and ns-02 at 05:30; on even days dns-02 at
  04:30, ns-01 at 05:30 and ns-03 at 06:30. The gateway reboots after an update at 04:00 that needs it. The NAS never does. **dns-01 and the NAS never restart together** while OpenBao runs: its unlocker is on dns-01.
- **A Kea that is alone must not restart or get a new configuration**: it then serves nobody for 60 seconds. A change of `kea-base.json`, of a DHCP host or of a
  reservation needs both in `hot-standby`. This holds until step 4, task 1; the gateway's Kea has no partner and takes a change at once.
- No address is ever on two machines, except the shared address `10.1.25.22`, which every healthy DNS node announces: the one that lets go is live, and the address seen to be gone, before the other's pull request is merged.
- Every change is a pull request as `greyrock-agent-smith`, through `tgit` and `tgh`. One goal each, in its own worktree. Commits have no `Co-Authored-By`
  line (`AGENTS.md`).
- No full builds on this machine; CI builds every host. Run `scripts/flake-lint.sh`, `scripts/flake-check.sh` and the VM tests `dhcp` and `dns`.
- The owner runs disk steps, installs and `sudo` steps on servers, unless they ask the agent. Hand them one fish block with the values filled in.
- Watch a deployment with the metric `comin_deployment_info` in Prometheus. Never sit on SSH while a server switches.
- From Kea's move on, `secrets/gateway/reservations` is what counts. Until step 10 a new or changed name is entered in NetBox too, because `dns-sync` makes Technitium's names from it.
- **The cluster is not rebuilt while this plan runs, nor in the waiting weeks after a step** (owner). No step prepares for it, and reviews do not ask about it. The bootstrap and its runbook are brought up to date once, at the end of step 12.
- No alert silences. Tell the owner which alerts a step will fire.
- Each secret is new, has one consumer, and is recorded in the pull request that starts using it and in the path's metadata. Never print a value. How to make
  one: [below](#making-a-tsig-key). A path that loses its reader is revoked and soft-deleted in the same step.
- A pull request updates every document it makes stale, in its own repository. The step files name the known ones; `git grep` finds the rest.
- `10.1.25.22` and AS 64517 were free in NetBox on 2026-12-31. Check again before using them.

## Names used in every step

| What | Value |
|---|---|
| Shared address, AS | `10.1.25.22/32`, 64517; `addresses.dnsShared` |
| ns-01, ns-02, ns-03 | `10.1.20.34`, `.35`, `.36`; `addresses.<host>.address`, from step 2, task 2 |
| gateway | `addresses.gateway.address`: the transit address `10.255.0.1`, for BIND and the relays |
| Internal zones | `internal.greyrock.io` and the reverse zones: primary on the gateway, written by Kea and the static list |
| Reservations | `secrets/gateway/reservations`, encrypted as a whole; changed only with `scripts/reservations.py` |
| Kea's addresses | `10.1.20.29` on dns-01 and `10.1.20.30` on dns-02 until step 4, task 1; then none, and the gateway answers on its own addresses |
| The cluster's BIND | `addresses.clusterDns` = `[ "10.1.25.45" ]` from step 2, task 2; `10.1.25.46` is free after step 3, task 4 |
| Traits | `dnsNode` (the new stack), `dhcpNode` (Kea with names, and BIND), `kea` (Kea and, on dns-01 and dns-02, `kea-sync`; `dhcpNode` sets it), `netboot` (netboot.xyz on dns-01, until step 4, task 5), `matchbox` (the gateway), `openbaoUnseal` (dns-01, until OpenBao is off), `dns` (Technitium until step 10) |
| Options | `mySystem.dnsNode.{address,announce,clusterServers,fallback,peers}`; `mySystem.kea.{interface,address,syncListen,keaAddress,serverName,active,haSources,ddns,hostnames}`; `mySystem.bind.{enable,address,recursion,internal.{role,newZones,primaries,updaters,secondaries}}`; `mySystem.dhcpNode.partner` (until step 2, task 1) |
| Ports on the gateway | DHCP 67; TFTP 69 and Matchbox 80, both for VLANs 10 and 20 only; `kea-dhcp-ddns` `127.0.0.1:53001`; BIND 5301 on loopback and the node's own address |
| Ports on a DNS node | dnsdist 53, and `127.0.0.1:5304` (always recursion, for Blocky and BIND); BIND 5301 on loopback and the node's address; Knot `127.0.0.1:5302`, and `127.0.0.1:5305` (old answers at once); Blocky `127.0.0.1:5303` |
| Metrics | DNS node: `http://<host>:9153/metrics`, all parts, from Vector, each with the label `part`. Gateway: the exporters of Kea (9547) and BIND (9119), scraped at `10.255.0.1` and not by name, which is `10.1.99.1`. VPS: `http://<tunnel address>:9153/knot/metrics`, from its Caddy |
| Check names | `blocky-check`, `knot-check` and `upstream-check`, each under `internal.greyrock.io`; held by Blocky, the node's Knot and the VPSs' Knot, in no zone; `bind-check`, a zone of its own on each node. And one real name from the Pro++ list, which Knot holds too, so that Blocky has something to block |
| TSIG key names | `kea-<host>`, `transfer-<host>`, `external-dns`, `external-dns-crd`, `cluster-transfer`; all `hmac-sha256` |
| Field of a TSIG key | `secret` (base64), the only one in its file in sops or its path in OpenBao |
| VM tests | `.#checks.x86_64-linux.dhcp`, `.dns`, `.nas` and `.sops` exist; `.gateway` comes in step 3. CI boots only those that `scripts/flake-vm-tests.sh` names |

## Making a TSIG key

The gateway and the DNS nodes have theirs in sops ([secrets plan](secrets-plan.md)): made with `openssl rand -base64 32`, encrypted into `secrets/<host>/<name>.yaml` for every host that reads it, the plain text never on a disk and never printed. Nothing of theirs is made in OpenBao, where it would have no reader.

The cluster's three keys exist since 2026-12-31 ([the record](dns-redesign-plan/built.md#task-4-bind-in-the-cluster-and-the-two-external-dns)), so this plan makes no more of them.

The pull request's record: the key's name, where it was made, the file and its field, used by.

## Secrets that end

Compared on 2026-12-31 with the names in OpenBao under `kv/hosts/{dns-01,dns-02,resolver-01,resolver-02}`, `kv/shared` and `kv/cluster`: every path that loses its reader before OpenBao itself goes is here. What moves with OpenBao is in [step 12](dns-redesign-plan/step-12-openbao-off.md). The
step named does all of it: revoke at the issuer, soft-delete the path, delete what lies on a disk, and check that what used it stays healthy. **A step is not live while what is due in
it is open.** What the table gives to a later step, such as Technitium's state in step 11, does not hold it up.

| What goes | OpenBao path | Revoke at the issuer | Also delete | Step |
|---|---|---|---|---|
| Technitium on the VPSs | `kv/hosts/resolver-01/technitium`, `kv/hosts/resolver-02/technitium` | nothing, its server is gone | Technitium's state on both | done 2026-12-31; state 11 |
| Kea on dns-01 and dns-02 | `kv/hosts/dns-01/kea-sync`, `kv/hosts/dns-02/kea-sync` | NetBox: both tokens and both webhooks, each with its secret | `/var/lib/private/kea` on both | 4, task 5 |
| Caddy on dns-02 | `kv/hosts/dns-02/desec-caddy`, `google-trust-services-eab-caddy` | deSEC: `caddy - dns-02` | Caddy's state: the key of `*.greyrock.io` and the ACME account | 10 |
| Technitium on dns-02 | `kv/admin/approle/dns-02` | its `secret_id` | its role and policy; the whole disk | 11, task 4 |
| Caddy on dns-01 | `kv/hosts/dns-01/desec-caddy`, `google-trust-services-eab-caddy` | deSEC: `caddy - dns-01` | Caddy's state, the same | 10 |
| `dns-sync` | `kv/hosts/dns-01/netbox-dns-sync`, `technitium-dns-sync` | NetBox: its token and webhook with its secret | | 10 |
| The Technitium external-dns | `kv/cluster/technitium-external-dns` | nothing, its server is gone | the ExternalSecret and its Secret, by Flux | 10 |
| Technitium's own logins | `kv/hosts/dns-01/technitium-backup`, `kv/shared/technitium` | nothing, its server is gone | | 10 |
| Technitium's backups | `kv/hosts/dns-01/technitium-backups-age`, `backblaze-b2-technitium-backups` | Backblaze: the key and the bucket | the age key in 1Password; Technitium's state on dns-01 | 11, task 4 |
| The copy of `greyrock.io` that no node will have | `kv/hosts/dns-03/bind-cluster-tsig` | nothing; the cluster's secondaries forget it | | 2, task 2 |
| The RB5009's users | `kv/cluster/mikrotik-cert-updater`, `kv/cluster/mikrotik-netbox-inbound`, as far as no switch uses them | the router is reset | | 4, task 3 |
| NetBox | its own, and those of its readers and writers | NetBox goes; the router, switch and Unleashed logins that only it used | its database backup, after 30 days | 11, task 7 |
| dns-01's AppRole | `kv/admin/approle/dns-01` | its `secret_id` | the unlocker's data and keys on the host | 12, task 4 |

The two resolvers keep their WireGuard keys, Gatus and Caddy credentials, which move to sops in step 12; their AppRoles end there.

## Review focus

What the design implies, no single task would think of, and someone would notice. Each has its test in the step named.

1. An alias under `greyrock.io` whose target does not exist answers NXDOMAIN **with** the alias in it. It must not be asked again publicly (the VM test `dns`).
2. A client that sends its own EDNS client subnet must not be able to pick another network's blocklists (the VM test `dns`).
3. The house loses the internet: cached names must still come from Knot, although every health check of an upstream fails (the VM test `dns`).
4. A device names itself `unleashed`, `dns-01` or like another device: it gets an address and no DNS name (the VM test `dhcp`; step 4, task 2).
5. The NAS starts before Kea after a power cut: it must get its address and its services without help once Kea is there (step 5, task 1).
6. The router's own deployment cuts the house off, or takes away the way to undo it ([the router](gateway.md#safe-by-itself); step 3, task 2).
7. An old Kea starts again beside the gateway's, because a reboot brought it back: two servers that do not know of each other (step 4, task 1).
8. The gateway is reinstalled and BIND starts with empty zones: every copy would follow it (the VM test `dhcp`; step 2, task 1, and with the real firewall step 3, task 2).
9. A file for a new host is encrypted for a classical key as well, and nobody notices ([secrets](secrets-plan.md#the-age-keys); step 1).
10. Blocky answers and blocks nothing: the node must stop announcing (step 2, task 3).
11. The reservations file is encrypted as YAML, and every device name in it is public (step 2, task 1).

## Handing over

The owner wants the implementation done with little context (2026-12-31). So **each step gets a fresh session**, and in steps 2
to 5 each task or group of tasks that runs beside the others. Kea's move is done by one session from start to end. Inside a
session, subagents build and review the separate pieces, each with only its task's text and the files it names. The session keeps the pull requests, the merges, the
live checks and the talk with the owner. A session never goes on to the next step.

When it finishes:

1. Every box is ticked with command, result and date; what differed from the plan is written where it differed.
2. The step file's "Record" section is filled in. The next step reads only that, so an address, a port or an option that changed is also changed in
   [the table above](#names-used-in-every-step).
3. The ticks go in with the step's last pull request, or in a pull request with only documentation if that one is merged.
4. The report to the owner says what is live, what was proven, what is open, and the go the next step needs. The next session starts from this page.

A session that stops halfway leaves its branch pushed and a line under the task: what is done, what is not, and whether anything live is between two states.
