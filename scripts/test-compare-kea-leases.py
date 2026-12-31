#!/usr/bin/env python3
"""Tests of scripts/compare-kea-leases.py (nixos/tests/lint.nix runs them)."""

import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).parent / "compare-kea-leases.py"
MAC, NAME = "02:00:00:00:00:01", "somebodys-phone"


def lease(address="10.1.10.50", **changes):
    return {"ip-address": address, "hw-address": MAC, "client-id": "01:02", "subnet-id": 10, "hostname": NAME, "state": 0,
            "cltt": 1000, "valid-lft": 28800} | changes


def answer(*leases):
    return [{"result": 0 if leases else 3, "text": "", "arguments": {"leases": list(leases)}}]


class Compare(unittest.TestCase):
    def compare(self, a, b):
        with tempfile.TemporaryDirectory() as tmp:
            files = [pathlib.Path(tmp) / n for n in ("a.json", "b.json")]
            for file, content in zip(files, (a, b)):
                file.write_text(json.dumps(content))
            done = subprocess.run([sys.executable, SCRIPT, *files], capture_output=True, text=True)
        self.assertNotIn(MAC, done.stdout + done.stderr)
        self.assertNotIn(NAME, done.stdout + done.stderr)
        return done.returncode, done.stdout, done.stderr

    def test_equal_is_silent(self):
        code, out, _ = self.compare(answer(lease(), lease("10.1.10.51")), answer(lease("10.1.10.51"), lease()))
        self.assertEqual((code, out), (0, "2 and 2 leases; only in the first 0, only in the second 0, different 0\n"))

    def test_only_in_one(self):
        code, out, _ = self.compare(answer(lease(), lease("10.1.10.51")), answer(lease(), lease("10.1.10.52")))
        self.assertEqual(code, 1)
        self.assertIn("only in the first: 10.1.10.51", out)
        self.assertIn("only in the second: 10.1.10.52", out)

    def test_each_field(self):
        for field, value in {"hw-address": "02:00:00:00:00:02", "client-id": "01:03", "subnet-id": 20, "hostname": "x", "state": 1,
                             "cltt": 1001, "valid-lft": 60}.items():
            code, out, _ = self.compare(answer(lease()), answer(lease(**{field: value})))
            self.assertEqual(code, 1, field)
            self.assertIn("different: 10.1.10.50", out)

    def test_same_end_is_equal(self):
        self.assertEqual(self.compare(answer(lease()), answer(lease(**{"cltt": 1100, "valid-lft": 28700})))[0], 0)

    def test_missing_client_id_is_empty(self):
        without = lease()
        del without["client-id"]
        self.assertEqual(self.compare(answer(without), answer(lease(**{"client-id": ""})))[0], 0)

    def test_an_error_is_no_empty_list(self):
        code, _, err = self.compare(answer(), [{"result": 1, "text": "unable to forward"}])
        self.assertEqual(code, 2)
        self.assertIn("b.json", err)

    def test_another_commands_answer_is_no_empty_list(self):
        for wrong in ({"result": 0, "arguments": {"high-availability": []}}, {"result": 0, "text": "ok"}):
            code, _, err = self.compare(wrong, wrong)
            self.assertEqual(code, 2)
            self.assertIn("a.json", err)

    def test_no_leases_at_all(self):
        self.assertEqual(self.compare(answer(), {"result": 3, "text": "0 IPv4 lease(s) found."})[0], 0)


if __name__ == "__main__":
    unittest.main()
