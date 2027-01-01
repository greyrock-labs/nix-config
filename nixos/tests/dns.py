# The DNS nodes, from their first boot to a power cut (dns.nix).
import json
import re
import time

INTERNAL, CLUSTER = "internal.greyrock.io", "greyrock.io"
COPIED = (INTERNAL, "1.10.in-addr.arpa", "255.255.10.in-addr.arpa")
NS1, NS2, GATEWAY = "10.1.20.34", "10.1.20.35", "10.255.0.1"
PROM = "/run/dns-shared/dns.prom"
# Who asks: a filtered client, a guest and a server.
FILTERED, GUEST, SERVER = "10.1.50.5", "192.168.23.5", "10.1.20.9"
# The answers of outside's two public resolvers for the same name.
BY_VPS, BY_FALLBACK = "198.51.100.2", "198.51.100.3"
TUNNELS, FALLBACKS = ("10.254.53.2", "10.254.53.6"), ("9.9.9.9", "1.1.1.1")


def wait_for(what, check, timeout=60):
    """Returns the seconds it took."""
    start = time.monotonic()
    while not check():
        assert time.monotonic() - start < timeout, f"timed out after {timeout} s: {what}"
        time.sleep(0.3)
    seconds = time.monotonic() - start
    assert seconds <= timeout, f"only after {seconds:.1f} s, not {timeout}: {what}"
    return seconds


class Answer:
    """What dig got; `status` is None when nothing came."""

    def __init__(self, text, seconds):
        self.text, self.seconds = text, seconds
        found = re.search(r"status: (\w+)", text)
        self.status = found and found[1]
        flags = re.search(r"flags:([^;]*);", text)
        self.authority = bool(flags) and " aa" in flags[1]
        rows = [line.split(None, 4) for line in text.splitlines() if line and line[0] != ";"]
        self.ttls = [int(row[1]) for row in rows]
        self.records = [(row[3], row[4]) for row in rows]

    def data(self, kind="A"):
        return [data for k, data in self.records if k == kind]

    def __repr__(self):
        return f"{self.status} {self.records} in {self.seconds:.1f} s"


def ask(name, kind="A", source=FILTERED, at=NS1, options="", seconds=2):
    """One try, as long as a client waits."""
    machine = client if source in (FILTERED, GUEST) else outside
    start = time.monotonic()
    text = machine.execute(f"dig -b {source} @{at} +time={seconds} +tries=1 +noall +comments +answer {options} {name} {kind}")[1]
    return Answer(text, time.monotonic() - start)


def serial(machine, zone, at="127.0.0.1 -p 5301"):
    found = machine.execute(f"dig @{at} +time=1 +tries=1 +short {zone} SOA")[1].split()
    return int(found[2]) if len(found) == 7 else None


def has_copies(node):
    return all(serial(node, zone) is not None and serial(node, zone) == serial(gateway, zone) for zone in COPIED)


def works(at=NS1):
    """Every part of the node has come up."""
    return (
        ask(f"ns-03.{INTERNAL}", at=at).data() == ["10.1.20.36"]
        and ask("app.greyrock.io", at=at).data() == ["10.1.25.42"]
        and ask("www.public.example", at=at).data() == ["198.51.100.10"]
        and ask("ads.public.example", at=at).status == "NXDOMAIN"
    )


def announced():
    return "proto bgp" in outside.succeed(f"ip route show {SHARED}")


def asked_vps(name):
    """Whether any node asked a VPS for this name. Knot mixes upper and lower case."""
    time.sleep(1)
    return outside.execute(f"grep -iF ' {name}. ' /var/log/asked")[0] == 0


def block(addresses, on=True):
    for address in addresses:
        outside.succeed(f"iptables -{'I' if on else 'D'} INPUT -d {address} -j DROP")


def update(*lines):
    """Change internal.greyrock.io on the router."""
    text = "".join(f"update {line}\\n" for line in lines)
    gateway.succeed(f"printf 'server 127.0.0.1 5301\\nzone {INTERNAL}\\n{text}send\\n' | runuser -u named -- nsupdate -k /run/named/session.key")


def boot(*nodes):
    for node in nodes:
        node.start()
    for node in nodes:
        node.succeed("systemctl start network-online.target")


def value(text, name):
    """The value of a metric, None when it is not there."""
    found = re.search(rf"^{re.escape(name)} (\S+)$", text, re.M)
    return found and float(found[1])


def metric(node, file, name):
    return value(node.execute(f"cat {file}")[1], name)


def cut_power(*nodes):
    for node in nodes:
        node.succeed("sync")
    for node in nodes:
        node.crash()


