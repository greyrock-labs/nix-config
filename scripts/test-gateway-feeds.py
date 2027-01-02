#!/usr/bin/env python3
"""Tests of nixos/modules/gateway/blocked.py and prefix.py: answers from outside that are broken, late or missing."""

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
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
MODULES = Path(__file__).resolve().parent.parent / "nixos/modules/gateway"


def load(name, settings):
    with mock.patch.dict(os.environ, settings):
        spec = importlib.util.spec_from_file_location(name, MODULES / f"{name}.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
    return module


def drop(*networks):
    records = [{"cidr": n} for n in networks] + [{"type": "metadata", "records": len(networks)}]
    return "\n".join(json.dumps(r) for r in records)


class Blocked(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.d = Path(directory.name)
        self.pages = {"/drop_v4.json": drop("192.0.2.0/24"), "/drop_v6.json": drop("2001:db8::/32"), "/cn.zone": "198.51.100.0/24\n"}
        self.short, self.chunked = set(), set()
        pages, short, chunked = self.pages, self.short, self.chunked

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                body = pages[self.path].encode()
                self.send_response(200)
                if self.path in chunked:
                    # Two pieces are announced, and the second never comes. Spamhaus answers in pieces.
                    self.send_header("Transfer-Encoding", "chunked")
                    self.end_headers()
                    self.wfile.write(b"%x\r\n%s\r\n20\r\n" % (len(body), body))
                    return
                self.send_header("Content-Length", str(len(body) + (20 if self.path in short else 0)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.url = f"http://127.0.0.1:{server.server_port}"

    def run_it(self, mode="update", needed=""):
        settings = {"STATE_DIRECTORY": str(self.d), "SPAMHAUS_URL": self.url, "COUNTRY_URL": self.url, "COUNTRIES": "cn"}
        settings |= {"CLUSTER": "10.1.20.10", "WAN": "wan0", "NEEDED": needed, "REFRESH": "0", "RETRY": "0"}
        blocked = load("blocked", settings)
        quiet = contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO())
        with mock.patch.dict(os.environ, settings), mock.patch.object(sys, "argv", ["blocked", mode]), quiet[0], quiet[1]:
            with mock.patch.object(blocked.subprocess, "run") as nft, self.assertRaises(SystemExit) as stopped:
                blocked.main()
        return stopped.exception.code, nft.call_args.kwargs["input"]

    def test_a_list_that_is_no_list_leaves_the_others_alone(self):
        for broken in ("[]", "null", "3", '{"cidr": "192.0.2.0/24"}', "<html>", ""):
            self.pages["/drop_v4.json"] = broken
            code, table = self.run_it()
            self.assertEqual(code, 1)
            self.assertIn("198.51.100.0/24", table)

    def test_a_list_that_ends_early_changes_nothing(self):
        self.pages["/cn.zone"] = "198.51.100.0/24\n203.0.113.0/24\n"
        self.assertEqual(self.run_it()[0], 0)
        self.pages["/cn.zone"] = "198.51.100.0/24\n"
        self.short.add("/cn.zone")
        code, table = self.run_it()
        self.assertEqual(code, 1)
        self.assertIn("203.0.113.0/24", table)

    def test_pieces_that_stop_coming_leave_the_others_alone(self):
        self.chunked.add("/drop_v4.json")
        code, table = self.run_it()
        self.assertEqual(code, 1)
        self.assertIn("198.51.100.0/24", table)

    def test_a_stored_network_goes_when_the_house_needs_it(self):
        self.pages["/drop_v4.json"] = drop("192.0.2.0/24", "203.0.113.0/24")
        self.run_it()
        table = self.run_it("restore", "192.0.2.9/32")[1]
        self.assertNotIn("192.0.2.0/24", table)
        self.assertIn("203.0.113.0/24", table)
        self.assertIn("2001:db8::/32", table)


class Prefix(unittest.TestCase):
    OLD, NEW = [0x20, 1, 0xD, 0xB8, 0xA0] + [0] * 11, [0x20, 1, 0xD, 0xB8, 0xB0] + [0] * 11

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.config = Path(directory.name) / "kea.json"
        settings = {"WAN": "wan0", "TRANSIT": "vlan4090", "SWITCH_ADDRESS": "fd00::2", "SWITCH_DUID": "00:03"}
        self.prefix = load("prefix", settings | {"LINK_SUBNET": "fd00::/64", "CONFIG": str(self.config)})
        self.clock, self.status, self.broken, self.restarts = 1000, [], set(), 0
        for name, fake in {"now": lambda: self.clock, "run": self.run_it}.items():
            patcher = mock.patch.object(self.prefix, name, fake)
            patcher.start()
            self.addCleanup(patcher.stop)
        self.delegation = self.prefix.Delegation()

    def run_it(self, *command):
        if command[0] in self.broken:
            raise subprocess.CalledProcessError(1, command)
        self.restarts += command[0] == "systemctl"
        if command[0] != "networkctl":
            return "[]"
        return json.dumps({} if self.status is None else {"DHCPv6Client": {"Prefixes": self.status}})

    def lease(self, network, valid, preferred):
        usec = {"ValidLifetimeUSec": (self.clock + valid) * 10**6, "PreferredLifetimeUSec": (self.clock + preferred) * 10**6}
        return {"Prefix": network, "PrefixLength": 56, **usec}

    def step(self):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            with contextlib.suppress(subprocess.CalledProcessError):
                self.delegation.step()
        kea = json.loads(self.config.read_text())["Dhcp6"]
        given = [p for r in kea["subnet6"][0]["reservations"] for p in r["prefixes"]]
        return given, kea["valid-lifetime"], kea["preferred-lifetime"]

    def test_the_new_prefix_wins_while_the_old_one_is_still_valid(self):
        self.status = [self.lease(self.OLD, 90000, 0), self.lease(self.NEW, 3600, 1800)]
        self.assertEqual(self.step(), (["2001:db8:b000::/59"], 300, 300))

    def test_an_old_prefix_alone_is_not_preferred(self):
        self.status = [self.lease(self.OLD, 90000, 0)]
        self.assertEqual(self.step(), (["2001:db8:a000::/59"], 300, 0))

    def test_without_an_answer_the_last_one_stands_until_it_runs_out(self):
        self.status = [self.lease(self.OLD, 600, 600)]
        self.step()
        self.broken = {"networkctl"}
        self.clock += 100
        self.assertEqual(self.step()[0], ["2001:db8:a000::/59"])
        # Also when the route cannot be taken away with it.
        self.broken.add("ip")
        self.clock += 500
        self.assertEqual(self.step()[0], [])

    def test_networkd_without_a_lease_yet_says_nothing(self):
        self.status = [self.lease(self.OLD, 90000, 90000)]
        self.step()
        self.status = None
        self.assertEqual(self.step()[0], ["2001:db8:a000::/59"])

    def test_a_restart_of_kea_that_failed_is_done_again(self):
        self.status = [self.lease(self.OLD, 90000, 90000)]
        self.broken = {"systemctl"}
        self.step()
        self.broken = set()
        self.step()
        self.step()
        self.assertEqual(self.restarts, 1)


if __name__ == "__main__":
    unittest.main()
