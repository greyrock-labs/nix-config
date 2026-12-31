#!/usr/bin/env python3
"""Test how nixos/modules/kea/kea-sync.py and nixos/modules/dns/dns-sync.py handle failures of Kea and NetBox."""
import importlib.util
import io
import json
import os
import pathlib
import socket
import sys
import tempfile
import threading
import unittest
from unittest import mock

sys.dont_write_bytecode = True
MODULES = pathlib.Path(__file__).resolve().parent.parent / "nixos/modules"
os.environ.update(KEA_INTERFACE="eth0", KEA_SERVER_NAME="test", LISTEN="127.0.0.1:0", NETBOX_TOKEN="test",
                  TECHNITIUM_TOKEN="test", WEBHOOK_SECRET="test")
os.environ.pop("KEA_HOSTNAMES", None)


def load(path):
    file = MODULES / path
    spec = importlib.util.spec_from_file_location(file.stem.replace("-", "_"), file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    module.log = lambda msg: None
    return module


kea_sync, dns_sync = load("kea/kea-sync.py"), load("dns/dns-sync.py")


def netbox(rows, following=None):
    body = json.dumps({"count": len(rows), "next": following, "results": rows}).encode()
    return mock.patch("urllib.request.urlopen", lambda *args, **kwargs: io.BytesIO(body))


class KeaSync(unittest.TestCase):
    """Against a fake Kea that runs `self.live` and reads the file when it restarts."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = pathlib.Path(tmp.name) / "kea-dhcp4.conf"
        self.wanted, self.calls, self.answers, self.after_set = {"n": 0}, [], {}, lambda: None
        for name, value in {"OUT": str(self.out), "HASH": f"{self.out}.hash", "kea": self.kea,
                            "build": lambda: (self.wanted, 1)}.items():
            patch = mock.patch.object(kea_sync, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        self.live = None
        self.assertTrue(kea_sync.sync("test"))
        self.old = self.out.read_text()
        self.wanted = {"n": 1}

    def kea(self, command, arguments=None):
        self.calls.append(command)
        answer = self.answers.get(command, 0)
        if isinstance(answer, Exception):
            raise answer
        if command == "config-set" and answer == 0:
            self.live = arguments
        reply = {"result": answer, "text": "", "arguments": {"hash": f"hash of {self.live}"}}
        if command == "config-set" and answer == 0:
            self.after_set()
        return reply

    def disk_full(self, path, text):
        if path == kea_sync.OUT:
            raise OSError
        pathlib.Path(path).write_text(text)

    def restart_kea(self):
        self.live = json.loads(self.out.read_text())

    def assert_next_sync_repairs(self):
        self.answers.clear()
        self.after_set = lambda: None
        self.assertTrue(kea_sync.sync("test"))
        self.assertEqual(self.live, self.wanted)
        self.assertEqual(json.loads(self.out.read_text()), self.wanted)
        self.calls.clear()
        self.assertTrue(kea_sync.sync("test"))
        self.assertNotIn("config-set", self.calls)

    def test_applies_a_change_once(self):
        self.assert_next_sync_repairs()

    def test_retries_a_failed_change(self):
        for answer in (1, TimeoutError(), ConnectionError()):
            for exists in (True, False):
                with self.subTest(answer=answer, exists=exists):
                    self.wanted = {"n": self.wanted["n"] + 1}
                    if not exists:
                        self.out.unlink()
                    before = kea_sync.read(self.out)
                    self.answers["config-set"] = answer
                    self.assertFalse(kea_sync.sync("test"))
                    self.assertEqual(kea_sync.read(self.out), before)  # what Kea reads if it restarts now
                    self.assert_next_sync_repairs()

    def test_retries_when_netbox_goes_back_after_a_failed_change(self):
        self.answers["config-set"] = 1
        self.assertFalse(kea_sync.sync("test"))
        self.live, self.wanted = {"unknown": True}, {"n": 0}
        self.assert_next_sync_repairs()

    def test_retries_when_the_file_was_not_written(self):
        with mock.patch.object(kea_sync, "write", side_effect=self.disk_full):
            self.assertFalse(kea_sync.sync("test"))
        self.assertEqual(self.out.read_text(), self.old)
        self.assert_next_sync_repairs()

    def test_repairs_a_kea_that_restarted_before_the_file_was_written(self):
        self.after_set = self.restart_kea
        kea_sync.sync("test")
        self.assertEqual(self.live, {"n": 0})
        self.assert_next_sync_repairs()

    def test_repairs_a_kea_that_read_the_file_before_an_offline_write(self):
        self.answers["version-get"] = FileNotFoundError()
        self.assertTrue(kea_sync.sync("startup"))
        self.live = {"n": 0}
        self.assert_next_sync_repairs()

    def test_a_correction_gets_through_when_kea_stops_after_a_failed_change(self):
        self.answers["config-set"] = 1
        self.assertFalse(kea_sync.sync("test"))
        self.answers["version-get"] = FileNotFoundError()
        self.wanted = {"n": 2}
        self.assertTrue(kea_sync.sync("test"))
        self.assertEqual(json.loads(self.out.read_text()), self.wanted)
        self.restart_kea()
        self.assert_next_sync_repairs()

    def test_an_error_before_the_change_leaves_everything(self):
        for command, answer in (("config-test", 1), ("config-test", TimeoutError()), ("config-test", ConnectionError()),
                                ("version-get", TimeoutError())):
            with self.subTest(command=command, answer=answer):
                self.answers = {command: answer}
                self.assertFalse(kea_sync.sync("test"))
                self.assertEqual(self.out.read_text(), self.old)
                self.assertEqual(self.live, {"n": 0})

    def test_only_writes_the_first_config_when_kea_is_not_running(self):
        for answer in (FileNotFoundError(), ConnectionRefusedError()):
            with self.subTest(answer=answer):
                self.out.unlink(missing_ok=True)
                pathlib.Path(kea_sync.HASH).unlink(missing_ok=True)
                self.answers["version-get"] = answer
                self.assertTrue(kea_sync.sync("startup"))
                self.assertEqual(json.loads(self.out.read_text()), self.wanted)
                # Kea may be unable to start with that one, so a correction has to get through.
                self.wanted = {"n": self.wanted["n"] + 1}
                self.assertTrue(kea_sync.sync("test"))
                self.assertEqual(json.loads(self.out.read_text()), self.wanted)


class KeaSocket(unittest.TestCase):
    def ask(self, *chunks):
        """kea()'s result, or its exception, when Kea sends these chunks and closes."""
        with tempfile.TemporaryDirectory() as tmp, socket.socket(socket.AF_UNIX) as server:
            server.bind(tmp + "/s")
            server.listen()
            result = []

            def serve():
                conn, _ = server.accept()
                with conn:
                    conn.recv(65536)
                    for chunk in chunks:
                        conn.sendall(chunk)

            def client():
                try:
                    result.append(kea_sync.kea("version-get"))
                except Exception as e:
                    result.append(e)

            with mock.patch.object(kea_sync, "KEA_SOCKET", tmp + "/s"):
                threading.Thread(target=serve, daemon=True).start()
                thread = threading.Thread(target=client, daemon=True)
                thread.start()
                thread.join(5)
            self.assertTrue(result, "kea() did not return")
            return result[0]

    def test_reads_an_answer_in_pieces(self):
        # A fake socket: a real one may join the pieces.
        with mock.patch("socket.socket") as fake:
            fake.return_value.__enter__.return_value.recv.side_effect = [
                b'[{"result": 0, "te', b'xt": "\xc3', b'\xa9"}]']
            self.assertEqual(kea_sync.kea("version-get"), {"result": 0, "text": "\u00e9"})

    def test_closed_connection_is_an_error(self):
        self.assertIsInstance(self.ask(b'{"res'), ConnectionError)
        self.assertIsInstance(self.ask(), ConnectionError)


class NetBox(unittest.TestCase):
    row = {"address": "10.0.0.5/24", "description": "a", "comments": "MAC 00:11:22:33:44:55; DHCP server dhcp-vlan10",
           "dns_name": "a.internal.greyrock.io"}

    def test_complete_answer(self):
        with netbox([self.row]):
            self.assertEqual(list(kea_sync.netbox_reservations()), ["dhcp-vlan10"])
            self.assertEqual(dns_sync.netbox_names(), [("a.internal.greyrock.io", "10.0.0.5")])

    def hostnames(self, wanted, dns_name="a.internal.greyrock.io"):
        with netbox([self.row | {"dns_name": dns_name}]), mock.patch.object(kea_sync, "KEA_HOSTNAMES", wanted):
            return [r.get("hostname") for r in kea_sync.netbox_reservations()["dhcp-vlan10"]]

    def test_hostname_is_the_short_name(self):
        self.assertEqual(self.hostnames("all"), ["a"])
        self.assertEqual(self.hostnames("all", "a.internal.greyrock.io."), ["a"])

    def test_no_hostname_unless_wanted(self):
        with netbox([self.row]):
            self.assertNotIn("hostname", kea_sync.netbox_reservations()["dhcp-vlan10"][0])

    def test_no_hostname_outside_the_zone(self):
        self.assertEqual(self.hostnames("all", "a.greyrock.io"), [None])

    def test_no_hostname_without_dns_name(self):
        self.assertEqual(self.hostnames("all", ""), [None])

    def test_pilot_limits_hostnames(self):
        self.assertEqual(self.hostnames("b,a"), ["a"])
        self.assertEqual(self.hostnames("b,ab"), [None])

    def test_more_pages_are_an_error(self):
        with netbox([self.row], "https://netbox.example.org/?offset=1000"):
            self.assertRaises(ValueError, kea_sync.netbox_reservations)
            self.assertRaises(ValueError, dns_sync.netbox_names)

    def test_no_reservations_is_an_error(self):
        with netbox([]):
            self.assertRaises(ValueError, kea_sync.netbox_reservations)


if __name__ == "__main__":
    unittest.main()
