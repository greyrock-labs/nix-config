#!/usr/bin/env python3
"""Check the sops files in secrets/ against .sops.yaml. CI runs it with the lint (nixos/tests/lint.nix).

sops reads .sops.yaml only when it makes a file or is told to update its keys, and says nothing about a key that is not safe
against quantum computers. So for every file: it is encrypted, it has only age recipients, all of them hybrid ones
(age1pq1), and they are exactly those of its rule. The DHCP reservations are encrypted as a whole, and the agent's key opens
them and nothing else. Usage: check-sops.py [repository]
"""

import json
import re
import sys
from pathlib import Path

import yaml

HYBRID = "age1pq1"
# What sops writes about a file with only age keys. Anything else is another kind of key, or a setting that leaves values plain.
METADATA = {"age", "lastmodified", "mac", "unencrypted_suffix", "version"}
# The one file the agent can open (docs/servers/dns-redesign.md, "Reservations"), and the only rule its key may be in.
RESERVATIONS = "secrets/gateway/reservations"
RESERVATIONS_RULE = f"^{RESERVATIONS}$"
BASE64 = "[A-Za-z0-9+/]+={0,2}"
AGE_FILE = re.compile(r"-----BEGIN AGE ENCRYPTED FILE-----\n[A-Za-z0-9+/=\n]+\n-----END AGE ENCRYPTED FILE-----\n?")


def sealed(text, kind):
    """Whether this is one complete encrypted value of sops, and nothing beside it."""
    return bool(re.fullmatch(rf"ENC\[AES256_GCM,data:{BASE64},iv:{BASE64},tag:{BASE64},type:{kind}\]", str(text)))


def unique(pairs):
    """A mapping, or ValueError for a key that is there twice: a parser keeps the last one and hides a plain value before it."""
    keys = [key for key, _ in pairs]
    if len(keys) != len(set(keys)):
        raise ValueError("a key is there twice")
    return dict(pairs)


class Loader(yaml.SafeLoader):
    """YAML without repeated keys."""


Loader.add_constructor(
    yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG,
    lambda loader, node: unique([tuple(loader.construct_object(part, deep=True) for part in pair) for pair in node.value]),
)


def load_rules(path, errors):
    """[(pattern, recipients)] of .sops.yaml, in its order: the first that matches a file counts. And the agent's key, or None."""
    config = yaml.safe_load(path.read_text()) or {}
    owner = (config.get("keys") or {}).get("owner")
    if not owner:
        errors.append(f"{path.name}: no key `owner` under `keys`")
    for name, key in (config.get("keys") or {}).items():
        if not str(key).startswith(HYBRID):
            errors.append(f"{path.name}: the key `{name}` does not begin with {HYBRID}")
    rules = []
    for rule in config.get("creation_rules") or []:
        pattern = rule.get("path_regex")
        groups = rule.get("key_groups")
        group = groups[0] if isinstance(groups, list) and len(groups) == 1 else None
        keys = group.get("age") if isinstance(group, dict) and set(group) == {"age"} else None
        good = isinstance(keys, list) and all(isinstance(key, str) for key in keys)
        if not pattern or set(rule) != {"path_regex", "key_groups"} or not good:
            errors.append(f"{path.name}: the rule {pattern} must have a path_regex and one key group with only `age`")
            continue
        recipients = set(keys)
        if owner not in recipients:
            errors.append(f"{path.name}: the rule {pattern} lacks the owner's key")
        for key in recipients:
            if not key.startswith(HYBRID):
                errors.append(f"{path.name}: the rule {pattern} has a key that does not begin with {HYBRID}")
        rules.append((re.compile(pattern), recipients))
    agent = (config.get("keys") or {}).get("agent")
    if agent:
        errors += [f"{path.name}: {error}" for error in agent_errors(config["keys"], agent, rules)]
    return rules, agent


def agent_errors(keys, agent, rules):
    """What is wrong with the rules about the agent's key."""
    wanted = {keys.get("owner"), keys.get("gateway"), agent}
    for pattern, recipients in rules:
        if pattern.pattern != RESERVATIONS_RULE:
            if agent in recipients:
                yield f"the rule {pattern.pattern} has the agent's key, which only {RESERVATIONS_RULE} may have"
        elif recipients != wanted:
            yield f"the rule {RESERVATIONS_RULE} must have exactly the keys `owner`, `gateway` and `agent`"
    matching = [pattern.pattern for pattern, _ in rules if pattern.search(RESERVATIONS)]
    if RESERVATIONS_RULE not in matching:
        yield f"there is the key `agent` and no rule {RESERVATIONS_RULE}"
    if RESERVATIONS_RULE in matching and matching[0] != RESERVATIONS_RULE:
        yield f"the rule {matching[0]} comes before {RESERVATIONS_RULE} and takes its file"


