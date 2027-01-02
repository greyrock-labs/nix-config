# ruff: noqa: F821
import json

INTERNET = "203.0.113.10"
INTERNET6 = "2001:db8:ffff::10"
TCP = [22, 53, 80, 443, 853, 1234, 8080, 8443]
UDP = [53, 123, 853, 1234]

# The house's devices: name -> (network, addresses, router). VLANs 10 and 20 are behind the switch.
DEVICES = {
    "desktop": ("vlan10", ["10.1.10.50/24"], "10.1.10.1"),
    "assistant": ("vlan10", ["10.1.10.3/24"], "10.1.10.1"),
    "server": ("vlan20", ["10.1.20.50/24", "10.1.25.99/32"], "10.1.20.1"),
    "dns-01": ("vlan20", ["10.1.20.23/24"], "10.1.20.1"),
    "dns-02": ("vlan20", ["10.1.20.25/24"], "10.1.20.1"),
    "kea": ("vlan20", ["10.1.20.29/24"], "10.1.20.1"),
    "ns-01": ("vlan20", ["10.1.20.34/24"], "10.1.20.1"),
    "time": ("vlan20", ["10.1.20.16/24"], "10.1.20.1"),
    "k8s-01": ("vlan20", ["10.1.20.10/24", "10.1.25.41/32", "10.1.25.42/32"], "10.1.20.1"),
    "nas": ("vlan20", ["10.1.20.12/24", "10.1.25.21/32"], "10.1.20.1"),
    "container": (30, ["10.1.30.50/24"], "10.1.30.1"),
    "inverter": (50, ["10.1.50.50/24"], "10.1.50.1"),
    "camera": (60, ["10.1.60.50/24"], "10.1.60.1"),
    "manager": (99, ["10.1.99.50/24", "10.1.99.15/24"], "10.1.99.1"),
    "guest": (4000, ["192.168.23.50/24"], "192.168.23.1"),
    "worker": (4001, ["192.168.24.50/24"], "192.168.24.1"),
    "factory-new": (1, ["10.1.1.50/24"], "10.1.1.1"),
}
VPS = {
    "public-edge": ("104.168.59.58", 51822, "10.254.45.2", "10.254.45.1"),
    "resolver-02": ("64.188.8.13", 51832, "10.254.53.6", "10.254.53.5"),
}
# What is asked: name of who answers -> address.
TARGETS = {
    "internet": INTERNET,
    "desktop": "10.1.10.50",
    "server": "10.1.20.50",
    "dns-01": "10.1.20.23",
    "dns-02": "10.1.20.25",
    "time": "10.1.20.16",
    "public-names": "10.1.25.41",
    "internal-names": "10.1.25.42",
    "nas": "10.1.25.21",
    "nas-itself": "10.1.20.12",
    "container": "10.1.30.50",
    "inverter": "10.1.50.50",
    "camera": "10.1.60.50",
    "manager": "10.1.99.50",
    "unleashed": "10.1.99.15",
    "guest": "192.168.23.50",
    "worker": "192.168.24.50",
    "factory-new": "10.1.1.50",
    "public-edge": "10.254.45.2",
    "resolver-02": "10.254.53.6",
    "router": "10.255.0.1",
}
ANSWERS = {
    "public-names": "k8s-01",
    "internal-names": "k8s-01",
    "nas-itself": "nas",
    "unleashed": "manager",
}
BEHIND_SWITCH = {"desktop", "assistant", "server", "dns-01", "dns-02", "time", "public-names", "internal-names"} | {
    "nas",
    "nas-itself",
}
TRUSTED = BEHIND_SWITCH | {"container", "inverter", "manager", "unleashed"}
TUNNELS = {"public-edge", "resolver-02"}
REDIRECTED = {"desktop", "inverter", "camera", "manager", "guest"}


