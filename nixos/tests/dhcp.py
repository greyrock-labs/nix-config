# The router's DHCP and names, from the move of the leases to a power cut (dhcp.nix).
import base64
import json
import re
import time

INTERNAL, REVERSE = "internal.greyrock.io", "1.10.in-addr.arpa"
ZONES = (INTERNAL, REVERSE, "255.255.10.in-addr.arpa")
GATEWAY, NS1 = "10.255.0.1", "10.1.20.34"
KEA_CONFIG, WANTED = "/var/lib/kea/kea-dhcp4.conf", "/run/secrets/reservations"


def kea(node, command):
    # systemd calls Kea started a moment before its socket is there.
    answer = json.loads(node.wait_until_succeeds(f"python3 {COMMAND} {command}", timeout=30))
    assert answer["result"] in (0, 3), answer
    return answer.get("arguments", {})


def wait_for(what, check, timeout=150):
    end = time.monotonic() + timeout
    while not (result := check()):
        assert time.monotonic() < end, f"timed out: {what}"
        time.sleep(0.5)
    return result


def wait_pair():
    """Both old servers in hot-standby, and in touch."""

    def state(node):
        status, out = node.execute(f"python3 {COMMAND} status-get 2>/dev/null")
        if status:
            return None
        servers = json.loads(out)["arguments"]["high-availability"][0]["ha-servers"]
        return servers["local"]["state"], servers["remote"]["last-state"], servers["remote"]["in-touch"]

    wait_for("the old pair in hot-standby", lambda: state(dns1) == state(dns2) == ("hot-standby", "hot-standby", True))


def leases(node):
    return {lease["ip-address"]: lease for lease in kea(node, "lease4-get-all").get("leases", [])}


class Device:
    """A device with a MAC address of its own. VLAN 20 is eth1, 10 is eth2, 50 is eth3 and guest is eth4."""

    def __init__(self, name, mac, vlan, hostname=None):
        self.name, self.mac, self.hostname = name, mac, hostname
        self.run = f"ip netns exec {name} "
        self.log = f"/run/{name}.leases"
        link = {20: "eth1", 10: "eth2", 50: "eth3", 4000: "eth4"}[vlan]
        client.succeed(
            f"ip link set {link} up; ip netns add {name}; ip link add {name} link {link} address {mac} type macvlan mode bridge"
            f" && ip link set {name} netns {name} && {self.run} ip link set {name} up && {self.run} ip link set lo up"
        )

    def last(self):
        """Address, seconds, server, T1 in hex, DNS server, next server and boot file."""
        return client.succeed(f"tail -n 1 {self.log}").split()

    def count(self):
        return int(client.succeed(f"touch {self.log}; wc -l <{self.log}"))

    def ask(self, options="", hostname=None, timeout=60):
        """A new lease, as after a boot."""
        before, hostname = self.count(), hostname or self.hostname
        client.succeed(
            f"{self.run} udhcpc -i {self.name} -s /etc/udhcpc.sh -p /run/{self.name}.pid -O 58 -t 3 -T 2 -A 2 -b {options}"
            + (f" -x hostname:{hostname}" if hostname else "")
            + " >/dev/null 2>&1"
        )
        wait_for(f"a lease for {self.name}", lambda: self.count() > before, timeout)
        return self.last()

    def renew(self, timeout=20):
        """At once, as at T1: by unicast to the server that gave the lease; after that fails, by broadcast."""
        before, address = self.count(), self.last()[0]
        client.succeed(f"kill -USR1 $(cat /run/{self.name}.pid)")
        wait_for(f"{self.name} renews", lambda: self.count() > before, timeout)
        assert self.last()[0] == address, self.last()
        return self.last()

    def stop(self):
        client.succeed(f"kill $(cat /run/{self.name}.pid)")
        # [i], or it finds the shell that runs it.
        wait_for("it has gone", lambda: client.execute(f"pgrep -f 'udhcpc -[i] {self.name} '")[0] != 0)


def boot(*nodes):
    for node in nodes:
        node.start()
    for node in nodes:
        node.succeed("systemctl start network-online.target")


def deploy(node, config=None, system="/run/booted-system"):
    """Switch to one of the node's configurations, as comin does."""
    # New units start only if their target has been reached before.
    node.wait_for_unit("multi-user.target")
    node.succeed(f"{system}{f'/specialisation/{config}' if config else ''}/bin/switch-to-configuration test >&2")


