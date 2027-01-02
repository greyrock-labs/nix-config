#!/usr/bin/env python3
"""Give Kea its configuration: the base from the Nix store, with the reservations of the sops file.

The router's Kea starts from OUT, the last configuration it took, and never waits for this service. Here the wanted one is
put together and checked with `kea-dhcp4 -T`; then the running Kea takes it (config-set), and only then is it written to OUT.
`-T` loads the hooks too, and opens no socket and no lease file, so a configuration can still pass it and be refused. Kea can then
serve nobody, while it still names its old configuration (DHCP4_CONFIG_UNRECOVERABLE_ERROR), so it is given OUT again. OUT stays as it was, and the
metric kea_config_applied is 0. It looks again every INTERVAL seconds, so a Kea that was started with an older
file gets the wanted one. Nothing printed names a device.
"""

import json
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

BASE, RESERVATIONS, OUT, METRIC, KEA = (
    Path(os.environ[name]) for name in ("BASE", "RESERVATIONS", "OUT", "METRIC", "KEA")
)
# Kea's own hash of OUT, there only while Kea is known to have taken it.
HASH = OUT.with_suffix(".hash")
SOCKET = os.environ.get("SOCKET", "/run/kea/kea4-ctrl-socket")
# Which reserved devices Kea gives their name, as JSON: "all", or a list of names. A device can be called `all` too.
HOSTNAMES = json.loads(os.environ.get("HOSTNAMES", "[]"))
INTERVAL = int(os.environ.get("INTERVAL", "30"))


# Kea has its last configuration again, so this one is not sent a second time.
NOT_ACCEPTED = "Kea does not accept it"
# What `kea` raises when Kea gives no answer, or half of one.
LOST = (OSError, ValueError, LookupError, TypeError)


class Refused(Exception):
    """The wanted configuration cannot be used. `running` is the hash of the one that Kea has again, when it was Kea that refused."""

    def __init__(self, message, running=None):
        super().__init__(message)
        self.running = running


def log(message):
    print(message, flush=True)


def unique(pairs):
    """A mapping, or ValueError for a key that is there twice: Python keeps the last one, and the other devices would be gone."""
    if len({key for key, _ in pairs}) != len(pairs):
        raise ValueError("a key is there twice")
    return dict(pairs)


def build():
    """The wanted configuration as text, and what to say about its reservations, without naming one."""
    config = json.loads(BASE.read_text())
    networks = {str(subnet["id"]): subnet for subnet in config["Dhcp4"]["subnet4"]}
    count, without = 0, set() if HOSTNAMES == "all" else set(HOSTNAMES)
    try:
        wanted = json.loads(RESERVATIONS.read_text(), object_pairs_hook=unique)
        for network, devices in wanted.items():
            subnet = networks[network]
            named = subnet.get("ddns-send-updates", False)
            subnet["reservations"] = []
            for name, device in sorted(devices.items()):
                entry = {"hw-address": device["mac"], "ip-address": device["address"], "user-context": {"name": name}}
                if named and (HOSTNAMES == "all" or name in HOSTNAMES):
                    entry["hostname"] = name
                    without.discard(name)
                if device.get("dns"):
                    entry["option-data"] = [{"name": "domain-name-servers", "data": ", ".join(device["dns"])}]
                subnet["reservations"].append(entry)
                count += 1
    except (ValueError, KeyError, TypeError, AttributeError) as error:
        # Without the error's text, which can quote an entry.
        raise Refused(f"the reservations cannot be read ({type(error).__name__})") from None
    if not count:
        raise Refused("there is no reservation in the file")
    return json.dumps(config, indent=1, sort_keys=True) + "\n", f"{count} reservations" + (f"; {len(without)} of the `hostnames` have none" if without else "")


def kea(command, arguments=None):
    """Kea's answer on its control socket; None when nothing listens there."""
    body = {"command": command} | ({"arguments": arguments} if arguments is not None else {})
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(60)
        try:
            s.connect(SOCKET)
        except (FileNotFoundError, ConnectionRefusedError):
            return None
        s.sendall(json.dumps(body).encode())
        s.shutdown(socket.SHUT_WR)
        reply = json.loads(b"".join(iter(lambda: s.recv(65536), b"")))
    return reply[0] if isinstance(reply, list) else reply


