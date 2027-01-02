#!/usr/bin/env python3
"""Tests of nixos/modules/gateway/undo.py that would take the VM test `gateway` too long, with a clock and a house made up here."""

import importlib.util
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
SCRIPT = Path(__file__).resolve().parent.parent / "nixos/modules/gateway/undo.py"
SETTINGS = {"SWITCH_ADDRESS": "switch", "DEADLINE": "300", "SETTLE": "90", "VPSS": "vps"}


class Enough(Exception):
    """The time that a test looks at is over."""


class Undo(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        d = Path(directory.name)
        with mock.patch.dict(os.environ, SETTINGS | {"STATE_DIRECTORY": str(d), "RUNTIME_DIRECTORY": str(d)}):
            spec = importlib.util.spec_from_file_location("undo", SCRIPT)
            self.undo = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(self.undo)
        self.d, self.now, self.end = d, 0, 1000
        self.system, self.peers, self.tunnels, self.busy = "old", {"a": True}, lambda: True, lambda: False
        self.undo.GCROOT, self.undo.PEERS = d / "gcroot", d / "peers"
        self.undo.PEERS.write_text("a\n")
        self.undo.write("good", "old")
        self.undo.write("sessions", "a")
        for name, fake in {
            "say": lambda text: None,
            "running": lambda: self.system,
            "provider": lambda: True,
            "switch": lambda: True,
            "vps": lambda: self.tunnels(),
            "peers": lambda: self.peers,
            "switching": lambda: self.busy(),
            "output": self.output,
        }.items():
            self.patch(self.undo, name, fake)
        self.patch(self.undo.time, "monotonic", lambda: self.now)
        self.patch(self.undo.time, "sleep", self.sleep)

    def patch(self, *what):
        patcher = mock.patch.object(*what)
        patcher.start()
        self.addCleanup(patcher.stop)

    def sleep(self, seconds):
        self.now += seconds
        if self.now > self.end:
            raise Enough

    def output(self, *command, timeout=10):
        if command[0] == "systemd-run":
            self.system = "old"
        return ""

    def run_main(self, seconds=1000):
        self.end = self.now + seconds
        with self.assertRaises((Enough, SystemExit)) as stopped:
            self.undo.main()
        return stopped.exception

    def metric(self):
        return (self.d / "undo.prom").read_text().split()[-1]

    def test_a_good_change_is_kept_but_not_at_once(self):
        self.system = "new"
        self.assertIsInstance(self.run_main(), SystemExit)
        self.assertEqual(self.undo.read("good"), "new")
        self.assertGreaterEqual(self.now, 90)

    def test_a_fault_that_shows_late_is_taken_back(self):
        self.system = "new"
        self.tunnels = lambda: self.now < 60 or self.system == "old"
        self.run_main()
        self.assertEqual((self.system, self.undo.read("good"), self.undo.read("bad")), ("old", "old", "new"))
        self.assertEqual(self.metric(), "1")

    def test_the_time_counts_from_the_end_of_the_switch(self):
        self.system = "new"
        self.busy = lambda: self.now < 200
        self.run_main()
        self.assertGreaterEqual(self.now, 285)

    def test_a_peer_that_was_taken_out_is_not_missed(self):
        self.undo.write("sessions", "a gone")
        self.system = "new"
        self.run_main()
        self.assertEqual((self.undo.read("good"), self.undo.read("sessions")), ("new", "a"))

    def test_a_peer_that_is_down_is_missed(self):
        self.undo.PEERS.write_text("a\nb\n")
        for self.peers in {"a": True, "b": False}, {"a": True}:
            self.assertEqual(self.undo.missing({"a", "b"}), ["the BGP session with b"])

    def test_nothing_is_switched_while_a_change_is_tried(self):
        self.undo.status(True)
        self.system = "new"
        self.run_main(30)
        self.assertFalse((self.d / "healthy").exists())

    def test_the_metric_stays_down_after_the_next_good_change(self):
        self.undo.write("bad", "new")
        self.undo.write("undone", "new")
        self.system = "newer"
        self.run_main()
        self.run_main(30)
        self.assertEqual(self.metric(), "0")
        self.assertEqual(self.undo.read("bad"), "new")


if __name__ == "__main__":
    unittest.main()