def expected(source, target, protocol, port):
    """docs/servers/gateway-rules.md, "Who may reach what", said a second time and not read from the router's rules."""
    answer = ANSWERS.get(target, target)
    if port == 53 and source in REDIRECTED and target not in ("dns-01", "dns-02"):
        return "dns-01"
    if port == 53 and target in ("dns-01", "dns-02"):
        return answer
    if (protocol, port) == ("udp", 123) and target == "time":
        return answer
    if target == "router":
        ssh = source in {"desktop", "assistant", "server", "manager"}
        return "SSH" if ssh and (protocol, port) == ("tcp", 22) else "silent"
    if source in TRUSTED:
        if target == "internet":
            return "refused" if port == 853 and source not in ("server", "container") else answer
        return "silent" if target in ("guest", "worker") else answer
    if source == "guest":
        if target == "internet":
            return "refused" if port == 853 else answer
        if protocol == "tcp" and (target, port) in {
            ("internal-names", 443),
            ("public-names", 443),
            ("public-names", 80),
        }:
            return answer
    if source == "worker" and target == "internet":
        return answer
    if source == "factory-new" and target == "unleashed":
        return answer
    if source in TUNNELS and protocol == "tcp":
        if port == 443 and target == "internal-names":
            return answer
        if source == "public-edge" and target == "public-names" and port in (8080, 8443):
            return answer
    return "silent"


def on(source):
    return provider if source in VPS or source == "internet" else house


def probe(source, questions):
    data = json.dumps(questions)
    return json.loads(on(source).succeed(f"echo '{data}' | ip netns exec {source} python3 /etc/net.py probe"))


def ask(source, target, protocol="tcp", port=1234):
    return probe(source, [[TARGETS.get(target, target), protocol, port]])[0]


def check_everything(sources):
    wrong = []
    asked = 0
    for source in sources:
        targets = [
            t
            for t in TARGETS
            if t != source
            and ANSWERS.get(t) != source
            and not (source in BEHIND_SWITCH and t in BEHIND_SWITCH)
            # A tunnel's other end is not behind the router for its own side.
            and not (source == "internet")
        ]
        questions = [(t, "tcp", p) for t in targets for p in TCP] + [(t, "udp", p) for t in targets for p in UDP]
        answers = probe(source, [[TARGETS[t], proto, port] for t, proto, port in questions])
        asked += len(questions)
        for (target, protocol, port), answer in zip(questions, answers):
            want = expected(source, target, protocol, port)
            got = "SSH" if answer.startswith("SSH-") else answer.split(" ")[0]
            if got != want:
                wrong.append(f"{source} -> {target} {protocol} {port}: {answer}, should be {want}")
    print(f"{asked} questions, {len(wrong)} wrong answers")
    assert not wrong, "\n" + "\n".join(wrong)


def namespace(machine, name, link, addresses, router):
    machine.succeed(f"ip netns add {name}", f"ip netns exec {name} ip link set lo up")
    if isinstance(link, int):
        if link == 1:
            # Untagged on the trunk.
            machine.succeed("ip link add untagged link eth1 type macvlan mode bridge")
        else:
            machine.succeed(f"ip link add link eth1 name untagged type vlan id {link}")
        machine.succeed(f"ip link set untagged netns {name} name eth0")
    else:
        machine.succeed(f"ip link add eth0 netns {name} type veth peer name v-{name}")
        machine.succeed(f"ip link set v-{name} master {link} up")
    machine.succeed(f"ip netns exec {name} ip link set eth0 up")
    for address in addresses:
        device = "lo" if address.endswith("/32") else "eth0"
        machine.succeed(f"ip netns exec {name} ip address add {address} dev {device}")
    machine.succeed(f"ip netns exec {name} ip route add default via {router}")
    machine.succeed(f"systemd-run --setenv=PATH=/run/current-system/sw/bin --unit=serve-{name} ip netns exec {name} python3 /etc/net.py serve {name}")


def bird(name, asn, routes, strays):
    """A BGP speaker. The router alone is offered `strays` too, which it must not take."""
    lines = [f"router id {DEVICES[name][1][0].split('/')[0]};", "protocol device {}"]
    lines += ["protocol static { ipv4; " + " ".join(f"route {r}/32 blackhole;" for r in routes + strays) + " }"]
    for peer, peer_as in (("10.1.20.1", 64516), ("10.255.0.1", 64513)):
        refused = " ".join(f"if net = {r}/32 then reject;" for r in strays) if peer == "10.1.20.1" else ""
        lines.append(
            f"protocol bgp {{ local as {asn}; neighbor {peer} as {peer_as}; multihop 2; "
            f"ipv4 {{ import all; export filter {{ {refused} accept; }}; }}; }}"
        )
    text = "\n".join(lines)
    house.succeed(f"cat >/run/{name}.conf <<'END'\n{text}\nEND")
    house.succeed(f"systemd-run --setenv=PATH=/run/current-system/sw/bin --unit=bird-{name} ip netns exec {name} bird -f -c /run/{name}.conf -s /run/{name}.ctl")