def dig(node, name, kind="A", extra="+short"):
    return node.succeed(f"dig @127.0.0.1 -p 5301 +norecurse {extra} {name} {kind}").split("\n")[:-1]


def ptr(address):
    return ".".join(reversed(address.split("."))) + ".in-addr.arpa"


def serials(node):
    return [int(dig(node, zone, "SOA")[0].split()[2]) for zone in ZONES]


def equal_serials():
    """Also false while one of them has no answer yet."""
    one, other = ([node.execute(f"dig @127.0.0.1 -p 5301 +short {zone} SOA")[1].split() for zone in ZONES] for node in (gateway, ns1))
    return one == other and all(len(soa) == 7 for soa in one)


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


def wait_name(name, address):
    for node in (gateway, ns1):
        wait_for(f"{name} is {address} on {node.name}", lambda: has_name(node, name, address), 30)


def applied():
    return gateway.execute("tail -n 1 /run/kea-config/kea.prom 2>/dev/null")[1].split(" ")[-1].strip()


def same_leases(one, other):
    """As step 4 compares them, before the two Keas stop and before the relays change."""
    for name, found in (("one", one), ("other", other)):
        reply = base64.b64encode(json.dumps({"result": 0, "arguments": {"leases": list(found.values())}}).encode()).decode()
        switch.succeed(f"echo {reply} | base64 -d >/root/{name}.json")
    code, text = switch.execute(f"python3 {COMPARE} /root/one.json /root/other.json")
    print(text)
    return code == 0


with subtest("the pair of today gives out addresses"):
    boot(switch, client)
    boot(dns1, dns2)
    for node in (dns1, dns2):
        node.succeed("printf 'NETBOX_TOKEN=x\\nWEBHOOK_SECRET=x\\n' >/run/secrets/kea-sync-env")
        deploy(node, "serving")
    switch.succeed("systemctl start relay-old")
    wait_pair()
    server = Device("server-a", "02:00:00:00:20:50", 20)
    desktop = Device("desktop-a", "02:00:00:00:10:50", 10)
    phone = Device("phone", "02:00:00:00:00:01", 10, "phone")
    laptop = Device("laptop", "02:00:00:00:00:07", 20, "laptop")
    for device in (server, desktop, phone, laptop):
        device.ask()
    wait_for("both have the same leases", lambda: same_leases(leases(dns1), leases(dns2)), 30)
    old = leases(dns1)
    assert len(old) == 4, old

with subtest("their Keas stop, and stay off over a reboot"):
    for node in (dns1, dns2):
        deploy(node)
        node.fail("pgrep -x kea-dhcp4")
    copies = dns1.succeed("cd /var/lib/private/kea && for f in kea-leases4.csv*; do echo \"$f $(base64 -w0 $f)\"; done").splitlines()
    for node in (dns1, dns2):
        node.succeed("sync")
        node.crash()
    boot(dns1, dns2)
    for node in (dns1, dns2):
        node.succeed("printf 'NETBOX_TOKEN=x\\nWEBHOOK_SECRET=x\\n' >/run/secrets/kea-sync-env")
        node.wait_for_unit("kea-sync")
        node.fail("systemctl cat kea-dhcp4-server")
        node.fail("pgrep -x kea-dhcp4")
        assert not node.succeed("ip -4 -o addr show dev eth1 to 10.1.20.29/32; ip -4 -o addr show dev eth1 to 10.1.20.30/32")
    switch.succeed("systemctl stop relay-old")

with subtest("first-start: the router starts with the leases of the old pair, and nobody's help"):
    boot(gateway)
    gateway.wait_until_succeeds(f"test -s {KEA_CONFIG}")
    gateway.fail("pgrep -x kea-dhcp4")
    # systemd maps the files of a unit with a dynamic user: on the disk nobody owns them.
    for line in copies:
        name, content = line.split()
        gateway.succeed(f"echo {content} | base64 -d >/var/lib/private/kea/{name}; chown nobody:nogroup /var/lib/private/kea/{name}; chmod 0600 /var/lib/private/kea/{name}")
    gateway.succeed("touch /root/leases-are-here; systemctl start kea-dhcp4-server")
    for unit in ("bind", "kea-dhcp-ddns-server", "kea-config", "matchbox", "matchbox-tftp"):
        gateway.wait_for_unit(unit)
    wait_for("Kea has its configuration", lambda: applied() == "1", 60)
    print(gateway.succeed("journalctl -u kea-config -o cat | tail -n 20; journalctl -u kea-dhcp4-server -o cat | grep -E 'WARN|ERROR' | tail -n 20 || true"))
    gateway.succeed("journalctl -u kea-config | grep 'Kea uses it, 3 reservations'")
    gateway.fail("journalctl -u kea-config -o cat | grep -iE 'desktop-a|02:00:00:00:10:50'")
    assert same_leases(old, leases(gateway))
    gateway.wait_until_succeeds("test -s /var/lib/dns-static/applied.json")
    boot(ns1)
    wait_for("ns1 has the zones", equal_serials, 60)

