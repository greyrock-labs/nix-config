"""Put the static names (nixos/dns-static.nix) into BIND's zones: static-records.py WANTED.json APPLIED.json

BIND owns the file of a zone that takes updates, so the list goes in by DNS update: A records, and PTRs where this server
has the reverse zone. A static name wins over one that Kea has registered. APPLIED.json is what an earlier run wrote; a
name that is gone from the list is removed only if it still has the value written then.
"""

import ipaddress
import json
import os
import pathlib
import subprocess
import sys

ZONE = "internal.greyrock.io"
REVERSE = {
    ipaddress.ip_network("10.1.0.0/16"): "1.10.in-addr.arpa",
    ipaddress.ip_network("10.255.255.0/24"): "255.255.10.in-addr.arpa",
}
TTL = 300
SERVER = ["127.0.0.1", "5301"]
SESSION_KEY = "/run/named/session.key"


def reverse_zone(address):
    return next((zone for net, zone in REVERSE.items() if ipaddress.ip_address(address) in net), None)


def reverse_name(address):
    return ipaddress.ip_address(address).reverse_pointer


def plan(wanted, applied, live):
    """nsupdate's lines, by zone. `live` holds the A, PTR and DHCID records there are, by name and type."""
    lines = {}

    def add(zone, *new):
        lines.setdefault(zone, []).extend(new)

    # First what goes, then what comes, so that a removal never hits a record written in the same update.
    for name, address in applied.items():
        fqdn, zone = f"{name}.{ZONE}", reverse_zone(address)
        if name not in wanted and address in live.get((fqdn, "A"), ()):
            add(ZONE, f"update delete {fqdn}. A {address}")
        if wanted.get(name) != address and zone and fqdn in live.get((reverse_name(address), "PTR"), ()):
            add(zone, f"update delete {reverse_name(address)}. PTR {fqdn}.")

    def replace(zone, name, kind, value):
        add(zone, f"update delete {name}. {kind}", f"update delete {name}. DHCID", f"update add {name}. {TTL} {kind} {value}")

    # A DHCID says that Kea holds the name: it would delete a right record too when the lease ends.
    def right(name, kind, value):
        return live.get((name, kind), set()) == {value} and not live.get((name, "DHCID"))

    for name, address in wanted.items():
        fqdn, zone = f"{name}.{ZONE}", reverse_zone(address)
        if not right(fqdn, "A", address):
            replace(ZONE, fqdn, "A", address)
        if zone and not right(reverse_name(address), "PTR", fqdn):
            replace(zone, reverse_name(address), "PTR", f"{fqdn}.")
    return lines


def lookup(keys):
    """The live records for (name, type) pairs."""
    found = {key: set() for key in keys}
    for name, kind in keys:
        dig = ["dig", f"@{SERVER[0]}", "-p", SERVER[1], "+norecurse", "+noall", "+comments", "+answer", f"{name}.", kind]
        out = subprocess.run(dig, check=True, capture_output=True, text=True).stdout
        if "status: NOERROR" not in out and "status: NXDOMAIN" not in out:
            raise RuntimeError(f"no answer for {name} {kind}: {out.strip()}")
        for line in out.splitlines():
            if line and not line.startswith(";"):
                _, _, _, record, *value = line.split()
                if record == kind:
                    found[name, kind].add("".join(value).rstrip("."))
    return found


def send(zone, lines):
    """One DNS update; it has one zone, and either all of it happens or nothing."""
    text = "\n".join([f"server {' '.join(SERVER)}", f"zone {zone}.", *lines, "send", ""])
    done = subprocess.run(["nsupdate", "-k", SESSION_KEY], input=text, capture_output=True, text=True)
    if done.returncode:
        raise RuntimeError(f"{zone}: {done.stderr.strip()}")


def main(wanted_file, applied_file):
    wanted = json.loads(pathlib.Path(wanted_file).read_text())
    applied_file = pathlib.Path(applied_file)
    applied = json.loads(applied_file.read_text()) if applied_file.exists() else {}

    keys = set()
    for name, address in [*wanted.items(), *applied.items()]:
        keys |= {(f"{name}.{ZONE}", kind) for kind in ("A", "DHCID")}
        if reverse_zone(address):
            keys |= {(reverse_name(address), kind) for kind in ("PTR", "DHCID")}

    failed = False
    for zone, lines in plan(wanted, applied, lookup(sorted(keys))).items():
        try:
            send(zone, lines)
            print(f"{zone}: {len(lines)} changes")
        except RuntimeError as error:
            print(error, file=sys.stderr)
            failed = True
    if failed:
        # What went through is live, so the next run plans only the rest.
        sys.exit(1)
    new = applied_file.with_suffix(".tmp")
    new.write_text(json.dumps(wanted, indent=1))
    os.replace(new, applied_file)


if __name__ == "__main__":
    main(*sys.argv[1:])