def route(prefix):
    return gateway.succeed(f"ip route show {prefix}").strip()


start_all()
provider.wait_for_unit("multi-user.target")
house.wait_for_unit("multi-user.target")

with subtest("provider, VPSs and house are set up"):
    provider.succeed(
        "ip netns add internet; ip link add eth0 netns internet type veth peer name v-internet",
        "ip address add 203.0.113.1/24 dev v-internet; ip -6 address add 2001:db8:ffff::1/64 dev v-internet nodad",
        "ip link set v-internet up; ip netns exec internet ip link set lo up; ip netns exec internet ip link set eth0 up",
        f"ip netns exec internet ip address add {INTERNET}/24 dev eth0",
        "ip netns exec internet ip address add 1.1.1.1/32 dev lo; ip route add 1.1.1.1 via 203.0.113.10",
        f"ip netns exec internet ip -6 address add {INTERNET6}/64 dev eth0 nodad",
        "ip netns exec internet ip route add default via 203.0.113.1",
        "ip netns exec internet ip -6 route add default via 2001:db8:ffff::1",
        "systemd-run --setenv=PATH=/run/current-system/sw/bin --unit=serve-internet ip netns exec internet python3 /etc/net.py serve internet",
    )
    for name, (public, port, inside, router) in VPS.items():
        provider.succeed(
            f"ip netns add {name}; ip link add eth0 netns {name} type veth peer name v-{name}",
            f"ip link set v-{name} up; ip address add 192.0.2.254/32 dev v-{name}; ip route add {public}/32 dev v-{name}",
            f"ip netns exec {name} ip link set lo up; ip netns exec {name} ip link set eth0 up",
            f"ip netns exec {name} ip address add {public}/32 dev eth0",
            f"ip netns exec {name} ip route add 192.0.2.254 dev eth0; ip netns exec {name} ip route add 198.18.0.0/24 via 192.0.2.254",
            f"systemd-run --setenv=PATH=/run/current-system/sw/bin --unit=serve-{name} ip netns exec {name} python3 /etc/net.py serve {name}",
        )
    for name, (link, addresses, router) in DEVICES.items():
        namespace(house, name, link, addresses, router)
    bird("k8s-01", 64514, ["10.1.25.41", "10.1.25.42"], ["10.1.25.21", "10.1.25.22"])
    bird("nas", 64515, ["10.1.25.21"], ["10.1.25.42", "198.51.100.1"])

with subtest("the router starts, and the provider's port goes up behind the firewall"):
    gateway.wait_for_unit("multi-user.target")
    gateway.wait_until_succeeds("ip -4 address show dev wan0 | grep 198.18.0.", timeout=60)
    gateway.succeed("nft list counter inet gateway policy_loaded")
    gateway.succeed("systemctl is-active gateway-guard gateway-wan nftables")
    gateway.succeed("grep -i 02:00:00:00:53:01 /sys/class/net/wan0/address")
    gateway.fail("journalctl -b -u systemd-networkd | grep -E 'Unknown (key|section)|Failed to parse|Invalid'")
    wan_address = gateway.succeed("ip -j -4 address show dev wan0 | jq -r '[.[].addr_info[]?.local | select(.)][0]'").strip()

with subtest("the tunnels stand"):
    for name, (public, port, inside, router) in VPS.items():
        public_key = provider.succeed(f"cat /etc/keys/router-{name}.pub").strip()
        provider.succeed(
            f"ip netns exec {name} ip link add wg-home type wireguard",
            f"ip netns exec {name} wg set wg-home private-key /etc/keys/vps-{name}.key peer {public_key} "
            f"endpoint {wan_address}:{port} persistent-keepalive 5 allowed-ips 10.0.0.0/8,192.168.0.0/16,{INTERNET}/32",
            f"ip netns exec {name} ip address add {inside}/32 dev wg-home",
            f"ip netns exec {name} ip link set wg-home mtu 1420 up",
            f"ip netns exec {name} ip route add 10.0.0.0/8 dev wg-home",
            f"ip netns exec {name} ip route add 192.168.0.0/16 dev wg-home",
            f"ip netns exec {name} ip route add {INTERNET}/32 dev wg-home",
        )
        gateway.wait_until_succeeds(f"ping -c1 -W1 {inside}", timeout=30)

