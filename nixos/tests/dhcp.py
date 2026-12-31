# What both parts of the test use; dhcp-names.py or dhcp-move.py follows (dhcp.nix).
import json
import re
import time

INTERNAL, REVERSE = "internal.greyrock.io", "1.10.in-addr.arpa"
ZONES = (INTERNAL, REVERSE, "255.255.10.in-addr.arpa")
OWN = {"dhcp1": "10.1.20.27", "dhcp2": "10.1.20.28", "dns1": "10.1.20.23", "dns2": "10.1.20.25"}
# As `openssl rand -base64 32` makes them.
KEYS = {
    "transfer-dhcp-02": "dHJhbnNmZXItZGhjcC0wMi0wMTIzNDU2Nzg5YWJjZGU=",
    "kea-dhcp-01": "a2VhLWRoY3AtMDEtMDEyMzQ1Njc4OWFiY2RlZmdoaWo=",
    "kea-dhcp-02": "a2VhLWRoY3AtMDItMDEyMzQ1Njc4OWFiY2RlZmdoaWo=",
}
WEBHOOK_SECRET = "webhook"


def write_keys(node):
    """What the OpenBao agent keeps on the disk of a DHCP node."""
    host = "dhcp-01" if node is dhcp1 else "dhcp-02"
    for name in KEYS if node is dhcp1 else ["transfer-dhcp-02"]:
        node.succeed(
            f"""echo 'key "{name}" {{ algorithm hmac-sha256; secret "{KEYS[name]}"; }};' >/root/key"""
            f" && install -m 0440 -g named /root/key /var/lib/dns-keys/{name}.conf"
        )
    node.succeed(f"printf %s '{KEYS['kea-' + host]}' >/root/key && install -m 0400 /root/key /var/lib/dns-keys/kea-ddns")


def write_token(node):
    """What the agent writes to /run, which is empty after a boot."""
    node.succeed(f"printf 'NETBOX_TOKEN=x\\nWEBHOOK_SECRET={WEBHOOK_SECRET}\\n' >/run/secrets/kea-sync-env")


def kea(node, command):
    answer = json.loads(node.succeed(f"python3 {COMMAND} {command}"))
    assert answer["result"] in (0, 3), answer
    return answer.get("arguments", {})


def state(node):
    """This server's own state in the pair, the partner's as it knows it, and whether they are in touch."""
    status, out = node.execute(f"python3 {COMMAND} status-get 2>/dev/null")
    if status:
        return None
    servers = json.loads(out)["arguments"]["high-availability"][0]["ha-servers"]
    return servers["local"]["state"], servers["remote"]["last-state"], servers["remote"]["in-touch"]


def wait_for(what, check, timeout=150):
    end = time.monotonic() + timeout
    while not (result := check()):
        assert time.monotonic() < end, f"timed out: {what}"
        time.sleep(0.5)
    return result


def wait_state(node, wanted, timeout=150):
    wait_for(f"{node.name} {wanted}, is {state(node)}", lambda: (state(node) or [None])[0] == wanted, timeout)


def wait_pair(a, b):
    good = ("hot-standby", "hot-standby", True)
    wait_for(f"{a.name} and {b.name} in hot-standby", lambda: state(a) == state(b) == good)


def leases(node):
    return {lease["ip-address"]: lease for lease in kea(node, "lease4-get-all").get("leases", [])}


def same_leases(a, b):
    """compare-kea-leases.py on both servers' answers."""
    for node, file in ((a, "a"), (b, "b")):
        services.succeed(f"cat >/root/{file}.json <<'END'\n{node.succeed(f'python3 {COMMAND} lease4-get-all')}\nEND")
    print(services.succeed(f"python3 {COMPARE} /root/a.json /root/b.json"))


class Device:
    """A device with a MAC address of its own. VLAN 20 is eth1, 10 is eth2 and 50 is eth3."""

    def __init__(self, name, mac, vlan, hostname=None):
        self.name, self.mac = name, mac
        self.run = f"ip netns exec {name} "
        self.log = f"/run/{name}.leases"
        link = {20: "eth1", 10: "eth2", 50: "eth3"}[vlan]
        client.succeed(
            f"ip link set {link} up; ip netns add {name}; ip link add {name} link {link} address {mac} type macvlan mode bridge"
            f" && ip link set {name} netns {name} && {self.run} ip link set {name} up && {self.run} ip link set lo up"
        )
        self.start = f"{self.run} udhcpc -i {name} -s /etc/udhcpc.sh -p /run/{name}.pid -O 58 -t 3 -T 2 -A 2 -b" + (
            f" -x hostname:{hostname}" if hostname else ""
        )

    def last(self):
        """Kind, address, seconds, server, and T1 in hex."""
        return client.succeed(f"tail -n 1 {self.log}").split()

    def count(self):
        return int(client.succeed(f"cat {self.log} 2>/dev/null | wc -l"))

    def ask(self):
        """A new device's first lease."""
        client.succeed(f"{self.start} >/dev/null 2>&1")
        wait_for(f"a lease for {self.name}", self.count, 60)
        return self.last()

    def renew(self, timeout=20, moves=False):
        """At once, as at T1: by unicast to the server that gave the lease; after that fails, by broadcast. `moves`: its
        address is no longer to be had, so it gets another one."""
        before, address = self.count(), self.last()[1]
        client.succeed(f"kill -USR1 $(cat /run/{self.name}.pid)")
        wait_for(f"{self.name} renews", lambda: self.count() > before, timeout)
        assert (self.last()[1] != address) == moves, self.last()
        return self.last()

    def stop(self):
        client.succeed(f"kill $(cat /run/{self.name}.pid)")


def boot(*nodes):
    for node in nodes:
        node.start()
    for node in nodes:
        # Not multi-user.target: it waits for kea-sync, which waits for its secrets.
        node.succeed("systemctl start network-online.target")


def dig(node, name, kind="A", extra="+short"):
    return node.succeed(f"dig @127.0.0.1 -p 5301 +norecurse {extra} {name} {kind}").split("\n")[:-1]


def ptr(address):
    return ".".join(reversed(address.split("."))) + ".in-addr.arpa"


def serials(node):
    return [int(dig(node, zone, "SOA")[0].split()[2]) for zone in ZONES]


def equal_serials(a, b):
    """Also false while one of them has no answer yet."""
    one, other = ([dig(node, zone, "SOA") for zone in ZONES] for node in (a, b))
    return all(one) and all(other) and serials(a) == serials(b)


def has_name(node, name, address):
    return dig(node, f"{name}.{INTERNAL}") == [address] and dig(node, ptr(address), "PTR") == [f"{name}.{INTERNAL}."]


def no_name(node, name, address):
    """The name is gone, and its DHCID records with it."""
    for asked in (f"{name}.{INTERNAL}", ptr(address)):
        for kind in ("A", "PTR", "DHCID"):
            answer = "\n".join(dig(node, asked, kind, "+noall +comments +answer"))
            # An error is no proof.
            assert "status: NOERROR" in answer or "status: NXDOMAIN" in answer, answer
            assert re.search(r"flags:[^;]* aa[ ;]", answer), answer
            if [line for line in answer.split("\n") if line and not line.startswith(";")]:
                return False
    return True


def wait_name(name, address, nodes=None):
    for node in nodes or (dhcp1, dhcp2):
        wait_for(f"{name} is {address} on {node.name}", lambda: has_name(node, name, address), 30)
