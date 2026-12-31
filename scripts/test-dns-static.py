#!/usr/bin/env python3
"""Tests of nixos/modules/bind/static-records.py: which updates the static list needs (nixos/tests/lint.nix runs them)."""

import importlib.util
import json
import pathlib
import tempfile
import unittest
from unittest import mock

path = pathlib.Path(__file__).parent.parent / "nixos/modules/bind/static-records.py"
spec = importlib.util.spec_from_file_location("static_records", path)
sr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sr)

FWD, REV, REV255 = "internal.greyrock.io", "1.10.in-addr.arpa", "255.255.10.in-addr.arpa"


def ptr(address):
    return ".".join(reversed(address.split("."))) + ".in-addr.arpa"


def records(**names):
    """The live records of names that are right: A and, where there is a reverse zone, PTR."""
    out = {}
    for name, address in names.items():
        name = name.replace("_", "-")
        out[f"{name}.{FWD}", "A"] = {address}
        if sr.reverse_zone(address):
            out[ptr(address), "PTR"] = {f"{name}.{FWD}"}
    return out


class Plan(unittest.TestCase):
    A = {"a": "10.1.20.5"}
    WAS = {"a": ["10.1.20.5"]}

    def test_adds_a_and_ptr(self):
        self.assertEqual(sr.plan(self.A, {}, {}), {
            FWD: [f"update delete a.{FWD}. A", f"update delete a.{FWD}. DHCID", f"update add a.{FWD}. 300 A 10.1.20.5"],
            REV: [f"update delete 5.20.1.10.in-addr.arpa. {t}" for t in ("PTR", "DHCID")]
            + [f"update add 5.20.1.10.in-addr.arpa. 300 PTR a.{FWD}."],
        })

    def test_nothing_to_do_is_empty(self):
        self.assertEqual(sr.plan(self.A, self.WAS, records(a="10.1.20.5")), {})

    def test_changed_address_replaces_both(self):
        p = sr.plan({"a": "10.1.20.6"}, self.WAS, records(a="10.1.20.5"))
        self.assertIn(f"update add a.{FWD}. 300 A 10.1.20.6", p[FWD])
        self.assertIn(f"update add 6.20.1.10.in-addr.arpa. 300 PTR a.{FWD}.", p[REV])
        self.assertIn(f"update delete 5.20.1.10.in-addr.arpa. PTR a.{FWD}.", p[REV])

    def test_removed_name_goes(self):
        self.assertEqual(sr.plan({}, self.WAS, records(a="10.1.20.5")), {
            FWD: [f"update delete a.{FWD}. A 10.1.20.5"],
            REV: [f"update delete 5.20.1.10.in-addr.arpa. PTR a.{FWD}."],
        })

    def test_removed_name_with_foreign_value_stays(self):
        live = {(f"a.{FWD}", "A"): {"10.1.10.9"}, (ptr("10.1.20.5"), "PTR"): {f"b.{FWD}"}}
        self.assertEqual(sr.plan({}, self.WAS, live), {})

    def test_removed_name_that_kea_holds_stays(self):
        """A takeover that was taken back before the zone accepted it: the records are Kea's still."""
        kea = {(owner, "DHCID"): {"AAEB"} for owner in (f"a.{FWD}", ptr("10.1.20.5"))}
        self.assertEqual(sr.plan({}, self.WAS, records(a="10.1.20.5") | kea), {})

    def test_right_a_and_missing_ptr(self):
        live = records(a="10.1.20.5")
        del live[ptr("10.1.20.5"), "PTR"]
        self.assertEqual(list(sr.plan(self.A, self.WAS, live)), [REV])

    def test_right_a_and_wrong_ptr(self):
        live = records(a="10.1.20.5") | {(ptr("10.1.20.5"), "PTR"): {f"a.{FWD}", f"b.{FWD}"}}
        p = sr.plan(self.A, self.WAS, live)
        self.assertEqual(list(p), [REV])
        self.assertIn("update delete 5.20.1.10.in-addr.arpa. PTR", p[REV])

    def test_move_retires_old_ptr(self):
        """The old PTR goes even when an earlier run already changed the A record."""
        live = records(a="10.1.20.6") | {(ptr("10.1.20.5"), "PTR"): {f"a.{FWD}"}}
        self.assertEqual(sr.plan({"a": "10.1.20.6"}, self.WAS, live), {REV: [f"update delete 5.20.1.10.in-addr.arpa. PTR a.{FWD}."]})

    def test_move_out_of_the_reverse_zones(self):
        p = sr.plan({"a": "10.254.53.2"}, self.WAS, records(a="10.1.20.5"))
        self.assertEqual(p[REV], [f"update delete 5.20.1.10.in-addr.arpa. PTR a.{FWD}."])

    def test_two_names_swap_addresses(self):
        """No removal may hit the PTR that the other name has just got."""
        p = sr.plan({"a": "10.1.20.6", "b": "10.1.20.5"}, {"a": ["10.1.20.5"], "b": ["10.1.20.6"]}, records(a="10.1.20.5", b="10.1.20.6"))
        self.assertEqual([line for line in p[REV] if line.startswith("update add")], [
            f"update add 6.20.1.10.in-addr.arpa. 300 PTR a.{FWD}.", f"update add 5.20.1.10.in-addr.arpa. 300 PTR b.{FWD}."])
        for address in ("5", "6"):
            lines = [line for line in p[REV] if f" {address}.20.1.10" in line]
            self.assertTrue(lines[-1].startswith("update add"), lines)

    def test_one_update_per_zone(self):
        p = sr.plan({"a": "10.1.20.5", "b": "10.255.255.10"}, {}, {})
        self.assertEqual(set(p), {FWD, REV, REV255})
        for zone, lines in p.items():
            for line in lines:
                self.assertIn(f"{zone}.", line.split()[2])

    def test_no_ptr_for_tunnel_and_test_net(self):
        for address in ("10.254.53.2", "192.0.2.1", "127.0.0.1", "10.10.1.1"):
            self.assertEqual(list(sr.plan({"a": address}, {}, {})), [FWD], address)

    def test_takes_a_name_kea_holds(self):
        live = {(f"a.{FWD}", "A"): {"10.1.10.99"}}
        self.assertEqual(sr.plan(self.A, {}, live)[FWD][:2], [f"update delete a.{FWD}. A", f"update delete a.{FWD}. DHCID"])

    def test_right_records_that_kea_holds(self):
        """A device that got the name from Kea is now static: with its DHCID there, Kea would delete the name with the lease."""
        name, reverse = f"a.{FWD}", ptr("10.1.20.5")
        for owner, zone in ((name, FWD), (reverse, REV)):
            live = records(a="10.1.20.5") | {(owner, "DHCID"): {"AAEB"}}
            p = sr.plan(self.A, self.WAS, live)
            self.assertEqual(list(p), [zone])
            self.assertIn(f"update delete {owner}. DHCID", p[zone])


