#!/usr/bin/env python3
"""Tests of reservations.py with made-up devices: the checks and commands without sops, then the whole tool with sops and age.

Needs sops and age (1.3 or later, for hybrid keys): nix shell nixpkgs#sops nixpkgs#age
"""

import contextlib
import http.server
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
SCRIPT = Path(__file__).resolve().with_name("reservations.py")
spec = importlib.util.spec_from_file_location("reservations", SCRIPT)
rs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rs)

MAC = "02:00:00:00:10:"
STATIC = """# A comment; not-a-name = 1;
{ addresses }:
{
  dns-01 = addresses.dns-01.address;
  ns-01 = addresses.ns-01.address;
  printer-pod = "10.1.10.6";
}
"""
ADDRESSES = '{\n  dns-01 = {\n    address = "10.1.20.23";\n    kea = "10.1.20.29";\n  };\n  ns-01.address = "10.1.20.34";\n}\n'


def subnet(number, prefix):
    return {
        "id": number,
        "subnet": f"{prefix}.0/24",
        "user-context": {"router-dhcp-server": f"dhcp-vlan{number}"},
        "option-data": [{"name": "routers", "data": f"{prefix}.1"}],
    }


def entry(last, prefix="10.1.10", **other):
    return {"mac": f"{MAC}{last:02x}", "address": f"{prefix}.{last}", **other}


def devices():
    return {
        "10": {"desktop-a": entry(50), "tablet": entry(51)},
        "20": {"nas-a": entry(12, "10.1.20", dns=["10.1.25.22"])},
        "4000": {"tablet": entry(51, "192.168.23")},
    }


def make_tree(root):
    subnets = [subnet(10, "10.1.10"), subnet(20, "10.1.20"), subnet(4000, "192.168.23")]
    for name, text in {
        "nixos/modules/kea/kea-base.json": json.dumps({"Dhcp4": {"subnet4": subnets}}),
        "nixos/dns-static.nix": STATIC,
        "nixos/addresses.nix": ADDRESSES,
    }.items():
        (root / name).parent.mkdir(parents=True, exist_ok=True)
        (root / name).write_text(text)


def netbox_row(address, name, mac, net, description="", zone=".internal.greyrock.io"):
    return {
        "address": f"{address}/24",
        "dns_name": name and name + zone,
        "description": description,
        "comments": f"MAC {mac.upper()}; DHCP server dhcp-vlan{net}; a note",
    }


def netbox_rows():
    """What NetBox has for devices(), and three entries that never ask for a lease."""
    rows = [netbox_row(e["address"], name, e["mac"], net) for net, es in devices().items() for name, e in es.items()]
    rows.append(netbox_row("10.1.20.23", "dns-01", MAC + "aa", 20))
    rows.append(netbox_row("10.1.10.6", "printer-pod", MAC + "ac", 10))
    rows.append(netbox_row("10.1.20.29", "", MAC + "ab", 20, "Kea"))
    return rows