with subtest("BGP: each peer's routes are filtered both ways"):
    for peer in ("10.255.0.2", "10.1.20.10", "10.1.20.12"):
        gateway.wait_until_succeeds(f"vtysh -c 'show bgp neighbors {peer}' | grep -q 'BGP state = Established'", timeout=90)
    gateway.wait_until_succeeds("ip route show proto bgp | grep -q 10.1.25.42", timeout=30)
    gateway.wait_until_succeeds("ip route show proto bgp | grep -q 10.1.25.21", timeout=30)
    nas_route = gateway.succeed("vtysh -c 'show ip route 10.1.25.21/32'")
    assert "10.1.20.12" in nas_route, nas_route
    learned = gateway.succeed("ip route show proto bgp")
    print(learned)
    for refused in ("172.31.0.0", "198.51.100.1", "10.1.25.22"):
        assert refused not in learned, refused
    # What was taken from each peer, and not only which route won.
    for peer, own, other in (("10.1.20.10", "10.1.25.42", "10.1.25.21"), ("10.1.20.12", "10.1.25.21", "10.1.25.42")):
        taken = gateway.succeed(f"vtysh -c 'show bgp ipv4 unicast neighbors {peer} routes'")
        assert own in taken and other not in taken, taken
    house.wait_until_succeeds("vtysh -c 'show bgp ipv4 unicast neighbors 10.255.0.1 routes' | grep -q '0.0.0.0/0'", timeout=60)
    sent = house.succeed("vtysh -c 'show bgp ipv4 unicast neighbors 10.255.0.1 routes'")
    print(sent)
    for own in ("10.1.30.0/24", "10.1.99.0/24", "192.168.23.0/24", "10.254.45.0/24", "10.1.1.0/24"):
        assert own in sent, own
    for other in ("192.0.2.1", "10.1.25.21", "10.1.25.41"):
        assert other not in sent, other
    for name in ("k8s-01", "nas"):
        assert "0 imported" in house.succeed(f"birdc -s /run/{name}.ctl show protocols all | grep -A99 '10.255.0.1' | grep Routes")

with subtest("who may reach what"):
    sources = [n for n in DEVICES if n not in ("dns-01", "dns-02", "ns-01", "kea", "time", "k8s-01", "nas")] + list(VPS)
    check_everything(sources)
    # A question that is redirected: VLAN 10 is seen with the router's address, a guest with its own.
    assert probe("desktop", [[INTERNET, "udp", 53]])[0] == "dns-01 10.255.0.1"
    assert probe("guest", [[INTERNET, "udp", 53]])[0] == "dns-01 192.168.23.50"
    assert probe("assistant", [[INTERNET, "udp", 53]])[0].startswith("internet")
    assert probe("worker", [[INTERNET, "udp", 53]])[0].startswith("internet")
    assert probe("desktop", [[INTERNET, "tcp", 443]])[0] == f"internet {wan_address}"

with subtest("the internet reaches nothing, and no source address that does not belong"):
    answers = probe("internet", [[wan_address, p, n] for p, ports in (("tcp", TCP), ("udp", UDP)) for n in ports])
    assert set(answers) == {"silent"}, answers
    provider.succeed(f"ip route add 10.1.0.0/16 via {wan_address}; ip route add 192.168.0.0/16 via {wan_address}")
    assert ask("internet", "inverter") == "silent"
    house.succeed("ip netns exec inverter ip address add 10.1.99.77/32 dev lo")
    # The answer would go to VLAN 99 anyway, so the router's counter has to say that the question was dropped.
    dropped = "nft list chain inet gateway sources | grep 'iifname \"vlan50\"' | sed 's/.*packets \\([0-9]*\\).*/\\1/'"
    before = int(gateway.succeed(dropped))
    house.fail("ip netns exec inverter ping -c2 -W1 -I 10.1.99.77 10.1.30.50")
    assert int(gateway.succeed(dropped)) >= before + 2
    house.succeed("ip netns exec inverter ping -c2 -W1 10.1.30.50")

with subtest("a network without rules reaches nothing"):
    gateway.succeed(
        "ip link add link trunk0 name vlan77 type vlan id 77; ip address add 10.1.77.1/24 dev vlan77; ip link set vlan77 up"
    )
    namespace(house, "stranger", 77, ["10.1.77.50/24"], "10.1.77.1")
    targets = [[TARGETS[t], p, n] for t in TARGETS for p, n in (("tcp", 443), ("udp", 53), ("tcp", 22))]
    assert set(probe("stranger", targets)) == {"silent"}
    gateway.succeed("ip link del vlan77")

