#!/usr/bin/env python3
"""Tests of check-sops.py with made-up keys and files: each fault is refused once, and a correct repository passes."""

import contextlib
import importlib.util
import io
import json
import tempfile
import unittest
from pathlib import Path

import yaml

spec = importlib.util.spec_from_file_location("check_sops", Path(__file__).with_name("check-sops.py"))
check_sops = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_sops)

OWNER, HOST, OTHER = "age1pq1owner", "age1pq1host", "age1pq1other"
GATEWAY, AGENT = "age1pq1gateway", "age1pq1agent"
RESERVATIONS = "^secrets/gateway/reservations$"
CLASSICAL = "age1classical"


def rule(pattern, *keys):
    return {"path_regex": pattern, "key_groups": [{"age": list(keys)}]}


def sealed(kind="str"):
    return f"ENC[AES256_GCM,data:eA==,iv:eA==,tag:eA==,type:{kind}]"


def encrypted(*keys, value=sealed(), **other):
    enc = "-----BEGIN AGE ENCRYPTED FILE-----\neA==\n-----END AGE ENCRYPTED FILE-----\n"
    meta = {"mac": sealed(), "lastmodified": "2027-01-01T00:00:00Z", "unencrypted_suffix": "_unencrypted", "version": "3"}
    return {"token": value, "sops": {"age": [{"recipient": k, "enc": enc} for k in keys], **meta, **other}}


def binary(*keys):
    """A file in sops' binary form."""
    return json.dumps({"data": sealed(), "sops": encrypted(*keys)["sops"]})