with subtest("cluster-away: a node comes up and announces while the cluster answers nothing"):
    boot(outside)
    outside.wait_for_unit("coredns")
    outside.succeed("systemctl stop bind")
    boot(client, gateway, ns1, ns2)
    gateway.wait_until_succeeds("test -s /var/lib/dns-static/applied.json")
    for node in (ns1, ns2):
        wait_for(f"{node.name} has the internal zones", lambda: has_copies(node), 120)
    print(f"announced after {wait_for('the announcement', announced, 120):.1f} s")
    for at in (NS1, NS2, SHARED):
        wait_for("internal names", lambda: ask(f"ns-03.{INTERNAL}", at=at).data() == ["10.1.20.36"])
        wait_for("public names", lambda: ask("www.public.example", at=at).data() == ["198.51.100.10"])
    answer = ask("app.greyrock.io")
    assert answer.status == "SERVFAIL", answer
    assert ask("greyrock.io", "MX").data("MX") == ["10 mail.public.example."]
    outside.succeed("systemctl start bind")
    for at in (NS1, NS2, SHARED):
        wait_for("the whole stack", lambda: works(at))

with subtest("announce: only the node that is meant to, and both look after themselves"):
    assert ns2.execute(f"ip addr | grep -F {SHARED}")[0] != 0
    for unit in ("bgpd", "frr"):
        ns2.fail(f"systemctl cat {unit}")
    for node, wanted in ((ns1, 1), (ns2, 0)):
        expected = {f"dns_shared_address_{name}": wanted for name in ("wanted", "announced")}
        expected |= {f'dns_shared_address_check{{part="{part}"}}': 1 for part in ("bind", "blocky", "knot")}

        def healthy():
            text = node.execute(f"cat {PROM}")[1]
            return all(value(text, name) == number for name, number in expected.items())

        wait_for(f"{node.name} says so", healthy, 30)
    # By the timer, half a minute after the boot: nothing here has started it yet.
    ns1.wait_until_succeeds("test -s /run/dns-probes/probes.prom", timeout=60)

with subtest("bgp: one session, with the switch, and no route is taken from it"):
    # It has come, as ns1 keeps what it is sent for this test, and is not used.
    ns1.wait_until_succeeds("vtysh -c 'show bgp ipv4 unicast neighbors 10.1.20.1 received-routes' | grep -F 203.0.113.0")
    peers = json.loads(ns1.succeed("vtysh -c 'show bgp ipv4 unicast summary json'"))["peers"]
    assert {peer: row["state"] for peer, row in peers.items()} == {"10.1.20.1": "Established"}, peers
    ns1.fail("ip route | grep -F 203.0.113.0/24")
    ns1.fail("vtysh -c 'show bgp ipv4 unicast' | grep -F 203.0.113.0")

with subtest("transfer: a change is on both nodes at once, and only the right key may copy a zone"):
    update(f"add probe.{INTERNAL} 60 A 192.0.2.9")
    for at in (NS2, NS1):
        wait_for(f"the change is on {at}", lambda: ask(f"probe.{INTERNAL}", at=at).data() == ["192.0.2.9"], 5)

    def copy(machine, server, zone, key=None):
        option = f"-y hmac-sha256:{key}:{KEYS[key]}" if key else ""
        return "XFR size" in machine.execute(f"dig @{server} -p 5301 +time=3 +tries=1 +onesoa {option} {zone} AXFR")[1]

    # From the router, and back to it when it has lost a zone.
    assert copy(ns1, GATEWAY, INTERNAL, "transfer-ns-01") and not copy(ns1, GATEWAY, INTERNAL)
    assert copy(gateway, NS1, INTERNAL, "transfer-ns-01")
    assert not copy(gateway, NS1, INTERNAL) and not copy(gateway, NS1, INTERNAL, "transfer-ns-02")
    # Nobody else reaches BIND, the cluster's nodes neither.
    assert serial(gateway, INTERNAL, at=f"{NS1} -p 5301") is not None
    for source in (SERVER, "10.1.20.10"):
        outside.fail(f"dig -b {source} +tries=1 +time=2 @{NS1} -p 5301 {INTERNAL} SOA")

with subtest("split: greyrock.io from the cluster, and from outside what the cluster does not know"):
    for source in (FILTERED, SERVER):
        assert ask("app.greyrock.io", source=source).data() == ["10.1.25.42"]
        assert ask("public.greyrock.io", source=source).data() == ["198.51.100.15"]
        assert ask("greyrock.io", "MX", source=source).data("MX") == ["10 mail.public.example."]
    empty = ask("app.greyrock.io", "TXT")
    assert (empty.status, empty.records) == ("NOERROR", []), empty
    assert asked_vps("public.greyrock.io") and not asked_vps("app.greyrock.io")

