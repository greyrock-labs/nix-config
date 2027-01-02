#!/usr/bin/env python3
"""Tests of nixos/modules/gateway/undo.py that would take the VM test `gateway` too long, with a clock and a house made up here."""

import importlib.util
import itertools
import os
import subprocess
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
        self.trunk = self.policy = lambda: True
        self.undo.GCROOT, self.undo.PEERS = d / "gcroot", d / "peers"
        self.undo.PEERS.write_text("a\n")
        # The system that the machine was started with, which start it is, and what no command may do yet.
        self.booted, self.boot, self.broken, self.ran = "old", "1", set(), []
        self.undo.write("booted", "old")
        self.undo.write("sessions", "a")
        for name, fake in {
            "say": lambda text: None,
            "running": lambda: self.system,
            "booted": lambda: self.booted,
            "boot_id": lambda: self.boot,
            "rules": lambda: self.policy(),
            "port": lambda: True,
            "provider": lambda: self.tunnels(),
            "switch": lambda: self.trunk(),
            "vps": lambda: self.tunnels(),
            "peers": lambda: self.peers,
            "switching": lambda: self.busy(),
            "output": self.output,
        }.items():
            self.patch(self.undo, name, fake)
        self.patch(self.undo.time, "monotonic", lambda: self.now)
        self.patch(self.undo.time, "sleep", self.sleep)
        self.undo.write("good", "old")

    def patch(self, *what):
        patcher = mock.patch.object(*what)
        patcher.start()
        self.addCleanup(patcher.stop)

    def sleep(self, seconds):
        self.now += seconds
        if self.now > self.end:
            raise Enough

    def output(self, *command, timeout=10):
        self.ran.append(command)
        if command[-1] in self.broken:
            raise subprocess.CalledProcessError(1, command)
        if command[0] == "systemd-run":
            self.system = self.undo.read("good")
        if command[-1] == "reboot":
            raise Enough
        return ""

    def reboots(self):
        return sum(c[-1] == "reboot" for c in self.ran)

    def run_main(self, seconds=1000):
        self.end = self.now + seconds
        with self.assertRaises((Enough, SystemExit, subprocess.CalledProcessError)) as stopped:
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


    def test_the_good_systems_own_watcher_takes_over_after_going_back(self):
        self.booted = self.system = "new"
        self.trunk = lambda: self.system == "old"
        self.assertIsInstance(self.run_main(), SystemExit)
        self.assertEqual(self.system, "old")
        self.run_main(30)
        self.assertEqual(self.metric(), "1")
        self.assertEqual(self.reboots(), 0)

    def test_a_restart_that_could_not_be_prepared_is_tried_again_and_only_done_once(self):
        self.system, self.tunnels, self.broken = "new", lambda: False, {"boot"}
        self.assertIsInstance(self.run_main(), subprocess.CalledProcessError)
        self.assertEqual((self.system, self.reboots()), ("old", 0))
        self.broken = set()
        self.run_main()
        self.assertEqual(self.reboots(), 1)
        self.boot = "2"
        self.run_main(3000)
        self.assertEqual(self.reboots(), 1)

    def test_a_first_boot_that_fails_goes_back_to_the_last_one_that_passed(self):
        self.system = "new"
        self.run_main()
        self.assertEqual((self.undo.read("good"), self.undo.read("booted")), ("new", "old"))
        (self.d / "old").touch()
        self.undo.write("booted", str(self.d / "old"))
        # The fault is the new kernel's, so switching back does not help, and the restart does.
        self.booted, self.boot, self.trunk = "new", "2", lambda: self.booted != "new"
        self.run_main()
        self.assertEqual((self.system, self.reboots()), (str(self.d / "old"), 1))
        self.booted, self.boot = self.system, "3"
        self.assertIsInstance(self.run_main(), SystemExit)
        self.assertEqual((self.undo.read("good"), self.undo.read("bad"), self.reboots()), (self.system, "new", 1))

    def test_a_first_boot_that_works_is_kept(self):
        self.undo.write("good", "new")
        self.system = self.booted = "new"
        self.run_main(200)
        self.assertEqual(self.undo.read("booted"), "new")
        self.assertTrue((self.d / "healthy").exists())

    def test_an_outage_at_a_first_boot_is_waited_for(self):
        (self.d / "old").touch()
        self.undo.write("booted", str(self.d / "old"))
        self.undo.write("good", "new")
        self.system = self.booted = "new"
        self.tunnels = lambda: self.now > 2000
        self.run_main(3000)
        self.assertEqual((self.system, self.undo.read("bad"), self.reboots()), ("new", "", 0))
        self.assertEqual(self.undo.read("booted"), "new")

    def test_a_first_boot_with_only_the_guard_goes_back(self):
        (self.d / "old").touch()
        self.undo.write("booted", str(self.d / "old"))
        self.undo.write("good", "new")
        self.system = self.booted = "new"
        # The guard lets everything through that is asked for, except WireGuard.
        self.policy = lambda: self.system != "new"
        with mock.patch.object(self.undo, "vps", lambda: self.policy()):
            self.run_main()
        self.assertEqual((self.system, self.undo.read("bad")), (str(self.d / "old"), "new"))

    def test_a_repair_by_hand_ends_the_going_back(self):
        self.system, self.trunk = "new", lambda: self.system == "repaired"
        sleep = self.undo.time.sleep

        def repair(seconds):
            sleep(seconds)
            if self.now > 400:
                self.system = "repaired"

        with mock.patch.object(self.undo.time, "sleep", repair):
            self.run_main()
        self.assertEqual((self.undo.read("good"), self.reboots()), ("repaired", 0))

    def gives_up_on(self, system, number):
        """systemd-boot has no try left for this generation."""
        (self.d / "images").mkdir(exist_ok=True)
        (self.d / "images" / f"nixos-generation-{number}-abc+0-3.efi").touch()
        (self.d / system).touch()
        (self.d / f"system-{number}-link").symlink_to(self.d / system)
        self.undo.IMAGES, self.undo.PROFILE = self.d / "images", str(self.d / "system")
        return str(self.d / system)

    def test_a_system_that_did_not_start_is_rejected_and_not_gone_back_to(self):
        # The one that started instead: the last that passed a boot, or one that was only installed.
        # And with the failed one as the last that passed a boot, because it lacked only what this does not look at.
        for system, trunk, passed in itertools.product(("old", "staged"), (True, False), (True, False)):
            with self.subTest(system=system, trunk=trunk, passed=passed):
                self.setUp()
                new = self.gives_up_on("new", 2)
                if passed:
                    self.undo.write("booted", new)
                self.undo.write("good", new)
                self.system = self.booted = system
                self.trunk = lambda: trunk
                self.run_main(3000)
                self.assertEqual((self.system, self.undo.read("good"), self.undo.read("bad")), (system, system, new))
                self.assertEqual((self.metric(), self.reboots()), ("1", 0))
                self.assertNotIn(new, [c[-1] for c in self.ran])

    def test_a_system_that_was_only_installed_and_did_not_start_is_rejected(self):
        new = self.gives_up_on("new", 2)
        self.run_main(30)
        self.assertEqual((self.undo.read("good"), self.undo.read("bad"), self.metric()), ("old", new, "1"))

    def test_the_last_try_is_not_a_failed_start(self):
        new = self.gives_up_on("new", 2)
        self.undo.write("good", new)
        self.system = self.booted = new
        self.run_main(200)
        self.assertEqual((self.undo.read("booted"), self.undo.read("bad"), self.metric()), (new, "", "0"))

    def test_a_system_that_was_only_tested_is_gone_after_a_restart_and_not_rejected(self):
        self.system = "new"
        self.run_main()
        self.system, self.boot = "old", "2"
        self.run_main()
        self.assertEqual((self.undo.read("good"), self.undo.read("bad"), self.metric()), ("old", "", "0"))

    def test_going_back_by_hand_is_a_change_like_any_other(self):
        self.system = "new"
        self.run_main()
        self.system = "old"
        self.run_main()
        self.assertEqual((self.undo.read("good"), self.undo.read("bad"), self.metric()), ("old", "", "0"))

    def test_an_outage_later_changes_nothing(self):
        self.tunnels = lambda: False
        self.run_main(3000)
        self.assertEqual((self.system, self.undo.read("bad"), self.reboots()), ("old", "", 0))


if __name__ == "__main__":
    unittest.main()