def good(path):
    """Whether `kea-dhcp4 -T` accepts the file. Its remarks can quote a reservation, so they are not shown."""
    return subprocess.run([KEA, "-T", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def write(path, text):
    new = path.with_suffix(".new")
    with open(new, "w") as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())
    os.replace(new, path)
    # The new name too, or a power cut could bring the old file back, or none.
    directory = os.open(path.parent, os.O_RDONLY)
    try:
        os.fsync(directory)
    finally:
        os.close(directory)


def read(path):
    try:
        return path.read_text()
    except FileNotFoundError:
        return None


def running_hash():
    answer = kea("config-hash-get")
    return answer and answer["arguments"]["hash"]


def set_config(text):
    """Kea's hash of this configuration once it uses it; None when it refused it."""
    answer = kea("config-set", json.loads(text))
    if not answer or answer["result"] != 0:
        return None
    return answer["arguments"]["hash"]


def restore(text):
    """Kea's hash of its last configuration once it has it again, or None. Twelve tries: a minute, enough for it to
    start again, or longer when it hangs."""
    for _ in range(12):
        try:
            if restored := set_config(text):
                return restored
        except LOST:
            pass
        time.sleep(5)
    return None


def apply(text, what):
    """Make Kea use this configuration. False when Kea does not run, which is tried again soon."""
    current, confirmed = read(OUT), read(HASH)
    running = running_hash()
    if running and current == text and confirmed == running:
        return True
    candidate = OUT.with_suffix(".candidate")
    write(candidate, text)
    try:
        if not good(candidate):
            raise Refused("kea-dhcp4 -T does not accept it")
    finally:
        candidate.unlink(missing_ok=True)
    if not running:
        # Kea starts by itself from OUT. Only a first start has nothing there, or a file that this Kea cannot start with.
        if current is None or (current != text and not good(OUT)):
            write(OUT, text)
            log(f"written for Kea's start, {what}")
        return False
    HASH.unlink(missing_ok=True)
    try:
        accepted = set_config(text)
    except LOST as error:
        # It may have taken it, or answer no client. Not known, so it counts as refused: the clients come first.
        log(f"no answer from Kea: {type(error).__name__}")
        accepted = None
    if not accepted:
        # Always, whatever Kea's hash says: after a hook that did not load the hash is the old one, and Kea answers no client.
        try:
            metric(False)
        except OSError as error:
            log(f"the metric cannot be written: {type(error).__name__}")
        restored = current and restore(current)
        if not restored:
            raise Refused("Kea does not accept it, nor its last configuration again")
        write(HASH, restored)
        if current == text:
            # It was the wanted one that it took now: only the first answer was lost.
            log(f"Kea uses it, {what}")
            return True
        raise Refused(NOT_ACCEPTED, restored)
    write(OUT, text)
    write(HASH, accepted)
    log(f"Kea uses it, {what}")
    return True


def metric(applied):
    new = METRIC.with_suffix(".tmp")
    new.write_text(
        "# HELP kea_config_applied Whether Kea is known to use the wanted configuration and reservations (1) or not (0).\n"
        "# TYPE kea_config_applied gauge\n"
        f"kea_config_applied {int(applied)}\n"
    )
    new.chmod(0o644)
    os.replace(new, METRIC)


def main():
    said = refused = None
    while True:
        applied = False
        try:
            text, what = build()
            # A refused one is not sent every time: Kea stops answering clients while it looks at it.
            if refused is None or refused != (text, running_hash()):
                applied = apply(text, what)
                said = refused = None
        except Refused as error:
            if str(error) != said:
                log(f"refused, the last configuration stays: {error}")
            said = str(error)
            if error.running:
                refused = (text, error.running)
        except LOST as error:
            log(f"not applied, tried again: {type(error).__name__}")
        metric(applied)
        time.sleep(INTERVAL if applied or said else 5)


if __name__ == "__main__":
    if sys.argv[1:] == ["stopped"]:
        # Nothing looks any more, or it never started: the last 1 must not stay.
        metric(False)
    else:
        main()