with subtest("restart-in-time: a name the cluster does not know takes the way over recursion within a client's two seconds"):
    for n in range(5):
        for options in ("", "+tcp"):
            answer = ask(f"n{n}{options[1:]}.fresh.greyrock.io", options=options)
            print(answer)
            assert answer.data() == ["198.51.100.16"], answer

with subtest("alias: within greyrock.io, and from the house's names to an internal and to a public one, with the address"):
    update(
        f"add to-internal.{INTERNAL} 300 CNAME ns-03.{INTERNAL}",
        f"add to-public.{INTERNAL} 300 CNAME www.public.example",
        f"add to-fallback.{INTERNAL} 300 CNAME alias.which.public.example",
        f"add to-one2.{INTERNAL} 300 CNAME alias2.which.public.example",
        f"add to-one6.{INTERNAL} 300 CNAME alias6.which.public.example",
        f"add to-short.{INTERNAL} 300 CNAME short.public.example",
    )
    wait_for("the aliases", lambda: has_copies(ns1) and has_copies(ns2), 10)
    for name, target, address in (
        ("alias.greyrock.io", "app.greyrock.io.", "10.1.25.42"),
        (f"to-internal.{INTERNAL}", f"ns-03.{INTERNAL}.", "10.1.20.36"),
        (f"to-public.{INTERNAL}", "www.public.example.", "198.51.100.10"),
    ):
        answer = ask(name)
        assert answer.records == [("CNAME", target), ("A", address)], answer

with subtest("alias-without-target: NXDOMAIN with the alias in it, and not asked for outside"):
    answer = ask("missing-target.greyrock.io")
    assert (answer.status, answer.records) == ("NXDOMAIN", [("CNAME", "nobody.greyrock.io.")]), answer
    assert not asked_vps("missing-target.greyrock.io") and not asked_vps("nobody.greyrock.io")

with subtest("no-way-around: no iCloud Private Relay and no data for resolver.arpa, for everyone"):
    def no_way_around():
        for source in (FILTERED, SERVER, GUEST):
            for name in ("mask.icloud.com", "mask-h2.icloud.com"):
                assert ask(name, source=source).status == "NXDOMAIN", (name, source)
            for kind in ("SVCB", "TXT"):
                answer = ask("_dns.resolver.arpa", kind, source=source)
                assert (answer.status, answer.records) == ("NOERROR", []), answer

    no_way_around()
    assert ask("mask-api.icloud.com").data() == ["198.51.100.21"]

with subtest("guests: of the house only voucher.greyrock.io, and the internet's address for the rest"):
    assert ask("voucher.greyrock.io", source=GUEST).data() == ["10.1.25.42"]
    assert ask("x.voucher.greyrock.io", source=SERVER).data() == ["10.1.25.42"]
    answer = ask("x.voucher.greyrock.io", source=GUEST)
    assert (answer.status, answer.records) == ("NXDOMAIN", []), answer
    for name, kind in ((f"ns-03.{INTERNAL}", "A"), ("36.20.1.10.in-addr.arpa", "PTR"), (f"bind-check.{INTERNAL}", "A")):
        answer = ask(name, kind, source=GUEST)
        assert (answer.status, answer.records) == ("NXDOMAIN", []), answer
        assert not asked_vps(name)
    assert ask("only-here.greyrock.io").data() == ["10.1.25.42"]
    answer = ask("only-here.greyrock.io", source=GUEST)
    assert (answer.status, answer.records) == ("NXDOMAIN", []), answer
    for source, address in ((FILTERED, "10.1.25.42"), (SERVER, "10.1.25.42"), (GUEST, "198.51.100.19")):
        assert ask("both.greyrock.io", source=source).data() == [address], source
    # A label in front of what a guest may ask does not open the house.
    assert ask(f"voucher.greyrock.io.{INTERNAL}", source=GUEST).status == "NXDOMAIN"
    # When the cluster does not have the page, guests do not get the internet's address for it, as everyone else does.
    def without_voucher():
        everyone, guest = ask("voucher.greyrock.io", source=SERVER), ask("voucher.greyrock.io", source=GUEST)
        return everyone.data() == ["198.51.100.22"] and (guest.status, guest.records) == ("NXDOMAIN", [])

    zone = outside.succeed("readlink -f /etc/greyrock.io.zone").strip()
    outside.succeed(f"grep -v voucher {zone} >/root/zone; mount --bind /root/zone {zone}; systemctl restart bind")
    wait_for("the cluster without the page", without_voucher, 90)
    outside.succeed(f"umount {zone}; systemctl restart bind")
    wait_for("the page is back", lambda: ask("voucher.greyrock.io", source=GUEST).data() == ["10.1.25.42"], 90)