with subtest("relay: every device keeps its address, and gets it from the router"):
    switch.succeed("systemctl start relay")
    for device in (desktop, phone, server, laptop):
        address = device.last()[0]
        # Its old server is gone, so it asks everyone, as after a boot.
        device.stop()
        assert device.ask()[0] == address and device.last()[2] == GATEWAY, device.last()

with subtest("renewal without the relay: from VLANs 10 and 20 by unicast, with the device's own address"):
    switch.succeed("systemctl stop relay")
    for device in (phone, laptop):
        assert device.renew()[2] == GATEWAY
    switch.succeed("systemctl start relay")

with subtest("static: every name of the list, on both, with its PTR"):
    assert len(STATIC) == 27
    wait_for("ns1 has the zones", equal_serials, 30)
    for node in (gateway, ns1):
        for name, address in STATIC.items():
            assert dig(node, f"{name}.{INTERNAL}") == [address], name
            reverse = address.startswith("10.1.") or address.startswith("10.255.255.")
            # A name out of the three zones is refused, so it has no short answer either.
            assert dig(node, ptr(address), "PTR") == ([f"{name}.{INTERNAL}."] if reverse else []), name
    before = serials(gateway)
    gateway.succeed("systemctl restart dns-static")
    gateway.succeed("systemctl restart bind")
    gateway.wait_for_unit("bind")
    assert serials(gateway) == before

with subtest("transfer: a change arrives at once, and only the right key may copy a zone"):
    gateway.succeed(
        f"printf 'server 127.0.0.1 5301\\nzone {INTERNAL}\\nupdate add probe.{INTERNAL} 60 A 192.0.2.9\\nsend\\n' | runuser -u named -- nsupdate -k /run/named/session.key"
    )
    wait_for("the change is on ns1", lambda: dig(ns1, f"probe.{INTERNAL}") == ["192.0.2.9"], 5)
    axfr = f"dig @{GATEWAY} -p 5301 +onesoa {INTERNAL} AXFR"
    assert "XFR size" in ns1.succeed(f"{axfr} -k /var/lib/dns-keys/transfer-ns-01.conf")
    assert "Transfer failed" in ns1.succeed(axfr)
    assert "Transfer failed" in ns1.succeed(f"{axfr} -y hmac-sha256:kea-gateway:{KEA_KEY}")
    # Kea's key may not touch what is no address: an alias, or the zone itself.
    refused = ns1.fail(
        f"printf 'server {GATEWAY} 5301\\nzone {INTERNAL}\\nupdate add x.{INTERNAL} 60 CNAME y.{INTERNAL}\\nsend\\n' | nsupdate -y hmac-sha256:kea-gateway:{KEA_KEY} 2>&1"
    )
    assert "REFUSED" in refused, refused
    # Nobody else reaches BIND.
    for source in ("10.255.0.2", "10.1.20.9", "10.1.10.1"):
        for transport in ("+notcp", "+tcp"):
            switch.fail(f"dig -b {source} {transport} +tries=1 +time=2 @{GATEWAY} -p 5301 {INTERNAL} SOA")

with subtest("the exporters answer the cluster"):
    for port, metric in ((9547, "kea_dhcp4"), (9119, "bind_up 1"), (9100, "kea_config_applied 1")):
        switch.wait_until_succeeds(f"curl -sf --interface 10.1.20.10 http://{GATEWAY}:{port}/metrics | grep '^{metric}' >/dev/null")

with subtest("kea-reserved: a device that sends no name gets the reservation's, and a lease of a week"):
    address, seconds, _, t1, dns, *_ = desktop.last()
    assert (address, seconds, int(t1, 16), dns) == ("10.1.10.50", "604800", 14400, "10.1.20.23"), desktop.last()
    wait_name("desktop-a", "10.1.10.50")
    wait_name("server-a", "10.1.20.50")