with subtest("the router's own services"):
    for machine, name, opened in ((house, "k8s-01", True), (house, "server", False)):
        command = f"ip netns exec {name} busybox wget -q -T 3 -O /dev/null http://10.255.0.1:9100/metrics"
        house.succeed(command) if opened else house.fail(command)
    for command, works in (
        ("busybox nc -w 2 203.0.113.10 443 </dev/null", True),
        ("busybox nc -w 2 203.0.113.10 80 </dev/null", False),
        ("busybox nc -w 2 10.1.25.42 443 </dev/null", True),
        ("busybox nc -w 2 10.1.25.42 80 </dev/null", False),
        ("busybox nc -w 2 10.1.50.50 443 </dev/null", False),
    ):
        answer = gateway.execute(command)[1]
        assert bool(answer) == works, (command, answer)

with subtest("installed again: BIND takes its zones back from a DNS node, and hands on what changes"):
    zone = "internal.greyrock.io"

    def asked(source, server, question):
        where = f"ip netns exec {source} " if source else ""
        return (house if source else gateway).execute(f"{where}dig @{server} -p 5301 +time=2 +tries=1 +short {question}")[1].strip()

    # It has started without one, and waits.
    gateway.fail("pgrep -x named")
    gateway.fail("ls /var/lib/named/*.zone")
    house.succeed(
        "mkdir /run/dns-node; cp -L /etc/dns-node/zones/* /run/dns-node/; chmod 644 /run/dns-node/*",
        "systemd-run --setenv=PATH=/run/current-system/sw/bin --unit=dns-node ip netns exec ns-01 named -f -c /etc/dns-node/named.conf",
    )
    gateway.wait_until_succeeds("pgrep -x named", timeout=90)
    gateway.wait_for_unit("bind")
    assert asked(None, "127.0.0.1", f"old-device.{zone} A") == "10.1.10.77"
    gateway.succeed(
        f"printf 'server 127.0.0.1 5301\\nzone {zone}\\nupdate add new-device.{zone} 300 A 10.1.10.78\\nsend\\n' | runuser -u named -- nsupdate -k /run/named/session.key"
    )
    # Long before it would ask by itself.
    house.wait_until_succeeds(f"ip netns exec ns-01 dig @10.1.20.34 -p 5301 +short new-device.{zone} A | grep -Fx 10.1.10.78", timeout=30)
    # Nobody else gets to it, not even to be refused.
    for source in ("server", "desktop", "dns-01", "guest"):
        for protocol in ("+notcp", "+tcp"):
            assert "timed out" in asked(source, "10.255.0.1", f"{protocol} {zone} SOA"), (source, protocol)

with subtest("DHCP is relayed"):
    house.succeed(
        "systemd-run --setenv=PATH=/run/current-system/sw/bin --unit=kea-01 ip netns exec kea dnsmasq --keep-in-foreground --conf-file=/dev/null --port=0 --dhcp-leasefile=/run/kea-01.leases "
        "--user=root --dhcp-range=10.1.50.100,10.1.50.110,255.255.255.0,1h --dhcp-range=192.168.23.100,192.168.23.110,255.255.255.0,1h"
    )
    for network, prefix in (("inverter", "10.1.50.1"), ("guest", "192.168.23.1")):
        house.wait_until_succeeds(
            f"{{ ip netns exec {network} busybox udhcpc -i eth0 -n -q -t 5 -s /bin/sh 2>&1 || true; }} | grep -F 'lease of {prefix}'",
            timeout=60,
        )