with subtest("reverse: every private name is answered here"):
    assert ask("36.20.1.10.in-addr.arpa", "PTR").data("PTR") == [f"ns-03.{INTERNAL}."]
    for name in ("9.9.168.192", "9.9.16.172", "9.9.31.172", "9.9.9.10"):
        for source in (FILTERED, SERVER):
            answer = ask(f"{name}.in-addr.arpa", "PTR", source=source)
            assert answer.status == "NXDOMAIN" and answer.authority, answer
        assert not asked_vps(f"{name}.in-addr.arpa")

with subtest("groups: what each network is refused, with everything below it"):
    for name in ("ads.public.example", "sub.ads.public.example"):
        blocked = ask(name, options="+authority")
        assert blocked.status == "NXDOMAIN" and blocked.ttls and max(blocked.ttls) <= 120, blocked.text
        for source in (GUEST, SERVER):
            assert ask(name, source=source).data() == ["198.51.100.13"]
    assert ask("adult.public.example", source=GUEST).status == "NXDOMAIN"
    assert ask("adult.public.example").data() == ["198.51.100.14"]

with subtest("spoofed-subnet: a client cannot name another network to get its lists"):
    for subnet in (GUEST, "10.1.20.5"):
        assert ask("ads.public.example", options=f"+subnet={subnet}/32").status == "NXDOMAIN"

with subtest("rebinding: a public name with a private address has none, except the allowed ones"):
    answer = ask("evil.public.example")
    assert (answer.status, answer.records) == ("NOERROR", []), answer
    assert ask("home.plex.direct").data() == ["10.6.6.7"]
    assert ask("app.greyrock.io").data() == ["10.1.25.42"]

with subtest("servfail-fallback: what the VPSs cannot answer comes from the public resolvers, over TLS"):
    for name, address in (("servfail.public.example", "198.51.100.12"), ("servfail.greyrock.io", "198.51.100.17")):
        for source, options in ((SERVER, ""), (FILTERED, ""), (SERVER, "+tcp")):
            answer = ask(name, source=source, options=options)
            print(answer)
            assert answer.data() == [address], answer
        outside.succeed(f"journalctl -u coredns | grep -i 'fallback {name}'")
    # Everything else did not go there.
    outside.fail("journalctl -u coredns | grep -i 'fallback www.public.example'")

with subtest("fallback-certificate: a fallback with a certificate for another name is not used"):
    def certificate(kind):
        for part in ("crt", "key"):
            outside.succeed(f"install -m 0644 /etc/wrong-certificate/{kind}.{part} /run/dot/tls.{part}")
        outside.succeed("systemctl restart coredns")
        outside.wait_for_unit("coredns")
        time.sleep(5)

    certificate("wrong")
    for at in FALLBACKS:
        outside.succeed(
            f"dig @{at} +tls-ca=/etc/wrong-certificate/ca.crt +tls-hostname=dns.example.org +short servfail.public.example | grep -x 198.51.100.12"
        )
    answer = ask("servfail.public.example", source=SERVER)
    assert not answer.records, answer
    certificate("right")
    wait_for("the fallback is used again", lambda: ask("servfail.public.example", source=SERVER).data() == ["198.51.100.12"])

with subtest("query-log: a query reaches VictoriaLogs once, also when that was down"):
    def rows():
        # The last line can still be on its way to the file.
        return [json.loads(line) for line in outside.execute("cat /var/log/insert.jsonl")[1].split("\n")[:-1]]

    def logged(name):
        return [row for row in rows() if row.get("question_name") == name]

    def arrived(name):
        # Vector sometimes hands on the newest entry only with the next one, and on a real node there always is a next one.
        ask("next.which.public.example")
        return logged(name)

    def one(name):
        wait_for(f"{name} in the log", lambda: arrived(name), 90)
        found = logged(name)
        assert len(found) == 1, found
        return found[0]

    ask("first.which.public.example")
    row = one("first.which.public.example")
    print(row)
    assert (row["node"], row["app"], row["client_ip"]) == ("ns-01", "blocky", FILTERED), row
    assert BY_VPS in row["answer"] and row["response_reason"] and row["message"] and row["timestamp"], row
    assert ask("tcp.ads.public.example", options="+tcp").status == "NXDOMAIN"
    wait_for("the blocked query", lambda: any("filtered" in row["response_reason"] for row in arrived("tcp.ads.public.example")), 30)
    outside.succeed("systemctl stop victorialogs")
    ask("second.which.public.example")
    time.sleep(60)
    assert not logged("second.which.public.example")
    outside.succeed("systemctl start victorialogs")
    one("second.which.public.example")
    time.sleep(10)
    assert len(logged("second.which.public.example")) == 1
    # The health checks would be most of the log.
    for name in (f"blocky-check.{INTERNAL}", "dns-check.doubleclick.net"):
        assert not logged(name), name
    # Of the name that is probed once a minute only what a client asks.
    ns1.succeed("systemctl start dns-probes")
    ask("example.com")
    assert one("example.com")["client_ip"] == FILTERED
    # The switch's own, which it asks with its address in VLAN 10.
    ns1.succeed("dig @127.0.0.1 -p 5303 +subnet=10.1.10.1/32 switch.which.public.example")
    assert one("switch.which.public.example")["client_ip"] == "10.1.10.1"
    # The rest of the journal comes too, with the unit's name.
    ns1.succeed("systemd-run --unit=journal-marker echo from-the-journal")
    wait_for("the journal", lambda: [row for row in rows()
        if (row["app"], row["message"], row["node"]) == ("journal-marker", "from-the-journal", "ns-01")], 30)
    paths = outside.succeed("sort -u /var/log/insert.paths").split()
    assert paths == ["/insert/jsonline?_stream_fields=node,app&_msg_field=message&_time_field=timestamp"], paths