def failed_updates():
    return int(gateway.execute("journalctl -u kea-dhcp-ddns-server | grep -c DHCP_DDNS_ADD_FAILED")[1])


with subtest("another-system: a reserved machine with another client id keeps its address and its name"):
    for options in ("-C", "-C -x 0x3d:00c0ffee01", "-C -x 0x3d:00c0ffee02"):
        desktop.stop()
        assert desktop.ask(options)[0] == "10.1.10.50", desktop.last()
        time.sleep(3)
        assert has_name(gateway, "desktop-a", "10.1.10.50"), options
    assert len([v for v in leases(gateway).values() if v["hw-address"] == desktop.mac]) == 1
    assert failed_updates() == 0

with subtest("kea-add, kea-renew: an unreserved device registers the name it sends"):
    phone_address, seconds, _, t1, *_ = phone.last()
    assert (seconds, int(t1, 16)) == ("28800", 14400), phone.last()
    wait_name("phone", phone_address)
    dhcid = dig(gateway, f"phone.{INTERNAL}", "DHCID")
    assert dhcid
    phone.renew()
    time.sleep(3)
    assert has_name(gateway, "phone", phone_address) and dig(gateway, f"phone.{INTERNAL}", "DHCID") == dhcid

with subtest("kea-expire: the name goes with the lease, on a network the router is in itself"):
    sensor = Device("sensor", "02:00:00:00:00:02", 50, "sensor")
    sensor_address, seconds, *_ = sensor.ask()
    assert seconds == "40" and sensor_address.startswith("10.1.50."), sensor.last()
    wait_name("sensor", sensor_address)
    sensor.stop()
    for node in (gateway, ns1):
        wait_for(f"sensor is gone on {node.name}", lambda: no_name(node, "sensor", sensor_address), 90)

with subtest("guest: addresses and no names, for a reserved device either"):
    for name, mac, wanted in (("visitor", "02:00:00:00:40:50", "192.168.23.50"), ("tourist", "02:00:00:00:00:08", None)):
        device = Device(name, mac, 4000, name)
        got = device.ask()[0]
        assert got == (wanted or got) and got.startswith("192.168.23."), device.last()
        time.sleep(3)
        lease = leases(gateway)[got]
        assert (lease["fqdn-fwd"], lease["fqdn-rev"]) == (False, False), lease
        answer = "\n".join(dig(gateway, f"{name}.{INTERNAL}", "A", "+noall +comments +answer"))
        assert "status: NXDOMAIN" in answer and re.search(r"flags:[^;]* aa[ ;]", answer), answer

with subtest("kea-conflict: nobody takes a static name or another device's"):
    before = dig(gateway, f"unleashed.{INTERNAL}", extra="+noall +answer")
    thief = Device("thief", "02:00:00:00:00:03", 10, "unleashed")
    second = Device("second", "02:00:00:00:00:04", 10, "desktop-a")
    failed = failed_updates()
    taken = [thief.ask()[0], second.ask()[0]]
    wait_for("both are refused", lambda: failed_updates() == failed + 2, 30)
    assert dig(gateway, f"unleashed.{INTERNAL}", extra="+noall +answer") == before
    assert has_name(gateway, "desktop-a", "10.1.10.50")
    for address in taken:
        assert dig(gateway, ptr(address), "PTR") == [], address

with subtest("static: a name Kea holds becomes static, and a PTR that went comes back"):
    # Both as they are after a device with a lease has joined the list.
    address = STATIC["unleashed"]
    dhcid = dig(gateway, f"desktop-a.{INTERNAL}", "DHCID")[0].replace(" ", "")
    gateway.succeed(
        f"printf 'server 127.0.0.1 5301\nzone {INTERNAL}\nupdate add unleashed.{INTERNAL} 300 DHCID {dhcid}\nsend\n"
        f"zone {REVERSE}\nupdate delete {ptr(address)} PTR\nsend\n' | nsupdate -y hmac-sha256:kea-gateway:{KEA_KEY}"
    )
    assert not has_name(gateway, "unleashed", address)
    gateway.succeed("systemctl start dns-static")
    assert has_name(gateway, "unleashed", address) and dig(gateway, f"unleashed.{INTERNAL}", "DHCID") == []
    gateway.succeed("systemctl is-active dns-static.timer")

