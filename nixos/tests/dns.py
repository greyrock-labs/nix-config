# The DNS nodes, from their first boot to a power cut (dns.nix).
import json
import re
import time

INTERNAL, CLUSTER = "internal.greyrock.io", "greyrock.io"
COPIED = (INTERNAL, "1.10.in-addr.arpa", "255.255.10.in-addr.arpa")
DNS3, DNS2, DHCP1 = "10.1.20.34", "10.1.20.25", "10.1.20.27"
# Who asks: a filtered client, a guest and a server.
FILTERED, GUEST, SERVER = "10.1.50.5", "192.168.23.5", "10.1.20.9"
# The answers of outside's two public resolvers for the same name.
BY_VPS, BY_FALLBACK = "198.51.100.2", "198.51.100.3"
TUNNELS, FALLBACKS = ("10.254.53.2", "10.254.53.6"), ("9.9.9.9", "1.1.1.1")
TRANSFER_KEYS = {
    "transfer-dns-02": "dHJhbnNmZXItZG5zLTAyLTAxMjM0NTY3ODlhYmNkZWY=",
    "transfer-dns-03": "dHJhbnNmZXItZG5zLTAzLTAxMjM0NTY3ODlhYmNkZWY=",
}
KEA_KEY = "a2VhLWRoY3AtMDEtMDEyMzQ1Njc4OWFiY2RlZmdoaWo="


def wait_for(what, check, timeout=60):
    """Returns the seconds it took."""
    start = time.monotonic()
    while not check():
        assert time.monotonic() - start < timeout, f"timed out after {timeout} s: {what}"
        time.sleep(0.3)
    seconds = time.monotonic() - start
    assert seconds <= timeout, f"only after {seconds:.1f} s, not {timeout}: {what}"
    return seconds


def write_key(node, name, secret):
    node.succeed(
        f"""echo 'key "{name}" {{ algorithm hmac-sha256; secret "{secret}"; }};' >/root/key"""
        f" && install -m 0440 -g named /root/key /var/lib/dns-keys/{name}.conf"
    )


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


def ask(name, kind="A", source=FILTERED, at=DNS3, options="", seconds=2):
    """One try, as long as a client waits."""
    machine = client if source in (FILTERED, GUEST) else outside
    start = time.monotonic()
    text = machine.execute(f"dig -b {source} @{at} +time={seconds} +tries=1 +noall +comments +answer {options} {name} {kind}")[1]
    return Answer(text, time.monotonic() - start)


def serial(machine, zone, at="127.0.0.1 -p 5301"):
    found = machine.execute(f"dig @{at} +time=1 +tries=1 +short {zone} SOA")[1].split()
    return int(found[2]) if len(found) == 7 else None


def has_copies(node):
    return all(serial(node, zone) is not None and serial(node, zone) == serial(dhcp1, zone) for zone in COPIED)


def has_cluster_zone(node):
    return serial(node, CLUSTER) is not None and serial(node, CLUSTER) == serial(outside, CLUSTER, "10.1.25.45")