with subtest("metrics: all four parts on one port, gone when the part stops, and nothing but metrics"):
    def metrics():
        return outside.succeed(f"curl -sf --interface 10.1.20.10 http://{NS1}:9153/metrics")

    wanted = {
        "dnsdist": "dnsdist_queries",
        "blocky": "blocky_query_total",
        "knot": "resolver_request_total",
        "bind": "bind_up",
    }
    for part, name in wanted.items():
        wait_for(name, lambda: re.search(rf'^{name}\{{[^}}]*part="{part}"', metrics(), re.M), 60)
    assert re.search(r'^bind_up\{[^}]*\} 1\b', metrics(), re.M)
    assert re.search(r'^vector_.*\{', metrics(), re.M)
    # A histogram is still one, with the buckets of its source.
    kind, buckets = "# TYPE blocky_request_duration_seconds histogram", r'^blocky_request_duration_seconds_bucket\{.*le="([^"]+)"'
    direct = ns1.succeed("curl -sf http://127.0.0.1:4000/metrics")
    assert kind in direct and kind in metrics()
    assert {float(b) for b in re.findall(buckets, direct, re.M)} == {float(b) for b in re.findall(buckets, metrics(), re.M)}
    # What the alert about a missing query log looks at.
    counted = r'^vector_component_sent_events_total\{(?=[^}]*component_id="kinds")[^}]*output="queries"[^}]*\} [1-9]'
    wait_for("the count of queries in the log", lambda: re.search(counted, metrics(), re.M))
    for path in ("", "config", "api/blocking/disable", "metrics/../api"):
        outside.fail(f"curl -sf --path-as-is --interface 10.1.20.10 http://{NS1}:9153/{path}")
    outside.fail(f"curl -sf -X POST --interface 10.1.20.10 http://{NS1}:9153/metrics")
    outside.fail(f"curl -sf -m 3 --interface {SERVER} http://{NS1}:9153/metrics")
    for port in (4000, 8053, 8083, 8453, 9119):
        outside.fail(f"curl -s -m 3 --interface 10.1.20.10 http://{NS1}:{port}/")
    ns1.succeed("systemctl stop blocky")
    gone = wait_for("Blocky's metrics are gone", lambda: 'part="blocky"' not in metrics(), 120)
    print(f"gone after {gone:.0f} s")
    assert 'part="knot"' in metrics()
    ns1.succeed("systemctl start blocky")
    wait_for("Blocky's metrics are back", lambda: 'part="blocky"' in metrics())
    wait_for("the announcement", announced)