with subtest("kea-lost-update: a name that could not be written comes with the next renewal"):
    # Refused updates of the subtest before count as failed too.
    before = failed_updates()
    gateway.succeed("systemctl stop bind")
    late = Device("late", "02:00:00:00:00:05", 10, "late")
    late_address = late.ask()[0]
    wait_for("the update for late fails", lambda: failed_updates() > before, 60)
    gateway.succeed("systemctl start bind")
    assert dig(gateway, f"late.{INTERNAL}") == []
    late.renew()
    wait_name("late", late_address)

with subtest("reservations: a deployment with a changed file reaches the running Kea"):
    printer = Device("printer", "02:00:00:00:10:51", 10)
    assert printer.ask()[0] != "10.1.10.51"
    pid = gateway.succeed("pgrep -x kea-dhcp4")
    deploy(gateway, "changed")
    wait_for("Kea has it", lambda: "10.1.10.51" in gateway.succeed(f"cat {KEA_CONFIG}"), 60)
    assert gateway.succeed("pgrep -x kea-dhcp4") == pid, "Kea was restarted"
    printer.stop()
    address, _, _, _, dns, *_ = printer.ask()
    assert (address, dns) == ("10.1.10.51", "10.1.25.22"), printer.last()
    wait_name("printer", "10.1.10.51")

with subtest("reservations: a refused file changes nothing, and the metric says so"):
    def refused(why):
        # Without the metric and the messages of the run before.
        gateway.succeed("systemctl stop kea-config; rm -f /run/kea-config/kea.prom; systemctl start kea-config")
        run = gateway.succeed("systemctl show -p InvocationID --value kea-config").strip()
        gateway.wait_until_succeeds(f"journalctl _SYSTEMD_INVOCATION_ID={run} -o cat | grep 'refused.*{why}'", timeout=60)
        wait_for("the metric says so", lambda: applied() == "0", 60)
        assert gateway.succeed(f"sha256sum <{KEA_CONFIG}") == good
        assert kea(gateway, "config-hash-get") == running
        assert phone.renew()[2] == GATEWAY
        assert gateway.succeed("pgrep -x kea-dhcp4") == pid

    wait_for("applied", lambda: applied() == "1", 60)
    good, running = gateway.succeed(f"sha256sum <{KEA_CONFIG}"), kea(gateway, "config-hash-get")
    text = gateway.succeed(f"cat {WANTED}")
    gateway.succeed(f"cp {WANTED} /root/reservations")
    gateway.succeed(f"echo 'not json' >{WANTED}")
    refused("cannot be read")
    gateway.succeed(f"sed 's/10\\.1\\.10\\.51/10.1.60.51/' /root/reservations >{WANTED}")
    refused("kea-dhcp4 -T")
    gateway.succeed(f"cat /root/reservations >{WANTED}; mkdir -p /run/systemd/system/kea-config.service.d")
    gateway.succeed("printf '[Service]\\nEnvironment=BASE=/etc/bad-hook.json\\n' >/run/systemd/system/kea-config.service.d/bad.conf; systemctl daemon-reload")
    refused("kea-dhcp4 -T")
    # The same without that check: the running Kea refuses it, and answers no client until it has its last one again.
    gateway.succeed("echo Environment=KEA=/run/current-system/sw/bin/true >>/run/systemd/system/kea-config.service.d/bad.conf; systemctl daemon-reload")
    refused("Kea does not accept it$")
    gateway.succeed("rm -r /run/systemd/system/kea-config.service.d; systemctl daemon-reload; systemctl restart kea-config")
    wait_for("applied again", lambda: applied() == "1", 60)
    assert kea(gateway, "config-hash-get") == running
    assert gateway.succeed(f"cat {WANTED}") == text

with subtest("kea-restart: Kea that starts with an older file gets the wanted one"):
    gateway.succeed(f"systemctl stop kea-dhcp4-server; sed -i 's/10\\.1\\.10\\.51/10.1.10.52/' {KEA_CONFIG}; systemctl start kea-dhcp4-server")
    wait_for("the wanted one is back", lambda: "10.1.10.51" in json.dumps(kea(gateway, "config-get")), 90)
    wait_for("on the disk too", lambda: gateway.succeed(f"sha256sum <{KEA_CONFIG}") == good, 10)