def plain_values(node, where=""):
    """The places of values that are not encrypted, or are no text: sops-nix takes only text, and then gives a host nothing."""
    if isinstance(node, dict):
        for key, value in node.items():
            yield from plain_values(value, f"{where}/{key}")
    elif isinstance(node, list):
        for index, value in enumerate(node):
            yield from plain_values(value, f"{where}/{index}")
    elif not sealed(node, "str"):
        yield where


def check_file(path, name, rules, agent):
    text = path.read_text()
    try:
        # A file in sops' binary form is JSON.
        data = (
            json.loads(text, object_pairs_hook=unique)
            if text.lstrip().startswith("{")
            else yaml.load(text, Loader)  # noqa: S506, it is a SafeLoader
        )
    except (ValueError, TypeError, yaml.YAMLError) as error:
        # Without the error's own text, which can quote a value.
        return [f"{name}: cannot be read ({'a key is there twice' if 'twice' in str(error) else type(error).__name__})"]
    if not isinstance(data, dict) or not isinstance(data.get("sops"), dict):
        return [f"{name}: not encrypted with sops"]
    meta = data.pop("sops")
    # Any other form leaves the keys readable, and for the reservations those are the names of the devices: nothing more is
    # said about it, because a message below would name one.
    whole = text.lstrip().startswith("{") and set(data) == {"data"} and isinstance(data["data"], str)
    if path.suffix not in (".yaml", ".json") and not whole:
        return [f"{name}: not in sops' binary form, a JSON object with only `data` and `sops`"]
    errors = [f"{name}: the value at {where} is not encrypted text (quote a number)" for where in plain_values(data)]
    # sops leaves a comment alone that someone writes into an encrypted file.
    comments = re.findall(r"(?:^|(?<=\s))#(.*)$", text, re.M)
    if not all(sealed(comment.strip(), "comment") for comment in comments):
        errors.append(f"{name}: has a comment that is not encrypted")
    errors += [f"{name}: has `{key}` in its metadata" for key in sorted(set(meta) - METADATA)]
    if not sealed(meta.get("mac"), "str"):
        errors.append(f"{name}: has no complete `mac`, so it does not open")
    entries = meta.get("age") if isinstance(meta.get("age"), list) else []
    entries = [entry if isinstance(entry, dict) else {} for entry in entries]
    if any(set(entry) != {"recipient", "enc"} or not AGE_FILE.fullmatch(str(entry["enc"])) for entry in entries):
        errors.append(f"{name}: a recipient has no complete encrypted key")
    recipients = {str(entry.get("recipient")) for entry in entries}
    if any(not key.startswith(HYBRID) for key in recipients):
        errors.append(f"{name}: has a recipient that does not begin with {HYBRID}")
    if agent in recipients and name != RESERVATIONS:
        errors.append(f"{name}: the agent's key opens it, which may open only {RESERVATIONS}")
    rule = next((keys for pattern, keys in rules if pattern.search(name)), None)
    if rule is None:
        errors.append(f"{name}: no rule in .sops.yaml")
    elif recipients != rule:
        errors.append(
            f"{name}: its recipients are not those of its rule ({len(recipients - rule)} too many, {len(rule - recipients)}"
            " missing): run `sops updatekeys` on it, and if one was too many `sops rotate -i` after it"
        )
    return errors


def main(root):
    errors = []
    rules, agent = load_rules(root / ".sops.yaml", errors)
    if not agent and (root / RESERVATIONS).exists():
        errors.append(f".sops.yaml: there is {RESERVATIONS} and no key `agent`")
    files = sorted(p for p in (root / "secrets").rglob("*") if p.is_file())
    for path in files:
        errors += check_file(path, path.relative_to(root).as_posix(), rules, agent)
    for error in errors:
        print(error, file=sys.stderr)
    print(f"{len(files)} sops files, {len(errors)} errors")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1] if len(sys.argv) > 1 else ".")))