with subtest("probes: the filter, the copied zones and BGP, once a minute"):
    def probes():
        ns1.succeed("systemctl start dns-probes")
        text = ns1.succeed("cat /run/dns-probes/probes.prom")
        return [value(text, name) for name in (
            'dns_filter_probe_success{probe="blocked"}', 'dns_filter_probe_success{probe="public"}', 'dns_bgp_established{neighbor="10.1.20.1"}'
        )], text

    # The timer goes on by itself.
    written = ns1.succeed("stat -c %y /run/dns-probes/probes.prom")
    wait_for("the next run", lambda: ns1.execute("stat -c %y /run/dns-probes/probes.prom")[1] not in (written, ""), 90)
    values, text = probes()
    print(text)
    assert values == [1, 1, 1], text
    left = metric(ns1, "/run/dns-probes/probes.prom", f'dns_zone_expiry_timestamp_seconds{{zone="{INTERNAL}"}}') - int(ns1.succeed("date +%s"))
    assert 2419200 - 3600 < left <= 2419200, left
    assert "bind-check" not in text
    assert ns2.succeed("systemctl start dns-probes; cat /run/dns-probes/probes.prom").count("dns_zone_expiry_timestamp_seconds{") == 3
    outside.succeed("systemctl stop frr")
    wait_for("the session is gone", lambda: probes()[0][2] == 0, 60)
    assert probes()[0] == [1, 1, 0]
    outside.succeed("systemctl start frr")
    # Without the internet Knot still has the old answer for a day, so the probe fails only once Knot is gone too.
    block(TUNNELS + FALLBACKS)
    time.sleep(20)
    values, text = probes()
    print(text)
    assert values[:2] == [1, 1], text
    ns1.succeed("systemctl stop knot-resolver")
    values, text = probes()
    assert values[:2] == [1, 0], text
    ns1.succeed("systemctl start knot-resolver")
    block(TUNNELS + FALLBACKS, False)
    wait_for("the announcement", announced)
    # A BIND that hangs does not keep the old values: its zones count as gone, and a run that is cut off leaves nothing.
    ns1.succeed("systemctl stop dns-probes.timer; systemctl kill -s STOP bind")
    assert value(probes()[1], f'dns_zone_expiry_timestamp_seconds{{zone="{INTERNAL}"}}') == 0
    ns1.succeed("systemctl start --no-block dns-probes; sleep 1; systemctl kill -s KILL dns-probes")
    ns1.wait_until_succeeds("! [ -e /run/dns-probes/probes.prom ]", timeout=20)
    ns1.succeed("systemctl kill -s CONT bind; systemctl reset-failed dns-probes; systemctl start dns-probes.timer")
    wait_for("the announcement", announced)

with subtest("reboot-check: only while the other node answers"):
    ns1.succeed("/etc/reboot-check-dns-node")
    # Public names still resolve there, but the node is not fit to have the shared address.
    for unit in ("bind", "blocky", "knot-resolver"):
        ns2.succeed(f"systemctl stop {unit}")
        wait_for("ns2 still has public names", lambda: ask(f"{unit}{time.monotonic_ns()}.which.public.example", at=NS2, source=SERVER).records, 30)
        ns1.fail("/etc/reboot-check-dns-node")
        ns2.succeed(f"systemctl start {unit}")
        wait_for(f"ns2 answers with {unit}", lambda: ns1.execute("/etc/reboot-check-dns-node")[0] == 0)
    # Everything there works, but it gets no public name, not even an old one.
    block(TUNNELS + FALLBACKS)
    ns2.succeed("systemctl stop knot-resolver; rm -rf /var/cache/knot-resolver/*; systemctl start knot-resolver")
    wait_for("ns2 has no public names", lambda: "does not answer cloudflare.com" in ns1.execute("/etc/reboot-check-dns-node")[1], 60)
    block(TUNNELS + FALLBACKS, False)
    for at in (NS1, NS2):
        wait_for(f"{at} asks the VPSs again", lambda: ask(f"r{time.monotonic_ns()}.which.public.example", at=at, source=SERVER).data() == [BY_VPS])
    wait_for("ns2 answers", lambda: ns1.execute("/etc/reboot-check-dns-node")[0] == 0)
    ns2.succeed("systemctl stop dnsdist")
    ns1.fail("/etc/reboot-check-dns-node")
    ns2.succeed("systemctl start dnsdist")
    wait_for("ns2 answers", lambda: ns1.execute("/etc/reboot-check-dns-node")[0] == 0)

with subtest("one-tunnel-down: a VPS that is away costs a question some seconds at most"):
    for away in TUNNELS:
        block([away])
        answers = [ask(f"one{n}{'s' if source == SERVER else 'f'}{away[-1]}.which.public.example", source=source, seconds=5) for n in range(8) for source in (SERVER, FILTERED)]
        alias = ask(f"to-one{away[-1]}.{INTERNAL}", seconds=5)
        block([away], False)
        print(f"an alias without {away}: {alias}")
        assert alias.data() in ([BY_VPS], [BY_FALLBACK]), alias
        print(f"without {away}: {[round(answer.seconds, 1) for answer in answers]}")
        assert all(answer.data() in ([BY_VPS], [BY_FALLBACK]) for answer in answers), answers