with subtest("kea-no-reservations: without the opened file its service does not start, and the metric says so"):
    assert applied() == "1"
    gateway.execute(f"mv {WANTED} {WANTED}.away; systemctl restart kea-config")
    wait_for("the metric is 0", lambda: applied() == "0", 30)
    # systemd itself does not start it (243 is CREDENTIALS), again and again.
    gateway.wait_until_succeeds("systemctl show -P ExecMainStatus kea-config | grep -x 243", timeout=20)
    time.sleep(6)
    assert applied() == "0"
    gateway.succeed(f"mv {WANTED}.away {WANTED}")
    wait_for("Kea's configuration is the wanted one", lambda: applied() == "1", 60)

with subtest("kea-hostnames: only the listed devices get their name, and a name that no device has is counted"):
    conf = "/run/systemd/system/kea-config.service.d/names.conf"
    names = base64.b64encode(b"""[Service]\nEnvironment='HOSTNAMES=["server-a","nobody"]'\n""").decode()
    gateway.succeed(f"mkdir -p $(dirname {conf}); echo {names} | base64 -d >{conf}; systemctl daemon-reload; systemctl restart kea-config")

    def named():
        return [entry["hostname"] for subnet in kea(gateway, "config-get")["Dhcp4"]["subnet4"] for entry in subnet["reservations"] if entry.get("hostname")]

    wait_for("one name", lambda: applied() == "1" and named() == ["server-a"], 60)
    gateway.succeed("journalctl -u kea-config -o cat | grep 'reservations; 1 of the `hostnames` have none$'")
    gateway.succeed(f"rm {conf}; systemctl daemon-reload; systemctl restart kea-config")
    wait_for("all names", lambda: applied() == "1" and len(named()) > 1, 60)

with subtest("kea-bad-start: a file that Kea cannot start with is replaced"):
    gateway.succeed(f"systemctl stop kea-dhcp4-server; cat /etc/bad-hook.json >{KEA_CONFIG}; systemctl start kea-dhcp4-server")
    wait_for("the good one is there", lambda: gateway.succeed(f"sha256sum <{KEA_CONFIG}") == good, 60)
    wait_for("Kea uses it", lambda: applied() == "1", 90)
    assert phone.renew()[2] == GATEWAY

with subtest("reinstall: the router takes its zones back from a DNS node, and does not start without them"):
    wait_for("equal serials", equal_serials, 30)

    def names():
        return serials(gateway), [dig(gateway, f"{n}.{INTERNAL}", k) for n in ("phone", "late", "desktop-a") for k in ("A", "DHCID")]

    before = names()
    gateway.succeed("systemctl stop bind; rm -r /var/lib/named/*")
    gateway.succeed("systemctl start bind")
    assert names() == before, (before, names())
    ns1.succeed("systemctl stop bind")
    gateway.succeed("systemctl stop bind; rm -r /var/lib/named/*")
    gateway.fail("systemctl start bind")
    gateway.fail("pgrep -x named")
    ns1.succeed("systemctl start bind")
    wait_for("BIND starts by itself", lambda: gateway.execute("pgrep -x named")[0] == 0, 60)
    gateway.wait_for_unit("bind")
    assert serials(gateway) == before[0]
    # A damaged file counts as lost, and so does a damaged journal.
    gateway.succeed(f"systemctl stop bind; truncate -s 60 /var/lib/named/{INTERNAL}.zone; systemctl start bind")
    assert serials(gateway) == before[0]
    gateway.succeed(f"systemctl stop bind; head -c 4096 /dev/urandom >/var/lib/named/{INTERNAL}.zone.jnl; systemctl start bind")
    assert serials(gateway) == before[0]
    # A write still reaches the copy: the serials go on from where they were.
    gateway.succeed(
        f"printf 'server 127.0.0.1 5301\\nzone {INTERNAL}\\nupdate delete probe.{INTERNAL}\\nsend\\n' | runuser -u named -- nsupdate -k /run/named/session.key"
    )

    def deleted():
        answer = "\n".join(dig(ns1, f"probe.{INTERNAL}", "A", "+noall +comments +answer"))
        return "status: NXDOMAIN" in answer and bool(re.search(r"flags:[^;]* aa[ ;]", answer))

    wait_for("the change is on ns1", deleted, 10)