with subtest("blocked addresses, and a broken list that changes nothing"):
    feed = '{"cidr":"198.51.100.0/24"}\n{"type":"metadata","records":1}\n'
    lists = {
        "drop_v4.json": feed,
        "drop_v6.json": feed.replace("198.51.100.0/24", "2001:db8:dead::/48"),
        "cn.zone": "203.0.113.11/32\n",
        "ru.zone": "198.51.101.0/24\n",
    }
    write_lists = [f"cat >/run/lists/{name} <<'END'\n{text}END" for name, text in lists.items()]
    provider.succeed("mkdir /run/lists", *write_lists)
    provider.succeed(
        "ip netns exec internet ip address add 198.51.100.7/32 dev lo; ip route add 198.51.100.7 via 203.0.113.10",
        "ip netns exec internet ip address add 203.0.113.11/24 dev eth0",
        "systemd-run --setenv=PATH=/run/current-system/sw/bin --unit=lists ip netns exec internet python3 -m http.server -d /run/lists",
    )
    blocked = [["198.51.100.7", "tcp", 443], ["203.0.113.11", "tcp", 443]]
    assert all(a.startswith("internet") for a in probe("inverter", blocked) + probe("k8s-01", blocked))
    gateway.wait_until_succeeds("systemctl start gateway-blocked-update", timeout=30)
    answers = probe("inverter", blocked)
    assert answers[0] == "silent" and answers[1].startswith("internet"), answers
    assert probe("k8s-01", blocked) == ["silent", "silent"]
    provider.succeed("echo '{\"cidr\":\"10.0.0.0/8\"}' >/run/lists/drop_v4.json; echo 0.0.0.0/0 >/run/lists/cn.zone")
    gateway.fail("systemctl start gateway-blocked-update")
    gateway.succeed("systemctl restart gateway-blocked")
    assert probe("k8s-01", blocked) == ["silent", "silent"]
    # The timer fetches them again 5 to 15 minutes after the start. If that fails during a switch below, the switch fails too.
    provider.succeed(*write_lists)
    gateway.succeed("systemctl start gateway-blocked-update")
    assert ask("desktop", "internet").startswith("internet")

with subtest("the line's speed is limited both ways"):
    gateway.succeed("tc qdisc show dev wan0 | grep 'cake.*bandwidth 900Mbit'")
    gateway.succeed("tc -s qdisc show dev ifb0 | grep -A1 'cake.*bandwidth 900Mbit' | grep -E 'Sent [1-9]'")

with subtest("IPv6: guests, and the switch's part of the provider's prefix"):
    print(gateway.succeed("ip -6 address show dev wan0; ip -6 route"))
    link_local = gateway.succeed("ip -j -6 address show dev wan0 scope link | jq -r '[.[].addr_info[]?.local | select(.)][0]'").strip()
    provider.succeed(f"ip -6 route add 2001:db8:a000::/48 via {link_local} dev eth1")
    print(gateway.succeed("networkctl --json=short status wan0 | jq -c .DHCPv6Client; cat /proc/uptime"))
    gateway.wait_until_succeeds("ip -6 route show proto 251 | grep -q '/59 via fdc0:ffee:215:fe::2'", timeout=90)
    house.wait_until_succeeds("ip -6 address show dev vlan10 | grep -q 2001:db8:a000:", timeout=90)
    old = house.succeed("ip -j -6 address show dev vlan10 scope global | jq -r '[.[].addr_info[]?.local | select(.)][0]'").strip()
    assert old.endswith(":a::1"), old
    desktop = old[: -len("::1")] + "::50"
    house.succeed(
        f"ip netns exec desktop ip -6 address add {desktop}/64 dev eth0 nodad; ip netns exec desktop ip -6 route add default via {old}"
    )
    house.wait_until_succeeds("ip netns exec guest ip -6 address show dev eth0 | grep -q 'inet6 2001:db8:a000:.*ff:'", timeout=60)
    guest = house.succeed(
        "ip netns exec guest ip -j -6 address show dev eth0 scope global | jq -r '.[].addr_info[]?.local' | grep ^2001"
    ).strip()
    assert probe("desktop", [[INTERNET6, "tcp", 443]])[0] == f"internet {desktop}"
    assert probe("guest", [[INTERNET6, "tcp", 443]])[0].startswith("internet 2001:db8:a000:")
    assert probe("guest", [[desktop, "tcp", 443], ["fdc0:ffee:215:fe::2", "tcp", 443]]) == ["silent", "silent"]
    assert probe("desktop", [[guest, "tcp", 443]]) == ["silent"]
    assert probe("internet", [[desktop, "tcp", 443], [guest, "tcp", 443]]) == ["silent", "silent"]
    provider.succeed(f"ip netns exec internet ping -6 -c2 -W2 {desktop}")
    house.fail(f"ip netns exec guest ping -6 -c2 -W1 {desktop}")
    advert = house.succeed("ip netns exec guest rdisc6 -1 eth0")
    print(advert)
    assert "DNS server" not in advert and "fdc0:ffee:215:ff::" in advert