class Base(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.file = self.root / rs.FILE
        make_tree(self.root)
        # Not what the caller's shell has.
        patch = mock.patch.dict(os.environ)
        patch.start()
        self.addCleanup(patch.stop)
        for name in ("NETBOX_URL", "NETBOX_TOKEN"):
            os.environ.pop(name, None)


class WithoutSops(Base):
    """`sops` only turns the bytes round here."""

    def setUp(self):
        super().setUp()
        for name, fake in {
            "decrypt": lambda root: (root / rs.FILE).read_bytes()[::-1],
            "encrypt": lambda root, text: text[::-1],
        }.items():
            patch = mock.patch.object(rs, name, fake)
            patch.start()
            self.addCleanup(patch.stop)
        self.put(devices())

    def put(self, data):
        self.file.parent.mkdir(parents=True, exist_ok=True)
        text = data if isinstance(data, bytes) else rs.dump(data)
        self.file.write_bytes(text[::-1])

    def data(self):
        return json.loads(self.file.read_bytes()[::-1])

    def run_tool(self, *arguments, code=0):
        """What the tool prints, both streams; a refused command must leave the file as it is."""
        before = self.file.read_bytes() if self.file.exists() else None
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            self.assertEqual(rs.main(["--root", str(self.root), *arguments]), code, out.getvalue())
        if code:
            self.assertEqual(self.file.read_bytes() if self.file.exists() else None, before)
        left = [p.name for p in self.file.parent.iterdir()] if self.file.parent.exists() else []
        self.assertEqual(left, ["reservations"] if self.file.exists() else [])
        return out.getvalue()

    def refused(self, *arguments):
        return self.run_tool(*arguments, code=2)

    def check_with(self, change):
        """`check` on a file with one change made to it."""
        data = devices()
        change(data)
        self.put(data)
        return self.refused("check")

    def test_format(self):
        text = '{\n "10": {\n  "a": {\n   "address": "10.1.10.5",\n   "mac": "02:00:00:00:10:05"\n  }\n }\n}\n'
        self.assertEqual(rs.dump({"20": {}, "10": {"a": entry(5)}}), text.encode())

    def test_add(self):
        self.assertEqual(self.run_tool("add", "10", "lamp", "02-00-00-00-10-AA", "10.1.10.60"), "written, 5 reservations\n")
        self.assertEqual(self.data()["10"]["lamp"], {"mac": MAC + "aa", "address": "10.1.10.60"})
        self.run_tool("add", "20", "lamp-b", MAC + "ab", "10.1.20.60", "--dns", "10.1.25.22", "10.1.20.1")
        self.assertEqual(self.data()["20"]["lamp-b"]["dns"], ["10.1.25.22", "10.1.20.1"])

    def test_add_refuses(self):
        add = ("add", "10", "lamp")
        self.assertIn("in network 10 already", self.refused("add", "10", "tablet", MAC + "aa", "10.1.10.60"))
        self.assertIn("no network 30; there are 10, 20, 4000", self.refused("add", "30", "lamp", MAC + "aa", "10.1.30.5"))
        self.assertIn("MAC twice in one network: 10/lamp, 1 other entry", self.refused(*add, MAC + "32", "10.1.10.60"))
        self.assertIn("address twice: 10/lamp", self.refused(*add, MAC + "aa", "10.1.10.50"))
        self.assertIn("outside its network", self.refused(*add, MAC + "aa", "10.1.20.60"))
        self.assertIn("name of the static list", self.refused("add", "10", "ns-01", MAC + "aa", "10.1.10.60"))
        for net, address in (("10", "10.1.10.6"), ("20", "10.1.20.34"), ("20", "10.1.20.29")):
            out = self.refused("add", net, "lamp", MAC + "aa", address)
            self.assertIn(f"address of the static list (nixos/dns-static.nix) or of Kea itself: {net}/lamp\n", out)
        self.assertIn("DNS names: 10/nas-a", self.refused("add", "10", "nas-a", MAC + "aa", "10.1.10.60"))

    def test_messages_do_not_name_others(self):
        out = self.refused("add", "10", "lamp", MAC + "32", "10.1.10.51")
        self.assertEqual(out.count("10/lamp, 1 other entry"), 2)
        for secret in ("desktop-a", "tablet", MAC, "10.1.10.5"):
            self.assertNotIn(secret, out)

    def test_static_list_forms(self):
        """An address the tool does not understand is an error, or a device could get it."""
        static, hosts = self.root / "nixos/dns-static.nix", self.root / "nixos/addresses.nix"
        hosts.write_text(ADDRESSES.replace("{\n", '{\n  k8s-01 = "10.1.20.10";\n', 1))
        static.write_text(STATIC.replace("{\n  dns", "{\n  k8s-01 = addresses.k8s-01;\n  dns"))
        self.assertEqual(rs.load_static(self.root)["k8s-01"], "10.1.20.10")
        self.assertIn("address of the static list", self.refused("add", "20", "lamp", MAC + "aa", "10.1.20.10"))
        for value in ("addresses.nobody", "addresses.k8s-01.address", "lib.head addresses.ntp"):
            static.write_text(STATIC.replace("{\n  dns", f"{{\n  k8s-01 = {value};\n  dns"))
            self.assertIn("address of k8s-01", self.refused("check"))

    @unittest.skipUnless("STATIC_JSON" in os.environ, "only in the lint, which has Nix's own result")
    def test_static_list_of_the_repository(self):
        found = rs.load_static(SCRIPT.parent.parent)
        wanted = json.loads(Path(os.environ["STATIC_JSON"]).read_text())
        self.assertEqual({name: address for name, address in found.items() if not name.startswith("Kea ")}, wanted)

    def test_static_list_other_order(self):
        hosts = self.root / "nixos/addresses.nix"
        hosts.write_text(ADDRESSES.replace('    address = "10.1.20.23";\n', "").replace('"10.1.20.29";\n', '"10.1.20.29";\n    address = "10.1.20.23";\n'))
        self.assertEqual(rs.load_static(self.root)["dns-01"], "10.1.20.23")

    def test_not_synced(self):
        """The file is there then, and the message says so."""
        real, calls = os.fsync, []

        def fsync(file):
            calls.append(file)
            if len(calls) == 2:
                raise OSError(5, "Input/output error")
            real(file)

        with mock.patch("os.fsync", fsync), contextlib.redirect_stderr(io.StringIO()) as out:
            self.assertEqual(rs.main(["--root", str(self.root), "add", "10", "lamp", MAC + "aa", "10.1.10.60"]), 2)
        self.assertIn("the file is changed", out.getvalue())
        self.assertIn("lamp", self.data()["10"])

    def test_unreadable_tree(self):
        """Not 1, which means that NetBox differs."""
        out = io.StringIO()
        with contextlib.redirect_stderr(out):
            self.assertEqual(rs.main(["--root", str(self.root / "nowhere"), "check"]), 2)
        self.assertIn("No such file", out.getvalue())

    def test_same_mac_or_name_in_two_networks(self):
        self.run_tool("add", "20", "dock", MAC + "32", "10.1.20.50")
        self.run_tool("add", "4000", "desktop-a", MAC + "32", "192.168.23.50")
        self.run_tool("check")

    def test_change(self):
        self.run_tool("change", "desktop-a", "--mac", MAC + "AA", "--address", "10.1.10.60", "--dns", "10.1.25.22")
        self.assertEqual(self.data()["10"]["desktop-a"], entry(60, dns=["10.1.25.22"]) | {"mac": MAC + "aa"})
        self.run_tool("change", "desktop-a", "--no-dns", "--rename", "desktop-b")
        self.assertEqual(self.data()["10"]["desktop-b"], entry(60) | {"mac": MAC + "aa"})
        self.assertNotIn("desktop-a", self.data()["10"])
        self.run_tool("change", "desktop-b", "--network", "20", "--address", "10.1.20.60")
        self.assertIn("desktop-b", self.data()["20"])

    def test_change_refuses(self):
        self.assertIn("nothing to change given", self.refused("change", "desktop-a"))
        self.assertIn("no reservation lamp", self.refused("change", "lamp", "--no-dns"))
        self.assertIn("already", self.refused("change", "desktop-a", "--rename", "tablet"))
        self.assertIn("outside its network", self.refused("change", "desktop-a", "--network", "20"))
        self.assertIn("no network 30", self.refused("change", "desktop-a", "--network", "30"))
        for option, message in (("--rename", "short lower-case"), ("--network", "no network"), ("--address", "not IPv4")):
            self.assertIn(message, self.refused("change", "desktop-a", "--no-dns", option, ""))
        self.assertIn("static list", self.refused("change", "desktop-a", "--rename", "printer-pod"))

    def test_name_in_two_networks(self):
        for command in (("change", "tablet", "--no-dns"), ("remove", "tablet"), ("show", "tablet")):
            self.assertIn("networks 10, 4000: say which with --in", self.refused(*command))
        self.assertIn("no reservation tablet in network 20", self.refused("remove", "tablet", "--in", "20"))
        self.assertIn("192.168.23.51", self.run_tool("show", "tablet", "--in", "4000"))
        self.run_tool("change", "tablet", "--in", "4000", "--address", "192.168.23.60")
        self.assertEqual(self.data()["4000"]["tablet"]["address"], "192.168.23.60")
        self.assertEqual(self.data()["10"], devices()["10"])

    def test_remove(self):
        self.run_tool("remove", "tablet", "--in", "4000")
        self.assertEqual(self.data(), {net: es for net, es in devices().items() if net != "4000"})
        self.run_tool("remove", "tablet")
        self.run_tool("remove", "nas-a")
        self.assertIn("no reservation left", self.refused("remove", "desktop-a"))

    def test_show_and_list(self):
        self.assertEqual(self.run_tool("show", "nas-a"), f"  20  10.1.20.12       {MAC}0c  nas-a  dns 10.1.25.22\n")
        self.assertEqual([row.split()[3] for row in self.run_tool("list").splitlines()], ["desktop-a", "tablet", "nas-a", "tablet"])
        self.assertEqual(len(self.run_tool("list", "10").splitlines()), 2)
        self.assertIn("no network 30", self.refused("list", "30"))

    def test_unchanged_is_not_written(self):
        with mock.patch.object(rs, "encrypt", side_effect=AssertionError):
            self.assertEqual(self.run_tool("change", "desktop-a", "--address", "10.1.10.50"), "nothing to change\n")

    def test_check(self):
        self.assertEqual(self.run_tool("check"), "4 reservations, no problems\n")
        faults = {
            "MAC twice in one network: 10/desktop-a, 10/tablet": lambda d: d["10"]["tablet"].update(mac=MAC + "32"),
            "address twice: 10/desktop-a, 10/tablet": lambda d: d["10"]["tablet"].update(address="10.1.10.50"),
            "get DNS names: 10/tablet, 20/tablet": lambda d: d["20"].update(tablet=entry(60, "10.1.20")),
            "static list (nixos/dns-static.nix): 10/ns-01": lambda d: d["10"].update({"ns-01": entry(60)}),
            "static list (nixos/dns-static.nix): 4000/ns-01": lambda d: d["4000"].update({"ns-01": entry(60, "192.168.23")}),
            "outside its network: 10/tablet": lambda d: d["10"]["tablet"].update(address="10.1.11.5"),
            "unknown key: 10/tablet": lambda d: d["10"]["tablet"].update(note="x"),
            "network that kea-base.json does not have: 30/x": lambda d: d.update({"30": {"x": entry(5, "10.1.30")}}),
        }
        for last in (0, 1, 255):
            faults[f"its router's: 20/r{last}"] = lambda d, n=last: d["20"].update({f"r{n}": entry(n, "10.1.20")})
        for message, change in faults.items():
            with self.subTest(message):
                out = self.check_with(change)
                self.assertIn(message, out)
                self.assertEqual(out.count("\n"), 1, out)

    def test_check_values(self):
        bad = {
            "mac": ("02:00:00:00:10:AA", "02-00-00-00-10-aa", "02:00:00:00:10", MAC + "aa\n", None, 5, [], {}),
            "address": ("10.1.10", "10.1.10.050", "10.1.10.5/24", "fd00::1", None, 167840306, [], {}),
            "dns": ("10.1.25.22", [], None, ["x"], [5], [["10.1.25.22"]], ["10.1.25.22"] * 2),
        }
        messages = {"mac": "MAC that is missing", "address": "address that is missing", "dns": "`dns` that is not a list"}
        for key, values in bad.items():
            for value in values:
                with self.subTest(key=key, value=value):
                    self.assertIn(messages[key], self.check_with(lambda d: d["10"]["tablet"].update({key: value})))
        for name in ("Lamp", "a.b", "-a", "a-", "a_b", "", "a" * 64, "a\n"):
            with self.subTest(name=name):
                self.assertIn("short lower-case DNS label", self.check_with(lambda d: d["10"].update({name: entry(60)})))

    def test_all_problems_together(self):
        out = self.check_with(lambda d: (d["10"]["tablet"].update(mac="x", note=1), d["20"]["nas-a"].update(address="10.1.10.50")))
        for what in ("MAC that is", "unknown key", "address outside", "address twice: 10/desktop-a, 20/nas-a"):
            self.assertIn(what, out)

    def test_every_write_checks_the_whole_file(self):
        data = devices()
        data["20"]["nas-a"]["address"] = "10.1.10.9"
        self.put(data)
        add = ("add", "10", "lamp", MAC + "aa", "10.1.10.60")
        for command in (add, ("remove", "desktop-a"), ("change", "desktop-a", "--no-dns")):
            out = self.refused(*command)
            self.assertIn("outside its network: 1 entry (`check` says which)", out)
            self.assertNotIn("nas-a", out)

    def test_unreadable(self):
        twice = b'{"10": {"a": {}, "a": {}}}'
        form = (b"[]", b'{"10": {"a": 1}}')
        for text, message in ((b"desktop-a", "not JSON"), (b"\xff", "not JSON"), (twice, "twice"), *((f, "form") for f in form)):
            self.put(text)
            out = self.refused("check")
            self.assertIn(message, out)
            self.assertNotIn("desktop-a", out)

    # NetBox

    def netbox(self, *arguments, rows=None, code=0, **page):
        rows = netbox_rows() if rows is None else rows
        body = json.dumps({"count": len(rows), "next": None, "results": rows, **page}).encode()
        with (
            mock.patch.object(rs, "fetch", lambda *args: body),
            mock.patch.dict(os.environ, NETBOX_TOKEN="test"),
        ):
            return self.run_tool("from-netbox", *arguments, code=code)

    def without_dns(self):
        data = devices()
        del data["20"]["nas-a"]["dns"]
        return data

    def test_from_netbox(self):
        self.file.unlink()
        out = self.netbox()
        self.assertIn("3 left out", out)
        self.assertIn("written, 4 reservations", out)
        self.assertEqual(self.data(), self.without_dns())

    def test_from_netbox_keeps_a_file(self):
        self.assertIn("--replace", self.netbox(code=2))
        self.netbox("--replace")
        self.assertEqual(self.data(), self.without_dns())
        self.assertIn("nothing to change", self.netbox("--replace"))

    def test_from_netbox_names_from_descriptions(self):
        self.file.unlink()
        rows = netbox_rows() + [
            netbox_row("192.168.23.70", "", MAC + "70", 4000, "Tablet"),
            netbox_row("192.168.23.71", "", MAC + "71", 4000, "Someone's Phone (old)"),
            netbox_row("192.168.23.72", "", MAC + "72", 4000, "???"),
            netbox_row("10.1.10.73", "", MAC + "73", 10, "NS 01"),
        ]
        out = self.netbox(rows=rows)
        self.assertIn("4 without a DNS name", out)
        self.assertNotIn("phone", out)
        self.assertEqual(set(self.data()["4000"]), {"tablet", "tablet-2", "someones-phone-old", "device"})
        self.assertIn("ns-01-2", self.data()["10"])
        self.assertIn("equals", self.netbox("--compare", rows=rows))
        self.run_tool("change", "someones-phone-old", "--rename", "phone")
        self.assertIn("equals", self.netbox("--compare", rows=rows))

    def test_from_netbox_refuses(self):
        self.file.unlink()
        self.assertIn("gave 7 of 8", self.netbox(count=8, code=2))
        self.assertIn("gave 7 of 7", self.netbox(next="http://x", code=2))
        self.assertIn("gave 0 of 0", self.netbox(rows=[], code=2))
        bad = [
            netbox_row("10.1.10.60", "lamp", MAC + "60", 10) | {"comments": "x"},
            netbox_row("10.1.10.61", "shelf", MAC + "61", 30),
            netbox_row("10.1.10.62", "desktop-a", MAC + "62", 10),
        ]
        out = self.netbox(rows=netbox_rows() + bad, code=2)
        self.assertEqual(out.count("without one MAC and one DHCP server of kea-base.json"), 2)
        self.assertIn("(`--names` says which)", out)
        self.assertIn("name twice in one network: 1 entry", out)
        for name in ("lamp", "shelf", "desktop-a", "10.1.10"):
            self.assertNotIn(name, out)
        self.assertIn("10/desktop-a", self.netbox("--names", rows=netbox_rows() + bad, code=2))
        moved = netbox_row("10.1.10.63", "printer-pod", MAC + "63", 10)
        self.assertIn("static list at another address: 1 entry", self.netbox(rows=netbox_rows() + [moved], code=2))
        for name, zone in (("lamp", ".example.com"), ("lamp.hall", ".internal.greyrock.io"), ("lamp_1", ".internal.greyrock.io")):
            row = netbox_row("10.1.10.65", name, MAC + "65", 10, zone=zone)
            self.assertIn("DNS name is not a short name", self.netbox(rows=netbox_rows() + [row], code=2))
        for mac, server in ((MAC + "66:77", "dhcp-vlan10"), (MAC + "66", "dhcp-vlan10-old")):
            row = netbox_row("10.1.10.66", "lamp", mac, 10) | {"comments": f"MAC {mac}; DHCP server {server}"}
            self.assertIn("without one MAC and one DHCP server", self.netbox(rows=netbox_rows() + [row], code=2))
        for more in (f"MAC {MAC}67", "DHCP server dhcp-vlan20"):
            row = netbox_row("10.1.10.66", "lamp", MAC + "66", 10)
            row["comments"] += f"; {more}"
            self.assertIn("without one MAC and one DHCP server", self.netbox(rows=netbox_rows() + [row], code=2))
        self.assertIn("expected form", self.netbox(rows=[{"address": "10.1.10.64/24"}], code=2))
        with mock.patch.dict(os.environ, NETBOX_URL="http://netbox.example"):
            self.assertIn("https://", self.netbox(code=2))
        with mock.patch.dict(os.environ):
            os.environ.pop("NETBOX_TOKEN", None)
            self.assertIn("set NETBOX_TOKEN", self.refused("from-netbox"))

    def test_from_netbox_goes_by_the_address(self):
        self.file.unlink()
        rows = netbox_rows() + [netbox_row("10.1.20.34", "other-name", MAC + "ad", 20)]
        self.assertIn("4 left out", self.netbox(rows=rows))
        self.assertEqual(self.data(), self.without_dns())

    def test_token_stays_with_netbox(self):
        """Nobody else gets it, and nobody else's answer counts."""
        seen = []

        class Elsewhere(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                seen.append(self.headers["Authorization"])
                self.send_response(302 if self.path.startswith("/api") else 404)
                self.send_header("Location", f"http://localhost:{self.server.server_port}/elsewhere")
                self.end_headers()

            def log_message(self, *args):
                pass

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Elsewhere)
        self.addCleanup(server.server_close)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        env = {"NETBOX_URL": f"http://127.0.0.1:{server.server_port}", "NETBOX_TOKEN": "nbt_test"}
        # Nothing listens there, so a request through this proxy would fail before the server sees it.
        env |= {"http_proxy": "http://127.0.0.1:9", "no_proxy": ""}
        with mock.patch.dict(os.environ, env), self.assertRaisesRegex(rs.Failed, "cannot be read"):
            rs.netbox_rows()
        self.assertEqual(seen, ["Bearer nbt_test"])

    def test_token_is_not_printed(self):
        for token in ("nbt_first\nsecond", "nbt_first second", "nbt_first\u00e9"):
            with mock.patch.dict(os.environ, NETBOX_URL="http://127.0.0.1:9", NETBOX_TOKEN=token):
                out = self.refused("from-netbox", "--compare")
            self.assertIn("not one word", out)
            self.assertNotIn("first", out)

    def test_answer_cut_short(self):
        class Short(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Length", "100")
                self.end_headers()
                self.wfile.write(b"{")

            def log_message(self, *args):
                pass

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Short)
        self.addCleanup(server.server_close)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        with mock.patch.dict(os.environ, NETBOX_URL=f"http://127.0.0.1:{server.server_port}", NETBOX_TOKEN="test"):
            self.assertIn("cannot be read", self.refused("from-netbox", "--compare"))

    def test_changes_wait_for_each_other(self):
        """Each of them writes the whole file."""
        load = rs.load

        def slow(root):
            data = load(root)
            time.sleep(0.2)
            return data

        with mock.patch.object(rs, "load", slow), contextlib.redirect_stdout(io.StringIO()):
            threads = [
                threading.Thread(target=rs.main, args=(["--root", str(self.root), "add", "10", f"lamp-{n}", f"{MAC}a{n}", f"10.1.10.6{n}"],))
                for n in range(3)
            ]
            for thread in threads:
                thread.start()
            for thread in threads:
                thread.join()
        self.assertLessEqual({"lamp-0", "lamp-1", "lamp-2"}, set(self.data()["10"]))

    def test_compare(self):
        self.assertIn("NetBox equals the file: 4 reservations", self.netbox("--compare"))
        self.run_tool("change", "desktop-a", "--address", "10.1.10.60")
        self.run_tool("remove", "tablet", "--in", "10")
        self.run_tool("add", "10", "lamp", MAC + "aa", "10.1.10.61")
        out = self.netbox("--compare", code=1)
        self.assertIn("1 only in NetBox, 1 only in the file, 1 with another name or address", out)
        self.assertNotIn("lamp", out)
        out = self.netbox("--compare", "--names", code=1)
        twice = devices()
        twice["10"]["copy"] = entry(50)
        self.put(twice)
        self.assertIn("MAC twice in one network", self.netbox("--compare", code=2))
        for text in ("only in NetBox: 10/tablet", "only in the file: 10/lamp", "address: 10/desktop-a", "left out: 20/dns-01"):
            self.assertIn(text, out)


class NetBox(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        rows = netbox_rows() if self.headers["Authorization"] == "Bearer nbt_test" and "tag=dhcp-reservation" in self.path else []
        self.send_response(200)
        self.end_headers()
        self.wfile.write(json.dumps({"count": len(rows), "next": None, "results": rows}).encode())

    def log_message(self, *args):
        pass


class WithSops(Base):
    """The tool as it is called, with sops, hybrid keys made here and a small NetBox."""

    def key(self, name):
        secret = subprocess.run(["age-keygen", "-pq"], check=True, capture_output=True, text=True).stdout
        public = subprocess.run(["age-keygen", "-y"], input=secret, check=True, capture_output=True, text=True).stdout.strip()
        self.assertTrue(public.startswith("age1pq1"))
        self.keys[name] = secret
        return public

    def setUp(self):
        super().setUp()
        self.keys = {}
        public = {name: self.key(name) for name in ("owner", "gateway", "agent")}
        self.other = self.key("other")
        rules = [{"path_regex": f"^{rs.FILE}$", "key_groups": [{"age": list(public.values())}]}]
        # JSON is YAML.
        (self.root / ".sops.yaml").write_text(json.dumps({"keys": public, "creation_rules": rules}))
        # Beside the tree, so that the tree has nothing but what the tool writes.
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        (self.home / "agent").write_text(self.keys["agent"])

    def run_tool(self, *arguments, code=0, **env):
        # SOPS_AGE_RECIPIENTS would take the place of the rule, if the tool let it through.
        base = {"PATH": os.environ["PATH"], "HOME": str(self.home), "TMPDIR": str(self.home), "RESERVATIONS_ROOT": str(self.root)}
        base |= {"SOPS_AGE_RECIPIENTS": self.other, "PYTHONDONTWRITEBYTECODE": "1", "no_proxy": "*"}
        done = subprocess.run([sys.executable, SCRIPT, *arguments], capture_output=True, text=True, cwd=self.home, env=base | env)
        self.assertEqual(done.returncode, code, done.stdout + done.stderr)
        return done.stdout + done.stderr

    def test_whole(self):
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), NetBox)
        self.addCleanup(server.server_close)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        netbox = {"NETBOX_URL": f"http://127.0.0.1:{server.server_port}", "NETBOX_TOKEN": "Bearer nbt_test"}
        key = {"SOPS_AGE_KEY_FILE": str(self.home / "agent")}

        before = {p for p in self.root.rglob("*") if p.is_file()}
        self.assertIn("from-netbox` makes it", self.run_tool("check", code=2, **key))
        # A new file needs no key.
        self.assertIn("written, 4 reservations", self.run_tool("from-netbox", **netbox))
        self.assertIn("equals", self.run_tool("from-netbox", "--compare", **netbox, **key))
        self.run_tool("add", "10", "lamp-in-the-hall", MAC + "aa", "10.1.10.60", "--dns", "10.1.25.22", **key)
        self.assertIn("10.1.10.60", self.run_tool("show", "lamp-in-the-hall", **key))
        self.assertIn("1 only in the file", self.run_tool("from-netbox", "--compare", code=1, **netbox, **key))

        sealed = self.file.read_bytes()
        self.assertIn("nothing to change", self.run_tool("change", "lamp-in-the-hall", "--address", "10.1.10.60", **key))
        self.assertIn("address twice", self.run_tool("change", "lamp-in-the-hall", "--address", "10.1.10.50", code=2, **key))
        self.assertEqual(self.file.read_bytes(), sealed)

        # Nothing is left behind, and what there is shows no device.
        self.assertEqual({p for p in self.root.rglob("*") if p.is_file()} - before, {self.file})
        self.assertEqual([p.name for p in self.home.iterdir()], ["agent"])
        self.assertEqual(self.file.stat().st_mode & 0o777, 0o644)
        for word in (b"lamp-in-the-hall", b"desktop", b"10.1.10", MAC.encode()):
            self.assertNotIn(word, sealed)
        # As CI will see it, and as the gateway opens it.
        check = subprocess.run([sys.executable, SCRIPT.with_name("check-sops.py"), self.root], capture_output=True, text=True)
        self.assertEqual(check.returncode, 0, check.stderr)
        for name in ("owner", "gateway"):
            self.assertIn("5 reservations", self.run_tool("check", SOPS_AGE_KEY=self.keys[name]))

        self.assertIn("5 reservations", self.run_tool("check", SOPS_AGE_KEY_FILE="agent"))

        # Without a key, or with one that does not open it.
        self.assertIn("set SOPS_AGE_KEY_FILE", self.run_tool("list", code=2))
        out = self.run_tool("list", code=2, SOPS_AGE_KEY=self.keys["other"])
        self.assertIn("sops decrypt failed", out)
        self.assertLess(len(out), 3000)

    def test_no_rule(self):
        (self.root / ".sops.yaml").write_text("creation_rules: []\n")
        with self.assertRaisesRegex(rs.Failed, "sops encrypt failed"):
            rs.encrypt(self.root, b"{}\n")
        self.assertFalse(self.file.exists())


if __name__ == "__main__":
    unittest.main()