class Run(unittest.TestCase):
    """The whole service against zones in memory."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.wanted = pathlib.Path(tmp.name) / "wanted.json"
        self.applied = pathlib.Path(tmp.name) / "applied.json"
        self.live, self.sent, self.refuse = {}, [], set()

    def send(self, zone, lines):
        self.sent.append(zone)
        if zone in self.refuse:
            raise RuntimeError(f"{zone}: REFUSED")
        for line in lines:
            _, verb, name, *rest = line.split()
            name = name.rstrip(".")
            if verb == "add":
                self.live.setdefault((name, rest[1]), set()).add(rest[2].rstrip("."))
            elif len(rest) == 1:
                self.live.pop((name, rest[0]), None)
            else:
                self.live.get((name, rest[0]), set()).discard(rest[1].rstrip("."))

    def run_with(self, wanted):
        self.wanted.write_text(json.dumps(wanted))
        self.sent = []
        with mock.patch.object(sr, "lookup", lambda keys: {k: set(self.live.get(k, ())) for k in keys}), \
                mock.patch.object(sr, "send", self.send):
            sr.main(self.wanted, self.applied)

    def test_retry_after_one_zone_failed(self):
        self.refuse = {REV}
        with self.assertRaises(SystemExit):
            self.run_with({"a": "10.1.20.5"})
        self.assertEqual(set(self.sent), {FWD, REV})
        self.refuse = set()
        self.run_with({"a": "10.1.20.5"})
        self.assertEqual(self.sent, [REV])
        self.assertEqual(json.loads(self.applied.read_text()), {"a": ["10.1.20.5"]})

    def test_what_half_a_run_wrote_is_not_forgotten(self):
        """One zone took the change, another refused it, and then the change was taken back."""
        self.run_with({"b": "10.1.20.9"})
        for changed in ({"a": "10.1.20.5", "b": "10.1.20.9"}, {"b": "10.1.20.6"}):
            for refused in (FWD, REV):
                self.refuse = {refused}
                with self.assertRaises(SystemExit):
                    self.run_with(changed)
                self.refuse = set()
                self.run_with({"b": "10.1.20.9"})
                self.assertEqual({k: v for k, v in self.live.items() if v}, records(b="10.1.20.9"))
        self.refuse = {REV}
        with self.assertRaises(SystemExit):
            self.run_with({"b": "10.1.20.6"})
        self.refuse = set()
        self.run_with({})
        self.assertEqual({k: v for k, v in self.live.items() if v}, {})

    def test_second_run_sends_nothing(self):
        self.run_with({"a": "10.1.20.5"})
        self.run_with({"a": "10.1.20.5"})
        self.assertEqual(self.sent, [])


if __name__ == "__main__":
    unittest.main()