class CheckSops(unittest.TestCase):
    def check(self, files, rules=None, keys=None):
        """The errors for a repository with these files."""
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            config = {
                "keys": {"owner": OWNER, "host": HOST} if keys is None else keys,
                "creation_rules": [rule("^secrets/host/", OWNER, HOST)] if rules is None else rules,
            }
            (root / ".sops.yaml").write_text(yaml.safe_dump(config))
            for name, content in files.items():
                path = root / "secrets" / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(content if isinstance(content, str) else yaml.safe_dump(content))
            err = io.StringIO()
            with contextlib.redirect_stderr(err), contextlib.redirect_stdout(io.StringIO()):
                code = check_sops.main(root)
            self.assertEqual(code, 1 if err.getvalue() else 0)
            return err.getvalue()

    def test_good(self):
        good = encrypted(OWNER, HOST)
        self.assertEqual(self.check({"host/a.yaml": good, "host/b.json": json.dumps(good)}), "")
        self.assertEqual(self.check({}, rules=[]), "")

    def test_classical_recipient(self):
        self.assertIn("does not begin with age1pq1", self.check({"host/a.yaml": encrypted(OWNER, HOST, CLASSICAL)}))

    def test_other_kinds_of_key(self):
        for kind in ("pgp", "kms"):
            self.assertIn(f"`{kind}` in its metadata", self.check({"host/a.yaml": encrypted(OWNER, HOST, **{kind: [{"fp": "x"}]})}))

    def test_recipients_differ_from_the_rule(self):
        self.assertIn("1 too many, 0 missing", self.check({"host/a.yaml": encrypted(OWNER, HOST, OTHER)}))
        self.assertIn("0 too many, 1 missing", self.check({"host/a.yaml": encrypted(OWNER)}))

    def test_first_rule_counts(self):
        rules = [rule("^secrets/host/a", OWNER), rule("^secrets/host/", OWNER, HOST)]
        self.assertEqual(self.check({"host/a.yaml": encrypted(OWNER)}, rules), "")

    def test_no_rule(self):
        self.assertIn("no rule", self.check({"elsewhere/a.yaml": encrypted(OWNER)}))

    def test_not_encrypted(self):
        self.assertIn("not encrypted with sops", self.check({"host/a.yaml": {"token": "x"}}))
        self.assertIn("cannot be read", self.check({"host/a.yaml": "a: b: c"}))
        self.assertIn("/token is not encrypted", self.check({"host/a.yaml": encrypted(OWNER, HOST, value="x")}))
        for value in (sealed().replace(",iv:eA==", ""), sealed() + " x", "ENC[x,type:str]"):
            self.assertIn("/token is not encrypted", self.check({"host/a.yaml": encrypted(OWNER, HOST, value=value)}))

    def test_comments(self):
        good = yaml.safe_dump({"a#b": sealed(), **encrypted(OWNER, HOST)})
        self.assertEqual(self.check({"host/a.yaml": f"#{sealed('comment')}\n{good}"}), "")
        for comment in ("# the password is x", f"#{sealed('comment')} x"):
            self.assertIn("comment that is not encrypted", self.check({"host/a.yaml": f"{comment}\n{good}"}))

    def test_repeated_key(self):
        good = encrypted(OWNER, HOST)
        self.assertIn("twice", self.check({"host/a.yaml": "token: x\n" + yaml.safe_dump(good)}))
        self.assertIn("twice", self.check({"host/a": '{"token": "x", ' + json.dumps(good)[1:]}))
        self.assertIn("twice", self.check({"host/a.yaml": f"n: {{b: x, b: '{sealed()}'}}\n" + yaml.safe_dump(good)}))

    def test_metadata(self):
        self.assertIn("no complete `mac`", self.check({"host/a.yaml": encrypted(OWNER, HOST, mac="")}))
        cut = encrypted(OWNER, HOST)
        cut["sops"]["age"][1]["enc"] = ""
        self.assertIn("no complete encrypted key", self.check({"host/a.yaml": cut}))
        self.assertIn("`note`", self.check({"host/a.yaml": encrypted(OWNER, HOST, note="x")}))

    def test_number(self):
        number = encrypted(OWNER, HOST, value=sealed("int"))
        self.assertIn("quote a number", self.check({"host/a.yaml": number}))

    def test_binary_form(self):
        """A file without .yaml or .json is encrypted as a whole: otherwise the devices' names would be readable."""
        self.assertEqual(self.check({"host/list": binary(OWNER, HOST)}), "")
        sops = encrypted(OWNER, HOST)["sops"]
        for content in (
            json.dumps({"10": {"desktop-a": {"mac": sealed()}}, "sops": sops}),
            json.dumps({"data": {"desktop-a": sealed()}, "sops": sops}),
            json.dumps({"data": sealed(), "desktop-a": sealed(), "sops": sops}),
            json.dumps({"sops": sops}),
            {"data": sealed(), "sops": sops},
        ):
            self.assertIn("host/list: not in sops' binary form", self.check({"host/list": content}))
        self.assertIn("/data is not encrypted", self.check({"host/list": json.dumps({"data": "desktop-a", "sops": sops})}))

    def check_agent(self, rules, files=None, **keys):
        return self.check(files or {}, rules, {"owner": OWNER, "gateway": GATEWAY, "host": HOST, "agent": AGENT, **keys})

    def test_agent(self):
        reservations, gateway = rule(RESERVATIONS, OWNER, GATEWAY, AGENT), rule("^secrets/gateway/", OWNER, GATEWAY)
        files = {"gateway/reservations": binary(OWNER, GATEWAY, AGENT), "gateway/a.yaml": encrypted(OWNER, GATEWAY)}
        self.assertEqual(self.check_agent([reservations, gateway], files), "")
        self.assertIn("no rule ^secrets/gateway/reservations$", self.check_agent([gateway]))
        in_yaml = json.dumps({"10": {"desktop-a": sealed()}, "sops": encrypted(OWNER, GATEWAY, AGENT)["sops"]})
        self.assertIn("binary form", self.check_agent([reservations], {"gateway/reservations": in_yaml}))
        plain = json.dumps({"10": {"desktop-a": "x"}, "sops": encrypted(OWNER, GATEWAY, AGENT)["sops"]})
        out = self.check_agent([reservations], {"gateway/reservations": plain})
        self.assertIn("binary form", out)
        self.assertNotIn("desktop-a", out)

    def test_reservations_without_the_agent(self):
        files = {"gateway/reservations": binary(OWNER, GATEWAY)}
        out = self.check(files, [rule("^secrets/gateway/", OWNER, GATEWAY)], {"owner": OWNER, "gateway": GATEWAY})
        self.assertIn("no key `agent`", out)

    def test_agent_in_another_rule(self):
        for pattern in ("^secrets/host/", "^secrets/gateway/reservations", "secrets/gateway/reservations$"):
            self.assertIn("which only ^secrets", self.check_agent([rule(pattern, OWNER, GATEWAY, AGENT)]))

    def test_agent_on_another_file(self):
        rules = [rule("^secrets/host/", OWNER, HOST)]
        self.assertIn("agent's key opens it", self.check_agent(rules, {"host/a.yaml": encrypted(OWNER, HOST, AGENT)}))

    def test_agent_rule_has_other_keys(self):
        for keys in ((OWNER, AGENT), (OWNER, GATEWAY), (OWNER, GATEWAY, AGENT, HOST)):
            self.assertIn("must have exactly", self.check_agent([rule(RESERVATIONS, *keys)]))
        self.assertIn("must have exactly", self.check({}, [rule(RESERVATIONS, OWNER, AGENT)], {"owner": OWNER, "agent": AGENT}))

    def test_agent_rule_comes_too_late(self):
        rules = [rule("^secrets/gateway/", OWNER, GATEWAY), rule(RESERVATIONS, OWNER, GATEWAY, AGENT)]
        self.assertIn("comes before", self.check_agent(rules))

    def test_rules(self):
        self.assertIn("lacks the owner", self.check({}, [rule("^secrets/host/", HOST)]))
        self.assertIn("does not begin", self.check({}, [rule("^secrets/host/", OWNER, CLASSICAL)]))
        self.assertIn("one key group", self.check({}, [{"path_regex": "x", "age": OWNER}]))
        self.assertIn("one key group", self.check({}, [{**rule("x", OWNER), "pgp": "x"}]))
        for groups in (None, [None], [{"age": None}], [{"age": [1]}]):
            self.assertIn("one key group", self.check({}, [{"path_regex": "x", "key_groups": groups}]))
        self.assertIn("no key `owner`", self.check({}, [], keys={}))
        self.assertIn("`host` does not begin", self.check({}, [], keys={"owner": OWNER, "host": CLASSICAL}))


if __name__ == "__main__":
    unittest.main()