with subtest("boot-options: who is sent to Matchbox, and who is not"):
    machines = [Device("machine", "02:00:00:00:00:09", 20), Device("machine-b", "02:00:00:00:00:0c", 10)]
    other = Device("other", "02:00:00:00:00:0a", 50)
    pxe, http = "-V PXEClient:Arch:00007:UNDI:003016 -x 0x5d:0007", "-V HTTPClient:Arch:00016:UNDI:003001 -x 0x5d:0010"
    ipxe = f"{pxe} -x 0x4d:69505845"
    for options, next_server, file in (
        (pxe, GATEWAY, "ipxe.efi"),
        (http, None, f"http://{GATEWAY}/assets/ipxe.efi"),
        (ipxe, None, f"http://{GATEWAY}/boot.ipxe"),
        ("", None, "none"),
    ):
        for machine in machines:
            lease = machine.ask(options)
            assert lease[6] == file and lease[5] == (next_server or lease[5]), (machine.name, options, lease)
            machine.stop()
        lease = other.ask(options)
        assert lease[6] == "none", (options, lease)
        other.stop()
    # Only VLANs 10 and 20 get files.
    for source in ("10.1.20.9", "10.1.10.1"):
        for path in ("boot.ipxe", "assets/ipxe.efi", "ipxe"):
            switch.succeed(f"curl -sf --interface {source} -o /dev/null http://{GATEWAY}/{path}")
        switch.succeed(f"curl -sf -m 10 --interface {source} -o /dev/null tftp://{GATEWAY}/ipxe.efi")
    for url in (f"http://{GATEWAY}/boot.ipxe", f"tftp://{GATEWAY}/ipxe.efi"):
        switch.fail(f"curl -sf -m 3 --interface 10.255.0.2 -o /dev/null {url}")
    # Nor a device in a network that the router is in itself.
    other.ask()
    client.succeed(f"{other.run}ping -c 1 -W 3 {GATEWAY}")
    for url in (f"http://{GATEWAY}/boot.ipxe", f"tftp://{GATEWAY}/ipxe.efi"):
        client.fail(f"{other.run}curl -sf -m 3 -o /dev/null {url}")
    other.stop()

with subtest("old-kea: nothing but its configuration keeps an old Kea from serving beside the router's"):
    # Why dns-01 and dns-02 get `active = false` before the router's Kea starts.
    switch.succeed("systemctl stop relay")
    for node in (dns1, dns2):
        deploy(node, "serving")
    wait_pair()
    stray = Device("stray", "02:00:00:00:00:0b", 20)
    assert stray.ask()[2] in ("10.1.20.29", "10.1.20.30"), stray.last()
    for node in (dns1, dns2):
        node.crash()
    switch.succeed("systemctl start relay")

with subtest("netboot: a machine without a disk boots into the installer, and waits there"):
    bare.start()
    mac = "52:54:00:12:01:01"

    def installer():
        address = next((a for a, v in leases(gateway).items() if v["hw-address"] == mac), None)
        ssh = "ssh -i /etc/ssh-key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=3 -o BatchMode=yes"
        status, out = switch.execute(f"{ssh} root@{address} 'hostname; cat /proc/cmdline' 2>/dev/null") if address else (1, "")
        return out if status == 0 else None

    out = wait_for("the installer answers", installer, 600)
    print(out)
    assert out.startswith("installer\n"), out
    bare.crash()

with subtest("no-help: after a power cut the router starts from its disk, with nothing else running"):
    def kept():
        found = leases(gateway)
        return {a: (found[a]["hw-address"], found[a]["cltt"] + found[a]["valid-lft"]) for a in (phone_address, "10.1.10.50", "10.1.20.50")}

    before = kept()
    gateway.succeed("sync")
    for node in (gateway, ns1):
        node.crash()
    switch.succeed("systemctl stop netbox")
    boot(gateway)
    for unit in ("bind", "kea-dhcp4-server", "kea-dhcp-ddns-server", "kea-config", "prometheus-kea-exporter"):
        gateway.wait_for_unit(unit)
    assert has_name(gateway, "phone", phone_address)
    assert dig(gateway, f"unleashed.{INTERNAL}") == [STATIC["unleashed"]]
    assert kept() == before, (kept(), before)
    phone.renew()
    tablet = Device("tablet", "02:00:00:00:00:06", 50, "tablet")
    tablet_address = tablet.ask()[0]
    wait_for("its name", lambda: has_name(gateway, "tablet", tablet_address), 30)
    print(gateway.succeed("systemd-analyze blame | head -n 5; ls -la /run/kea /var/lib/dns-keys; systemctl --failed --no-legend"))
    assert not gateway.succeed("systemctl --failed --no-legend --plain").strip()