with subtest("IPv6: the provider's prefix changes"):
    provider.succeed(
        "sed 's/2001:db8:a000::/2001:db8:b000::/' /etc/kea/dhcp6-server.conf >/run/changed.conf",
        "mount --bind /run/changed.conf /etc/kea/dhcp6-server.conf && systemctl restart kea-dhcp6-server",
        f"ip -6 route add 2001:db8:b000::/48 via {link_local} dev eth1",
    )
    house.wait_until_succeeds("ip -6 address show dev vlan10 | grep -q 2001:db8:b000:", timeout=300)
    print(house.succeed("ip -6 address show dev vlan10"))
    gateway.succeed("test $(ip -6 route show proto 251 | wc -l) = 1; ip -6 route show proto 251 | grep 2001:db8:b000:")

with subtest("rescue0: SSH and nothing else"):
    house.succeed(
        "ip netns add laptop; ip link set eth2 netns laptop; ip netns exec laptop ip link set eth2 up",
        "ip netns exec laptop ip address add 192.168.254.2/24 dev eth2",
        "ip netns exec laptop ip route add default via 192.168.254.1",
    )
    rescue = "192.168.254.1"

    def rescued():
        answers = probe("laptop", [[rescue, "tcp", 22], [rescue, "tcp", 9100], [INTERNET, "tcp", 443], ["10.1.50.50", "tcp", 443]])
        assert answers[0].startswith("SSH-") and set(answers[1:]) <= {"silent", "error 113", "error 101"}, answers

    rescued()

with subtest("rules that do not load leave the guard in place"):
    gateway.succeed(
        "mkdir -p /run/systemd/system/nftables.service.d",
        "printf '[Service]\\nExecStartPre=/run/current-system/sw/bin/false\\n' >/run/systemd/system/nftables.service.d/broken.conf",
        "systemctl daemon-reload",
    )
    gateway.fail("systemctl restart nftables")
    gateway.succeed("nft list table inet gateway | grep 'guard: the real rules are not loaded'")
    gateway.wait_until_succeeds("test ! -e /run/gateway-undo/healthy", timeout=60)
    assert probe("inverter", [[INTERNET, "tcp", 443], ["10.1.60.50", "tcp", 443]]) == ["silent", "silent"]
    assert probe("internet", [[wan_address, "tcp", 22]]) == ["silent"]
    assert ask("manager", "router", "tcp", 22).startswith("SSH-")
    assert ask("desktop", "router", "tcp", 22).startswith("SSH-")
    rescued()
    gateway.succeed("rm -r /run/systemd/system/nftables.service.d; systemctl daemon-reload")
    gateway.wait_until_succeeds("nft list counter inet gateway policy_loaded", timeout=90)
    house.wait_until_succeeds(f"ip netns exec inverter ping -c1 -W1 {INTERNET}", timeout=30)

with subtest("a restart of networkd keeps the lease, the routes, the tunnels and the connections"):
    routes_before = gateway.succeed("ip route show proto bgp | sort")
    provider.succeed("journalctl --rotate; journalctl --vacuum-time=1s")
    gateway.succeed("systemctl restart systemd-networkd")
    gateway.sleep(8)
    assert wan_address in gateway.succeed("ip -4 address show dev wan0")
    assert gateway.succeed("ip route show proto bgp | sort") == routes_before
    house.succeed(f"ip netns exec inverter ping -c1 -W1 {INTERNET}")
    provider.fail("journalctl -u dnsmasq | grep -i DHCPRELEASE")
    gateway.succeed("systemctl restart 'gateway-tunnel-*'")
    for _, _, inside, _ in VPS.values():
        gateway.succeed(f"ping -c1 -W1 {inside}")
    # A peer that is no longer configured goes, and one that works stays when the key is missing.
    tunnel, key, old = "gateway-tunnel-resolver-02", "/etc/wireguard/resolver-02.key", "$(wg genkey | wg pubkey)"
    gateway.succeed(f"wg set wg-resolver-02 peer {old}", f"mv {key} {key}.away")
    gateway.fail(f"systemctl restart {tunnel}")
    gateway.succeed("ping -c1 -W1 10.254.53.6", f"mv {key}.away {key}", f"systemctl restart {tunnel}")
    gateway.succeed("ping -c1 -W1 10.254.53.6", "test $(wg show wg-resolver-02 peers | wc -l) = 1")

