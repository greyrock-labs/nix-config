# Step 6: compare

Part of the [plan](../dns-redesign-plan.md); spec: [design](../dns-redesign.md).

**Now:** ns-01 runs the whole new DNS and serves nobody. Technitium answers everyone.

**After it:** every name in both zones and a day of real questions were asked of Technitium and of ns-01, and every difference has an explanation and, where it needs one, a fix.

**Interfaces**

- Consumes: ns-01's address and the results recorded in [step 5](step-05-ns-01.md#record), and the name conflicts recorded in [step 4](step-04-dhcp.md#record).
- Produces: `scripts/compare-dns.py`, which steps 8 and 10 run again, and the table of differences below.

**Start only when**

- [ ] Kea has written names without the pilot list for 24 hours, and the NAS has been on DHCP for at least one renewal.
- [ ] The rows of step 4's and step 5's results that block step 6 are good, and ns-01 and both external-dns have been live for a day.

## Task 1: the script

One pull request, nix-config: `scripts/compare-dns.py`, `scripts/test-compare-dns.py` (called from `nixos/tests/lint.nix`), and this file with the results.

- [ ] Usage: `compare-dns.py --old 10.1.20.23 --new <ns-01> --names FILE [--rate 50]`. FILE has one `name type` per line. Python with `dnspython`
  (`nix shell nixpkgs#python3Packages.dnspython`, or a `python3.withPackages`); no other dependency. It only asks questions.
- [ ] `compare(old: Answer, new: Answer, owned: bool) -> str | None` returns the first kind of the table that fits, or `None`. `owned`: the name comes from the zones' files of task 2 or lies in
  one of our zones. `Answer` is a dataclass with `rcode: str`, `cnames: tuple[str, ...]` and `data: frozenset[str]`; TTL and order
  do not count.

  | Kind | When |
  |---|---|
  | `timeout` | one did not answer, on three tries |
  | `blocked` | one is NXDOMAIN and the other NOERROR, for a name that is not ours |
  | `rcode` | the codes differ otherwise |
  | `alias` | the chain differs, for a name of ours |
  | `empty` | one has data and the other none, both NOERROR |
  | `data` | the records differ, for a name of ours, whatever the type |
  | `private` | either has a private address and the sets differ |

  For a name that is not ours, two different sets of public addresses are **not** a difference: networks like Akamai answer each question differently.
- [ ] Tests, one per kind, and `test_public_addresses_may_differ`, `test_owned_public_addresses_may_not`, `test_owned_ptrs_differ`, `test_blocked_before_rcode`, `test_nxdomain_against_servfail_is_rcode`, `test_ttl_and_order_do_not_count`. Fail first, then pass.
- [ ] Output: a count per kind, then one line per difference. Exit 1 if there are any. It never prints which client asked for a name.
- [ ] Negative test, by hand: a name that only one server has is reported.

## Task 2: the names

- [ ] Export both zones from dns-01's Technitium (`zones/export`, with the `tech` function of [the dns-02 install](../README.md#install-step-19), step 1 there). Leave out external-dns's TXT records (their
  names differ on purpose), SOA and NS.
- [ ] For the names only the new side has: transfer `internal.greyrock.io` from ns-01 (on ns-01, with its own key, or the owner), and `greyrock.io` from the cluster's primary, in its pod with the cluster's key, because no node has that zone.
- [ ] Ask both servers for the union. PTRs for every address in the two reverse zones.
- [ ] The files hold names of the household's devices: keep them in `$XDG_RUNTIME_DIR` and delete them at the end. Do not commit them.

## Task 3: a day's questions

- [ ] Take one day from Technitium's query log on dns-01 and dns-02 (`logs/query`, app `Query Logs (Sqlite)`), reduced on the way out to distinct `name type`, split by the group of the client: filtered, unfiltered,
  guest. Nothing about clients leaves the servers.
- [ ] Ask each group from a machine in that group: filtered from VLAN 10, unfiltered from a server on VLAN 20, guest from a device on the guest Wi-Fi (a sample of 200 is enough there). dnsdist overwrites a
  client's own subnet option, so the group cannot be faked.
- [ ] At 50 questions a second. Both blackbox probes of dns-01 stay 1 during it.
- [ ] Measure too: median and 95th percentile of ns-01's answers for names it has not cached, against Technitium's.

## Task 4: explain

- [ ] Expected, one line each in the table and no fix:
  - PTRs of addresses outside `1.10` and `255.255.10`, if Technitium has any: BIND answers them with an empty zone.
  - Names of reserved devices that are off (`living-room-tv` and `withings-thermometer` on 2026-12-31): they come back with their next lease.
  - New names of unreserved devices, only on ns-01.
  - `mask.icloud.com` and `mask-h2.icloud.com` are NXDOMAIN and `resolver.arpa` has no data, for every group (the design's rules A and B).
  - Guests get no internal name, and for a name under `greyrock.io` the public answer or none; only `voucher.greyrock.io` is the same (rules C to E).
  - Subdomains of names on the two plain lists (HaGeZi DGA, ShadowWhisperer Typo).
  - Rebinding: Blocky answers a blocked address with an empty NOERROR, for the whole answer; compare it with what Technitium's app gives.
  - Lists fetched at different times. Ask the name again after both have refreshed.
- [ ] Everything else is a fault until shown otherwise. Fix it in its own pull request (`fix(dns-node): …`), run the script again, and write what it was.
- [ ] The names that something depends on, by hand and with the application where there is one: `bao`, `s3`, `niks3`, `auth`, `nas.internal`, `k8s.internal`, `unleashed.internal`, `wpad.internal`, `k8s-01.internal`,
  `victoria-logs`, both `status-resolver-*`, and the public `greyrock.io MX`.
- [ ] An alias under `greyrock.io` that points at a public-only name under `greyrock.io`: BIND answers it NXDOMAIN, because it holds the zone. If there is one, it is in the differences. The fix is an
  address, or a target that the zone has, at the DNSEndpoint: the cluster's BIND follows no alias out of its zone.

## Differences

| Name or kind | Technitium | ns-01 | Why | Done |
|---|---|---|---|---|

## Gate

Step 7 may be asked for when the script's last run has only lines this table explains, and the run is from the day before or later.

## Record

- [ ] Numbers: names, questions per group, differences per kind, both latencies.
