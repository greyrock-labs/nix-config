#!/usr/bin/env python3
"""Compare the leases of two Kea servers: compare-kea-leases.py A.json B.json

Both files are a server's answer to lease4-get-all (scripts/kea-command.py). It prints how many leases each has and the
addresses that are missing on one side or differ, never a MAC or a name, and exits with 1 if there are any. A lease renewed
between the two reads differs once: read again and see whether it still does.
"""

import ipaddress
import json
import sys

FIELDS = ("hw-address", "client-id", "subnet-id", "hostname", "state")


def leases(file):
    with open(file) as f:
        answer = json.load(f)
    answer = answer[0] if isinstance(answer, list) else answer
    # 3 is "none found".
    if answer.get("result") not in (0, 3):
        print(f"{file} is an error, not a list of leases: {answer.get('text')}", file=sys.stderr)
        sys.exit(2)
    found = answer.get("arguments", {}).get("leases", [] if answer["result"] == 3 else None)
    if not isinstance(found, list):
        print(f"{file} is no answer to lease4-get-all: it has no leases", file=sys.stderr)
        sys.exit(2)
    return {
        lease["ip-address"]: [lease.get(field) or "" for field in FIELDS] + [lease["cltt"] + lease["valid-lft"]]
        for lease in found
    }


a, b = (leases(file) for file in sys.argv[1:3])
found = {
    "only in the first": a.keys() - b.keys(),
    "only in the second": b.keys() - a.keys(),
    "different": {address for address in a.keys() & b.keys() if a[address] != b[address]},
}
print(f"{len(a)} and {len(b)} leases; " + ", ".join(f"{what} {len(which)}" for what, which in found.items()))
for what, which in found.items():
    for address in sorted(which, key=ipaddress.ip_address):
        print(f"{what}: {address}")
sys.exit(any(found.values()))