with subtest("tunnels-down: new public names come from the fallback"):
    assert ask("before.which.public.example").data() == [BY_VPS]
    block(TUNNELS)
    seconds = wait_for("the fallback answers", lambda: ask(f"t{time.monotonic_ns()}.which.public.example").data() == [BY_FALLBACK])
    print(f"from the fallback after {seconds:.1f} s")
    for n in range(5):
        assert ask(f"down{n}.which.public.example").data() == [BY_FALLBACK]
    # What Blocky would get for the name it has to block comes from this node all the same.
    assert ns1.succeed("dig @127.0.0.1 -p 5304 +short dns-check.doubleclick.net").split() == ["192.0.2.57"]
    # An alias that BIND holds, to a public name, goes the same way.
    answer = ask(f"to-fallback.{INTERNAL}")
    assert answer.data() == [BY_FALLBACK], answer
    no_way_around()
    assert announced()
    block(TUNNELS, False)
    wait_for("the VPSs answer again", lambda: ask(f"t{time.monotonic_ns()}.which.public.example").data() == [BY_VPS])

with subtest("internet-down: a name asked before still has an answer, and the house's own names are not touched"):
    for name in ("short", "short2"):
        assert ask(f"{name}.public.example", source=SERVER).data() == ["198.51.100.11"]
    assert ask(f"to-short.{INTERNAL}").data() == ["198.51.100.11"]
    block(TUNNELS + FALLBACKS)
    time.sleep(15)
    for name, source in (("short", SERVER), ("short2", FILTERED), ("short", SERVER), ("short2", FILTERED)):
        answer = ask(f"{name}.public.example", source=source)
        print(f"stale, asked from {source}: {answer}")
        assert answer.data() == ["198.51.100.11"], answer
        time.sleep(2)
    answer = ask(f"to-short.{INTERNAL}")
    print(f"stale, through an alias: {answer}")
    assert answer.data() == ["198.51.100.11"], answer
    for name, address in ((f"ns-03.{INTERNAL}", "10.1.20.36"), ("app.greyrock.io", "10.1.25.42")):
        answer = ask(name, seconds=1)
        assert answer.data() == [address], answer
    time.sleep(15)
    assert announced()
    block(TUNNELS + FALLBACKS, False)
    wait_for("the VPSs answer again", lambda: ask(f"t{time.monotonic_ns()}.which.public.example").data() == [BY_VPS])

with subtest("lists-on-disk: Blocky starts with the lists it had when their source is gone"):
    outside.succeed("systemctl stop lists")
    ns1.succeed("systemctl restart blocky")
    wait_for("Blocky blocks", lambda: ask("ads.public.example").status == "NXDOMAIN", 20)
    assert ask("www.public.example").data() == ["198.51.100.10"]
    outside.succeed("systemctl start lists")
    wait_for("the announcement", announced)

with subtest("withdraw: a node that misses a part, or its power, is not asked any more"):
    for unit in ("dnsdist", "bind", "blocky", "knot-resolver"):
        ns1.succeed(f"systemctl stop {unit}")
        away = wait_for(f"withdrawn without {unit}", lambda: not announced(), 15)
        wait_for("the metric says so", lambda: "dns_shared_address_announced 0" in ns1.succeed(f"cat {PROM}"), 5)
        ns1.succeed(f"systemctl start {unit}")
        back = wait_for(f"announced with {unit}", announced, 45)
        print(f"{unit}: withdrawn after {away:.1f} s, back after {back:.1f} s")
        wait_for("the whole stack", lambda: works(SHARED))
    ns1.succeed("systemctl stop dns-shared-address")
    wait_for("withdrawn without the check", lambda: not announced(), 5)
    assert "dns_shared_address_announced 0" in ns1.succeed(f"cat {PROM}")
    ns1.succeed("systemctl start dns-shared-address")
    wait_for("the announcement", announced)
    assert "dns_shared_address_announced 1" in outside.succeed(f"curl -sf --interface 10.1.20.10 http://{NS1}:9100/metrics")
    cut_power(ns1)
    print(f"no power: gone after {wait_for('withdrawn', lambda: not announced(), 15):.1f} s")
    boot(ns1)
    wait_for("the announcement", announced, 120)
    wait_for("the whole stack", lambda: works(SHARED))

with subtest("reinstall: a node without any zone fetches them all"):
    ns1.succeed("systemctl stop bind && rm -rf /var/lib/named && systemd-tmpfiles --create && systemctl start bind")
    wait_for("ns1 has every zone", lambda: has_copies(ns1), 30)
    wait_for("the announcement", announced)