with subtest("the provider's router goes silent with the link up, and the default route is taken back"):
    def has_default():
        return "0.0.0.0/0" in house.succeed("vtysh -c 'show bgp ipv4 unicast neighbors 10.255.0.1 routes'")

    assert has_default()
    provider.succeed("ip link set eth1 arp off")
    retry(lambda _: not has_default(), timeout_seconds=60)
    gateway.succeed("grep 1 /sys/class/net/wan0/carrier")
    gateway.wait_until_succeeds("test ! -e /run/gateway-undo/healthy", timeout=60)
    out = gateway.fail("/run/booted-system/specialisation/changed/bin/switch-to-configuration switch 2>&1")
    assert "nothing is switched until they are back" in out, out
    provider.succeed("ip link set eth1 arp on")
    retry(lambda _: has_default(), timeout_seconds=60)
    gateway.wait_until_succeeds("test -e /run/gateway-undo/healthy", timeout=60)

with subtest("a changed configuration of FRR takes effect without a restart"):
    pid = gateway.succeed("pidof bgpd")
    print(gateway.succeed("/run/booted-system/specialisation/changed/bin/switch-to-configuration switch 2>&1"))
    gateway.wait_until_succeeds("vtysh -c 'show running-config' | grep -q 198.51.100.0/24", timeout=30)
    assert gateway.succeed("pidof bgpd") == pid
    gateway.wait_until_succeeds("test $(readlink /nix/var/nix/gcroots/gateway-undo) = $(readlink -f /run/current-system)", timeout=150)

with subtest("a change that cuts the house off takes itself back"):
    good = gateway.succeed("readlink -f /run/current-system").strip()
    gateway.wait_until_succeeds("systemctl is-active gateway-undo && test -e /run/gateway-undo/healthy", timeout=60)
    print(gateway.execute("/run/booted-system/specialisation/deaf/bin/switch-to-configuration switch 2>&1")[1])
    assert gateway.succeed("readlink -f /run/current-system").strip() != good
    # What was there before, an old handshake or a session that has not run out yet, does not make it good.
    house.succeed("ping -c1 -W1 10.255.0.1")
    gateway.wait_until_succeeds(f"test $(readlink -f /run/current-system) = {good}", timeout=200)
    house.wait_until_succeeds("ping -c1 -W1 10.255.0.1", timeout=60)
    gateway.succeed("grep 'gateway_change_undone 1' /run/gateway-undo/undo.prom")
    gateway.wait_until_succeeds("test -e /run/gateway-undo/healthy && journalctl -u gateway-undo | grep 'is back and works'", timeout=120)
    gateway.succeed("journalctl -u gateway-undo | grep 'taking back.*every VPS'")
    out = gateway.fail("/run/booted-system/specialisation/deaf/bin/switch-to-configuration switch 2>&1")
    assert "was taken back" in out, out
    gateway.succeed(f"test $(readlink -f /nix/var/nix/profiles/system) = {good}")

with subtest("when switching back does not help, it restarts into the last system that worked"):
    gateway.wait_until_succeeds("test -e /run/gateway-undo/healthy", timeout=60)
    # A fault that no switch repairs: the trunk is down.
    gateway.succeed("systemctl stop comin.service 2>/dev/null || true")
    gateway.execute("/run/booted-system/specialisation/broken/bin/switch-to-configuration switch >&2; ip link set trunk0 down")
    gateway.wait_for_shutdown()
    gateway.start()
    # The cable of the trunk comes late.
    gateway.block()
    gateway.wait_for_unit("multi-user.target")
    gateway.succeed(f"test $(readlink -f /run/booted-system) = {good}")
    gateway.wait_until_succeeds("ip -4 address show dev wan0 | grep 198.18.0.", timeout=60)
    gateway.succeed("nft list counter inet gateway policy_loaded; systemctl is-active frr sshd gateway-provider-watch")
    gateway.unblock()
    house.wait_until_succeeds("ip netns exec desktop ping -c1 -W1 203.0.113.10", timeout=90)
    house.wait_until_succeeds("vtysh -c 'show bgp ipv4 unicast neighbors 10.255.0.1 routes' | grep -q 0.0.0.0/0", timeout=120)
    gateway.wait_until_succeeds("test -e /run/gateway-undo/healthy", timeout=200)
    gateway.succeed(f"test $(readlink -f /run/current-system) = {good}")
    gateway.fail("systemctl --failed --no-legend | grep -v blocked-update | grep .")
