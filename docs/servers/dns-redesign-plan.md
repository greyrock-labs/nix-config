# DNS without Technitium: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement one step file, task by task. Steps use checkbox (`- [ ]`)
> syntax for tracking. Tick a box only with the command and result that verified it, on the line below it.

**Goal:** dnsdist, Blocky, Knot Resolver and BIND on dns-01, dns-02 and dns-03 behind `10.1.25.22`, BIND in the cluster for `greyrock.io`, Knot on the
VPSs, and no Technitium.

**Architecture:** the [design](dns-redesign.md). Its decisions are closed.

**Tech stack:** NixOS (`nixpkgs-stable`), dnsdist 2.1.3, Blocky 0.38.0, Knot Resolver 6.5.1, BIND 9.20, Kea 3.2.1, FRR, Vector, Flux, external-dns, Cilium.

**Read for a step:** this page, the design, the `AGENTS.md` of the repository you change, and the one step file. The step file names anything else.

## Steps

| Step | File | Repositories and pull requests | Owner's go | Before it starts | It leaves |
|---|---|---|---|---|---|
| 1 | [VPSs to Knot](dns-redesign-plan/step-1-vps-knot.md) | nix-config 2, home-ops 1 | no | nothing | Knot on both VPSs, the check name `upstream-check.internal.greyrock.io` |
| 2 | [dns-03, the cluster's BIND, Kea](dns-redesign-plan/step-2-new-stack.md) | nix-config 7, home-ops 5 | no; the owner installs dns-03 and the NAS's switch waits for their word | step 1 live | The whole new stack, serving nobody; both writers of both zones; the results table |
| 3 | [Compare](dns-redesign-plan/step-3-compare.md) | nix-config 1 | no | step 2 live, NAS on DHCP, a full day of renewals | The comparison script and an explained list of differences |
| 4 | [Shared address](dns-redesign-plan/step-4-shared-address.md) | nix-config 3, home-ops 1; router | **yes** | step 3 without an open difference; every "before step 4" result good | `10.1.25.22` from dns-03, VLAN 50 on it |
| 5 | [dns-02](dns-redesign-plan/step-5-dns-02.md) | nix-config 2, home-ops 1 | **yes** | step 4 live for a day | Two nodes, ECMP tested |
| 6 | [Everyone](dns-redesign-plan/step-6-everyone.md) | nix-config 1, home-ops 1; router, switches, Talos | **yes** | step 5 live for a day | Nothing asks dns-01's Technitium |
| 7 | [dns-01](dns-redesign-plan/step-7-dns-01.md) | nix-config 2, home-ops 2 | **yes** | a day without queries to dns-01's Technitium | Three nodes, no Technitium |
| 8 | [Clean-up](dns-redesign-plan/step-8-clean-up.md) | nix-config 1, home-ops 1; the last part 30 days after step 7 | **yes** | step 7 live | No leftovers |

A step is live when its last box is ticked. Then, and not before, the next one starts.

**In parallel:** inside step 2 only; its file has the order. Steps never overlap.

## Global constraints

- A merge to nix-config `main` deploys by itself (comin): dns-02 and resolver-02 at once, dns-01 and resolver-01 30 minutes later. A merge in home-ops deploys
  through Flux. Never merge a pull request that changes both hosts of a pair in a way that can break both; the step files split those.
- Every change is a pull request as `greyrock-agent-smith`, through `tgit` and `tgh`. One goal each, in its own worktree. Commits have no `Co-Authored-By`
  line (`AGENTS.md`).
- No full builds on this machine; CI builds every host. Run `scripts/flake-lint.sh`, `scripts/flake-check.sh` and, for step 2 on, the VM test `dns`.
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
| dns-03 | `addresses.dns-03.address`, chosen in step 2 |
| Cluster secondaries | `addresses.clusterDns` = `[ "10.1.25.45" "10.1.25.46" ]`, checked in step 2 |
| Traits | `dnsNode` (the new stack), `kea` (Kea and `kea-sync`), `dns` (Technitium until step 7) |
| Options | `mySystem.dnsNode.{address,announce,clusterServers,fallback,primary.{enable,firstInstall,updaters,secondaries}}` |
| Ports on a node | dnsdist 53, and `127.0.0.1:5304` (always recursion); BIND 5301 on loopback and the node's address; Knot `127.0.0.1:5302`; Blocky `127.0.0.1:5303` |
| Metrics on a node | `http://<node>:9153/{dnsdist,blocky,knot,bind}/metrics` |
| Check names | `blocky-check`, `knot-check` and `upstream-check`, each under `internal.greyrock.io`; held by Blocky, the node's Knot and the VPSs' Knot, in no zone |
| TSIG key names | `kea-<host>`, `transfer-<host>`, `cluster-<host>`, `external-dns`, `external-dns-crd`, `cluster-transfer`; all `hmac-sha256` |
| Field in OpenBao | `secret` (base64), the only one in each path of the design's "Secrets" |
| VM test | `.#checks.x86_64-linux.dns`, `nixos/tests/dns.nix` and `dns.py` |

## Making a TSIG key

With the agent's own token in `BAO_TOKEN` (home-ops `.agents/instructions/openbao.instructions.md`). Example for `kv/hosts/dns-01/kea-ddns-tsig`; first check that
the path does not exist and that nothing in either repository reads it.

```sh
openssl rand -base64 32 | tr -d '\n' | bao kv put -mount=kv hosts/dns-01/kea-ddns-tsig secret=- >/dev/null
bao kv metadata patch -mount=kv -custom-metadata=issuer="generated with openssl; checked by BIND on dns-03" \
  -custom-metadata=name=kea-dns-01 -custom-metadata=used_by="Kea on dns-01" hosts/dns-01/kea-ddns-tsig
bao kv get -mount=kv -field=secret hosts/dns-01/kea-ddns-tsig | base64 -d | wc -c   # 32
```

Compare its SHA-256 with the other TSIG paths' without printing either. The pull request's record: name, issuer, path with key, used by.

## Review focus

What the design implies, no single task would think of, and someone would notice. Each has its test in the step named.

1. An alias under `greyrock.io` whose target does not exist answers NXDOMAIN **with** the alias in it. It must not be asked again publicly (step 2, task 3).
2. A client that sends its own EDNS client subnet must not be able to pick another network's blocklists (step 2, task 3).
3. The house loses the internet: cached names must still come from Knot, although every health check of an upstream fails (step 2, task 3).
4. A device names itself `unleashed`, `dns-01` or like another device: it gets an address and no DNS name (step 2, tasks 3 and 7).
5. The NAS starts before Kea after a power cut: it must get its address and its services without help once Kea is there (step 2, task 4).

## Handing over

The owner wants the implementation done with little context (2026-12-31). So **each step gets a fresh session**, and in step 2 each task or group of tasks that runs
beside the others. Inside a session, subagents build and review the separate pieces, each with only its task's text and the files it names. The session keeps
the pull requests, the merges, the live checks and the talk with the owner. A session never goes on to the next step.

When it finishes:

1. Every box is ticked with command, result and date; what differed from the plan is written where it differed.
2. The step file's "Record" section is filled in. The next step reads only that, so an address, a port or an option that changed is also changed in
   [the table above](#names-used-in-every-step).
3. The ticks go in with the step's last pull request, or in a pull request with only documentation if that one is merged.
4. The report to the owner says what is live, what was proven, what is open, and the go the next step needs. The next session starts from this page.

A session that stops halfway leaves its branch pushed and a line under the task: what is done, what is not, and whether anything live is between two states.
