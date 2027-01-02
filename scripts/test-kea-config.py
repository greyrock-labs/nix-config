#!/usr/bin/env python3
"""Tests of nixos/modules/dhcp-node/kea-config.py that the VM test `dhcp` cannot make happen, with a Kea made up here."""

import contextlib
import importlib.util
import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
SCRIPT = Path(__file__).resolve().parent.parent / "nixos/modules/dhcp-node/kea-config.py"
DEVICE = {"mac": "02:00:00:00:10:01", "address": "10.1.10.11"}


class Kea:
    """`config-set` gives the next of `answers`: a hash, None for a refusal, or an exception for an answer that is lost."""

    def __init__(self, *answers):
        self.answers, self.taken = list(answers), []

    def __call__(self, command, arguments=None):
        if command == "config-hash-get":
            return {"result": 0, "arguments": {"hash": "old"}}
        self.taken.append(arguments["v"])
        answer = self.answers.pop(0)
        if isinstance(answer, Exception):
            raise answer
        return {"result": 0, "arguments": {"hash": answer}} if answer else {"result": 1, "text": "no"}


class Test(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        subnets = [{"id": 10, "ddns-send-updates": True}, {"id": 4000}]
        (self.dir / "base").write_text(json.dumps({"Dhcp4": {"subnet4": subnets}}))

    def load(self, hostnames="all"):
        files = {"BASE": "base", "RESERVATIONS": "reservations", "OUT": "out.conf", "METRIC": "metric", "KEA": "kea"}
        env = {name: str(self.dir / file) for name, file in files.items()} | {"HOSTNAMES": json.dumps(hostnames)}
        with mock.patch.dict(os.environ, env):
            spec = importlib.util.spec_from_file_location("kea_config", SCRIPT)
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
        return module

    def named(self, hostnames):
        devices = {name: DEVICE for name in ("all", "lamp")}
        (self.dir / "reservations").write_text(json.dumps({"10": devices, "4000": devices}))
        text, what = self.load(hostnames).build()
        return [r["hostname"] for s in json.loads(text)["Dhcp4"]["subnet4"] for r in s["reservations"] if "hostname" in r], what

    def test_hostnames(self):
        self.assertEqual(self.named("all"), (["all", "lamp"], "4 reservations"))
        self.assertEqual(self.named(["all"]), (["all"], "4 reservations"))
        self.assertEqual(self.named(["lamp", "gone"]), (["lamp"], "4 reservations; 1 of the `hostnames` have none"))
        self.assertEqual(self.named([])[0], [])

    def test_a_key_twice(self):
        device = json.dumps(DEVICE)
        for text in (f'{{"10": {{"a": {device}}}, "10": {{"b": {device}}}}}', f'{{"10": {{"a": {device}, "a": {device}}}}}'):
            (self.dir / "reservations").write_text(text)
            module = self.load()
            with self.assertRaisesRegex(module.Refused, "cannot be read"):
                module.build()

    def apply(self, *answers, wanted=2):
        """What Kea was given, and the error."""
        module, kea = self.load(), Kea(*answers)
        (self.dir / "out.conf").write_text('{"v": 1}')
        with (
            mock.patch.object(module, "kea", kea),
            mock.patch.object(module, "good", lambda path: True),
            mock.patch.object(module.time, "sleep"),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            try:
                module.apply(f'{{"v": {wanted}}}', "")
                error = None
            except module.Refused as refused:
                error = refused
        return kea.taken, error, (self.dir / "out.conf").read_text()

    def test_taken(self):
        self.assertEqual(self.apply("new"), ([2], None, '{"v": 2}'))

    def test_the_last_one_comes_back(self):
        """After a refusal, after an answer that is lost, and when giving it back does not work at once."""
        for answers in ((None, "old"), (TimeoutError(), "old"), (ValueError(), ConnectionResetError(), None, "old")):
            taken, error, out = self.apply(*answers)
            self.assertEqual((taken, error.running, out), ([2] + [1] * (len(answers) - 1), "old", '{"v": 1}'))
            self.assertIn("kea_config_applied 0", (self.dir / "metric").read_text())

    def test_the_last_one_is_the_wanted_one(self):
        """As after the first start, when Kea's hash is not written down yet."""
        for lost in (None, TimeoutError()):
            (self.dir / "out.hash").unlink(missing_ok=True)
            self.assertEqual(self.apply(lost, "old", wanted=1), ([1, 1], None, '{"v": 1}'))
            self.assertEqual((self.dir / "out.hash").read_text(), "old")

    def test_the_metric_cannot_be_written(self):
        """Kea gets its last configuration all the same."""
        (self.dir / "metric").mkdir()
        taken, error, _ = self.apply(None, "old")
        self.assertEqual((taken, error.running), ([2, 1], "old"))

    def test_it_does_not_come_back(self):
        taken, error, out = self.apply(*[None] * 13)
        self.assertEqual((taken, error.running, out), ([2] + [1] * 12, None, '{"v": 1}'))


if __name__ == "__main__":
    unittest.main()