def works(at=DNS3):
    """Every part of the node has come up."""
    return (
        ask(f"util-01.{INTERNAL}", at=at).data() == ["10.1.20.35"]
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


def update(machine, server, zone, line):
    machine.succeed(f"printf 'server {server}\\nzone {zone}\\nupdate {line}\\nsend\\n' | runuser -u named -- nsupdate -k /run/named/session.key")


def boot(*nodes):
    for node in nodes:
        node.start()
    for node in nodes:
        node.succeed("systemctl start network-online.target")


def cut_power(*nodes):
    for node in nodes:
        node.succeed("sync")
    for node in nodes:
        node.crash()


with subtest("first-boot-waits: BIND does not start without its keys, and starts by itself when they come"):
    boot(outside, client, dhcp1, dns2, dns3)
    outside.wait_for_unit("coredns")
    outside.succeed("systemctl stop bind")
    time.sleep(5)
    for node in (dhcp1, dns2, dns3):
        node.succeed("systemctl list-jobs | grep 'bind.service.*waiting'")
        node.fail("pgrep -x named")
    dhcp1.succeed("echo 'NETBOX_TOKEN=x\nWEBHOOK_SECRET=x' >/run/secrets/kea-sync-env")
    dhcp1.succeed(f"printf %s '{KEA_KEY}' >/var/lib/dns-keys/kea-ddns; chmod 0400 /var/lib/dns-keys/kea-ddns")
    write_key(dhcp1, "kea-dhcp-01", KEA_KEY)
    for node, host in ((dns2, "dns-02"), (dns3, "dns-03")):
        key = f"transfer-{host}"
        write_key(dhcp1, key, TRANSFER_KEYS[key])
        write_key(node, key, TRANSFER_KEYS[key])
        write_key(node, f"cluster-{host}", CLUSTER_KEYS[f"cluster-{host}"])
    for node in (dhcp1, dns2, dns3):
        node.wait_for_unit("bind")
    dhcp1.wait_until_succeeds("test -s /var/lib/dns-static/applied.json")
    for node in (dns2, dns3):
        wait_for(f"{node.name} has the internal zones", lambda: has_copies(node))

with subtest("no-split-zone: a node without greyrock.io does not begin to announce"):
    for unit in ("dnsdist", "blocky", "knot-resolver", "frr", "dns-shared-address"):
        dns3.wait_for_unit(unit)
    wait_for("dns3 answers internal names", lambda: ask(f"util-01.{INTERNAL}").data() == ["10.1.20.35"])
    outside.wait_until_succeeds("vtysh -c 'show bgp summary json' | grep -q '\"state\":\"Established\"'")
    wait_for("the other checks pass", lambda: dns3.execute(
        "test $(grep -cE 'check\\{part=\"(bind|blocky|knot)\"\\} 1' /run/dns-shared/dns.prom) = 3")[0] == 0)
    time.sleep(12)
    assert not announced()
    outside.succeed("systemctl start bind")
    # A secondary that has nothing tries again by itself; a notification comes at once.
    for node in (dns2, dns3):
        wait_for(f"{node.name} has greyrock.io", lambda: has_cluster_zone(node), 200)
    print(f"announced after {wait_for('the announcement', announced, 30):.1f} s")
    wait_for("the whole stack", works)
    wait_for("the whole stack of dns2", lambda: works(DNS2))
    assert works(SHARED)
    assert dns2.execute(f"ip addr | grep -F {SHARED}")[0] != 0

with subtest("transfer: a change is on both nodes at once, and only the right key may copy a zone"):
    update(dhcp1, "127.0.0.1 5301", INTERNAL, f"add probe.{INTERNAL} 60 A 192.0.2.9")
    update(outside, "10.1.25.45", CLUSTER, f"add probe.{CLUSTER} 60 A 192.0.2.10")
    for at in (DNS2, DNS3):
        wait_for(f"the change of dhcp1 is on {at}", lambda: ask(f"probe.{INTERNAL}", at=at).data() == ["192.0.2.9"], 5)
        wait_for(f"the change of the cluster is on {at}", lambda: ask(f"probe.{CLUSTER}", at=at).data() == ["192.0.2.10"], 5)

    def copy(machine, server, zone, key=None):
        option = f"-y hmac-sha256:{key}:{(TRANSFER_KEYS | CLUSTER_KEYS)[key]}" if key else ""
        return "XFR size" in machine.execute(f"dig @{server} -p 5301 +time=3 +tries=1 +onesoa {option} {zone} AXFR")[1]

    # From dhcp1, and back to it and to the cluster when they have lost a zone.
    assert copy(dns3, DHCP1, INTERNAL, "transfer-dns-03") and not copy(dns3, DHCP1, INTERNAL)
    assert copy(dhcp1, DNS3, INTERNAL, "transfer-dns-03")
    assert not copy(dhcp1, DNS3, INTERNAL) and not copy(dhcp1, DNS3, INTERNAL, "transfer-dns-02")
    assert copy(outside, DNS3, CLUSTER, "cluster-dns-03")
    assert not copy(outside, DNS3, CLUSTER) and not copy(outside, DNS3, CLUSTER, "cluster-dns-02")
    # Nobody else reaches BIND.
    outside.succeed(f"dig -b 10.1.20.10 +tries=1 +time=2 @{DNS3} -p 5301 {INTERNAL} SOA")
    outside.fail(f"dig -b {SERVER} +tries=1 +time=2 @{DNS3} -p 5301 {INTERNAL} SOA")

with subtest("split: greyrock.io from BIND, and from outside what BIND does not know"):
    for source in (FILTERED, SERVER):
        assert ask("app.greyrock.io", source=source).data() == ["10.1.25.42"]
        assert ask("public.greyrock.io", source=source).data() == ["198.51.100.15"]
        assert ask("greyrock.io", "MX", source=source).data("MX") == ["10 mail.public.example."]
    empty = ask("app.greyrock.io", "TXT")
    assert (empty.status, empty.records) == ("NOERROR", []), empty
    assert asked_vps("public.greyrock.io") and not asked_vps("app.greyrock.io")

with subtest("restart-in-time: a name BIND does not know takes the way over recursion within a client's two seconds"):
    for n in range(5):
        for options in ("", "+tcp"):
            answer = ask(f"n{n}{options[1:]}.fresh.greyrock.io", options=options)
            print(answer)
            assert answer.data() == ["198.51.100.16"], answer

with subtest("alias: from greyrock.io to an internal and to a public name, with the address"):
    for name, target, address in (
        ("to-internal", f"util-01.{INTERNAL}.", "10.1.20.35"),
        ("to-public", "www.public.example.", "198.51.100.10"),
    ):
        answer = ask(f"{name}.greyrock.io")
        assert answer.records == [("CNAME", target), ("A", address)], answer

with subtest("alias-without-target: NXDOMAIN with the alias in it, and not asked for outside"):
    answer = ask("missing-target.greyrock.io")
    assert (answer.status, answer.records) == ("NXDOMAIN", [("CNAME", f"nobody.{INTERNAL}.")]), answer
    assert not asked_vps("missing-target.greyrock.io") and not asked_vps(f"nobody.{INTERNAL}")

with subtest("reverse: every private name is answered here"):
    assert ask("35.20.1.10.in-addr.arpa", "PTR").data("PTR") == [f"util-01.{INTERNAL}."]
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
    def logged(name):
        lines = outside.execute("cat /var/log/insert.jsonl")[1].splitlines()
        return [row for row in map(json.loads, lines) if row.get("question_name") == name]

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
    assert (row["node"], row["app"], row["client_ip"]) == ("dns-03", "blocky", FILTERED), row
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
    assert not logged(f"blocky-check.{INTERNAL}")
    paths = outside.succeed("sort -u /var/log/insert.paths").split()
    assert paths == ["/insert/jsonline?_stream_fields=node,app&_msg_field=message&_time_field=timestamp"], paths

with subtest("metrics: all four parts on one port, gone when the part stops, and nothing but metrics"):
    def metrics():
        return outside.succeed(f"curl -sf --interface 10.1.20.10 http://{DNS3}:9153/metrics")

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
    direct = dns3.succeed("curl -sf http://127.0.0.1:4000/metrics")
    assert kind in direct and kind in metrics()
    assert {float(b) for b in re.findall(buckets, direct, re.M)} == {float(b) for b in re.findall(buckets, metrics(), re.M)}
    for path in ("", "config", "api/blocking/disable", "metrics/../api"):
        outside.fail(f"curl -sf --path-as-is --interface 10.1.20.10 http://{DNS3}:9153/{path}")
    outside.fail(f"curl -sf -X POST --interface 10.1.20.10 http://{DNS3}:9153/metrics")
    outside.fail(f"curl -sf -m 3 --interface {SERVER} http://{DNS3}:9153/metrics")
    for port in (4000, 8053, 8083, 8453, 9119):
        outside.fail(f"curl -s -m 3 --interface 10.1.20.10 http://{DNS3}:{port}/")
    dns3.succeed("systemctl stop blocky")
    gone = wait_for("Blocky's metrics are gone", lambda: 'part="blocky"' not in metrics(), 120)
    print(f"gone after {gone:.0f} s")
    assert 'part="knot"' in metrics()
    dns3.succeed("systemctl start blocky")
    wait_for("Blocky's metrics are back", lambda: 'part="blocky"' in metrics())
    wait_for("the announcement", announced)

with subtest("reboot-check: only while the other node answers"):
    dns3.succeed("/etc/reboot-check-dns-node")
    # Public names still resolve there, but the node is not fit to have the shared address.
    for unit in ("bind", "blocky", "knot-resolver"):
        dns2.succeed(f"systemctl stop {unit}")
        wait_for("dns2 still has public names", lambda: ask(f"{unit}{time.monotonic_ns()}.which.public.example", at=DNS2, source=SERVER).records, 30)
        dns3.fail("/etc/reboot-check-dns-node")
        dns2.succeed(f"systemctl start {unit}")
        wait_for(f"dns2 answers with {unit}", lambda: dns3.execute("/etc/reboot-check-dns-node")[0] == 0)
    dns2.succeed("systemctl stop knot-resolver")
    block(FALLBACKS)
    wait_for("dns2 has no public names", lambda: dns3.execute("/etc/reboot-check-dns-node")[0] != 0, 30)
    block(FALLBACKS, False)
    dns2.succeed("systemctl start knot-resolver")
    dns2.succeed("systemctl stop dnsdist")
    dns3.fail("/etc/reboot-check-dns-node")
    dns2.succeed("systemctl start dnsdist")
    wait_for("dns2 answers", lambda: dns3.execute("/etc/reboot-check-dns-node")[0] == 0)

with subtest("one-tunnel-down: a VPS that is away costs a question some seconds at most"):
    for away in TUNNELS:
        block([away])
        answers = [ask(f"one{n}{'s' if source == SERVER else 'f'}{away[-1]}.which.public.example", source=source, seconds=5) for n in range(8) for source in (SERVER, FILTERED)]
        alias = ask(f"to-one{away[-1]}.greyrock.io", seconds=5)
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
    # An alias that BIND holds, to a public name, goes the same way.
    answer = ask("to-fallback.greyrock.io")
    assert answer.data() == [BY_FALLBACK], answer
    assert announced()
    block(TUNNELS, False)
    wait_for("the VPSs answer again", lambda: ask(f"t{time.monotonic_ns()}.which.public.example").data() == [BY_VPS])

with subtest("internet-down: a name asked before still has an answer, and the house's own names are not touched"):
    for name in ("short", "short2"):
        assert ask(f"{name}.public.example", source=SERVER).data() == ["198.51.100.11"]
    assert ask("to-short.greyrock.io").data() == ["198.51.100.11"]
    block(TUNNELS + FALLBACKS)
    time.sleep(15)
    for name, source in (("short", SERVER), ("short2", FILTERED), ("short", SERVER), ("short2", FILTERED)):
        answer = ask(f"{name}.public.example", source=source)
        print(f"stale, asked from {source}: {answer}")
        assert answer.data() == ["198.51.100.11"], answer
        time.sleep(2)
    answer = ask("to-short.greyrock.io")
    print(f"stale, through an alias: {answer}")
    assert answer.data() == ["198.51.100.11"], answer
    for name, address in ((f"util-01.{INTERNAL}", "10.1.20.35"), ("app.greyrock.io", "10.1.25.42")):
        answer = ask(name, seconds=1)
        assert answer.data() == [address], answer
    time.sleep(15)
    assert announced()
    block(TUNNELS + FALLBACKS, False)
    wait_for("the VPSs answer again", lambda: ask(f"t{time.monotonic_ns()}.which.public.example").data() == [BY_VPS])

with subtest("lists-on-disk: Blocky starts with the lists it had when their source is gone"):
    outside.succeed("systemctl stop lists")
    dns3.succeed("systemctl restart blocky")
    wait_for("Blocky blocks", lambda: ask("ads.public.example").status == "NXDOMAIN", 20)
    assert ask("www.public.example").data() == ["198.51.100.10"]
    outside.succeed("systemctl start lists")
    wait_for("the announcement", announced)

with subtest("withdraw: a node that misses a part, or its power, is not asked any more"):
    for unit in ("dnsdist", "bind", "blocky", "knot-resolver"):
        dns3.succeed(f"systemctl stop {unit}")
        away = wait_for(f"withdrawn without {unit}", lambda: not announced(), 15)
        wait_for("the metric says so", lambda: "dns_shared_address_announced 0" in dns3.succeed("cat /run/dns-shared/dns.prom"), 5)
        dns3.succeed(f"systemctl start {unit}")
        back = wait_for(f"announced with {unit}", announced, 45)
        print(f"{unit}: withdrawn after {away:.1f} s, back after {back:.1f} s")
        wait_for("the whole stack", lambda: works(SHARED))
    dns3.succeed("systemctl stop dns-shared-address")
    wait_for("withdrawn without the check", lambda: not announced(), 5)
    assert "dns_shared_address_announced 0" in dns3.succeed("cat /run/dns-shared/dns.prom")
    dns3.succeed("systemctl start dns-shared-address")
    wait_for("the announcement", announced)
    assert "dns_shared_address_announced 1" in outside.succeed(f"curl -sf --interface 10.1.20.10 http://{DNS3}:9100/metrics")
    cut_power(dns3)
    print(f"no power: gone after {wait_for('withdrawn', lambda: not announced(), 15):.1f} s")
    boot(dns3)
    wait_for("the announcement", announced, 120)
    wait_for("the whole stack", lambda: works(SHARED))

with subtest("reinstall: a node without any zone fetches them all"):
    dns3.succeed("systemctl stop bind && rm -rf /var/lib/named && systemd-tmpfiles --create && systemctl start bind")
    wait_for("dns3 has every zone", lambda: has_copies(dns3) and has_cluster_zone(dns3), 30)
    wait_for("the announcement", announced)

with subtest("losing greyrock.io later does not withdraw the address"):
    outside.succeed("systemctl stop bind")
    # The check pauses meanwhile: it must not see BIND stopped, which does withdraw the address.
    dns3.succeed("systemctl freeze dns-shared-address")
    dns3.succeed("systemctl stop bind; rm /var/lib/named/greyrock.io.zone*; systemctl start bind")
    wait_for("BIND answers", lambda: has_copies(dns3))
    dns3.succeed("systemctl thaw dns-shared-address")
    assert serial(dns3, CLUSTER) is None
    time.sleep(15)
    assert announced()
    outside.succeed("systemctl start bind")
    wait_for("dns3 has greyrock.io", lambda: has_cluster_zone(dns3), 200)

with subtest("cluster-gone: without the cluster a node boots with greyrock.io"):
    outside.succeed("systemctl stop bind")
    cut_power(dns3)
    boot(dns3)
    wait_for("app.greyrock.io", lambda: ask("app.greyrock.io", at=SHARED).data() == ["10.1.25.42"], 120)

with subtest("dhcp1-gone: without the DHCP nodes both nodes boot with the internal names"):
    cut_power(dhcp1, dns2, dns3)
    boot(dns2, dns3)
    for at in (DNS2, DNS3, SHARED):
        wait_for(f"an internal name from {at}", lambda: ask(f"util-01.{INTERNAL}", at=at).data() == ["10.1.20.35"], 120)

with subtest("no-openbao: after a power cut everything here starts with nothing else running"):
    cut_power(dns2, dns3)
    # No cluster, NetBox, VPS or internet. The router and the DHCP relay are still there.
    outside.succeed("systemctl stop netbox lists victorialogs coredns knot-resolver")
    block(TUNNELS + FALLBACKS)
    boot(dhcp1, dns2, dns3)
    for node in (dhcp1, dns2, dns3):
        node.succeed("test -z \"$(ls /run/secrets)\"")
    for at in (DNS2, DNS3, SHARED):
        wait_for(f"an internal name from {at}", lambda: ask(f"util-01.{INTERNAL}", at=at).data() == ["10.1.20.35"], 120)
    assert dns3.succeed("getent hosts bao.greyrock.io").split()[0] == "10.1.25.21"
    client.wait_until_succeeds("busybox udhcpc -i eth1 -n -q -t 3 -T 2 -s /etc/udhcpc.sh >&2 && grep ^10.1.50. /run/lease", 180)