with subtest("empty-blocklist: a node that blocks nothing is not asked"):
    outside.succeed("cp /run/lists/filtered.txt /root/filtered.txt; echo '# nothing' >/run/lists/filtered.txt")
    ns1.succeed("systemctl stop blocky; rm -rf /var/lib/private/blocky/lists /var/lib/blocky/lists; systemctl start blocky")
    wait_for("withdrawn", lambda: not announced(), 30)
    # Blocky works, and lets the name through.
    wait_for("the name that is not blocked", lambda: ask("dns-check.doubleclick.net").data() == ["192.0.2.57"])
    time.sleep(10)
    assert not announced() and ask("www.public.example").data() == ["198.51.100.10"]
    assert metric(ns1, PROM, 'dns_shared_address_check{part="blocky"}') == 0
    assert metric(ns1, PROM, 'dns_shared_address_check{part="knot"}') == 1
    # The other node does not rely on it either.
    assert "does not block" in ns2.fail("/etc/reboot-check-dns-node")
    outside.succeed("cp /root/filtered.txt /run/lists/filtered.txt")
    ns1.succeed("systemctl restart blocky")
    wait_for("the announcement", announced, 90)
    wait_for("the other node sees it", lambda: ns2.execute("/etc/reboot-check-dns-node")[0] == 0)

with subtest("empty-cache: a node that starts without internet and with an empty cache announces"):
    ns1.succeed("systemctl stop knot-resolver; rm -rf /var/cache/knot-resolver/*")
    block(TUNNELS + FALLBACKS)
    # And what the journal had that Vector had not sent is sent after the boot.
    ns1.succeed("systemctl stop vector; systemd-run --wait --unit=before-boot echo last-words; journalctl --sync")
    cut_power(ns1)
    boot(ns1)
    wait_for("the announcement", announced, 120)
    block(TUNNELS + FALLBACKS, False)
    wait_for("the last words", lambda: [row for row in rows() if (row["app"], row["message"]) == ("before-boot", "last-words")])
    wait_for("the whole stack", lambda: works(SHARED))

with subtest("gateway-gone: without the router both nodes boot with the internal names"):
    # From now on a copy is good for three minutes.
    soa = gateway.succeed(f"dig @127.0.0.1 -p 5301 +short {INTERNAL} SOA").split()
    update(f"add {INTERNAL} 300 SOA {soa[0]} {soa[1]} {int(soa[2]) + 1} 1 1 180 60")
    wait_for("both have it", lambda: has_copies(ns1) and has_copies(ns2), 10)
    cut_power(gateway, ns1, ns2)
    boot(ns1, ns2)
    for at in (NS1, NS2, SHARED):
        wait_for(f"an internal name from {at}", lambda: ask(f"ns-03.{INTERNAL}", at=at).data() == ["10.1.20.36"], 120)

with subtest("expired: when the router stays away for too long the internal names go, and the node stays"):
    wait_for("the zone has expired", lambda: ask(f"ns-03.{INTERNAL}").status == "SERVFAIL", 360)
    time.sleep(15)
    assert announced()
    assert ask("www.public.example").data() == ["198.51.100.10"] and ask("app.greyrock.io").data() == ["10.1.25.42"]
    ns1.succeed("systemctl start dns-probes")
    assert metric(ns1, "/run/dns-probes/probes.prom", f'dns_zone_expiry_timestamp_seconds{{zone="{INTERNAL}"}}') <= int(ns1.succeed("date +%s"))
    boot(gateway)
    for at in (NS1, NS2):
        wait_for(f"an internal name from {at}", lambda: ask(f"ns-03.{INTERNAL}", at=at).data() == ["10.1.20.36"], 200)

with subtest("no-help: after a power cut everything here starts with nothing else running"):
    update(f"add kept.{INTERNAL} 300 A 192.0.2.10", f"add {INTERNAL} 300 SOA {soa[0]} {soa[1]} {int(soa[2]) + 100} 900 60 2419200 60")
    wait_for("both have it", lambda: has_copies(ns1) and has_copies(ns2), 10)
    cut_power(gateway, ns1, ns2)
    # No cluster, VPS or internet. The switch is still there.
    outside.succeed("systemctl stop bind lists victorialogs coredns knot-resolver")
    block(TUNNELS + FALLBACKS)
    boot(gateway, ns1, ns2)
    for at in (NS1, NS2, SHARED):
        wait_for(f"an internal name from {at}", lambda: ask(f"ns-03.{INTERNAL}", at=at).data() == ["10.1.20.36"], 120)
    # With what was written to it, and not a new zone.
    kept = f"dig @127.0.0.1 -p 5301 +time=1 +tries=1 +short kept.{INTERNAL}"
    wait_for("the router's BIND", lambda: gateway.execute(kept)[1].split() == ["192.0.2.10"])
    for node in (gateway, ns1, ns2):
        assert not node.succeed("systemctl --failed --no-legend --plain").strip()
