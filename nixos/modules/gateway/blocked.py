"""The addresses the router blocks: Spamhaus DROP for every network, and some countries for the cluster.

`restore` loads the last good lists from the disk, at boot; `update` fetches them. A list that is broken, empty or covers what the
house needs is refused, and the last good one stays. The nftables table is this program's alone and replaced in one transaction.
The checks are those of zariel's spamhaus-drop.py.
"""

import http.client
import ipaddress
import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

STATE = Path(os.environ["STATE_DIRECTORY"])
SPAMHAUS = os.environ["SPAMHAUS_URL"]
COUNTRY = os.environ["COUNTRY_URL"]
COUNTRIES = os.environ["COUNTRIES"].split()
CLUSTER = os.environ["CLUSTER"].split()
WAN = os.environ["WAN"]
NEEDED = [
    ipaddress.ip_network(n)
    for n in (
        *("1.1.1.1/32", "9.9.9.9/32", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10"),
        *("127.0.0.0/8", "169.254.0.0/16", "224.0.0.0/4", "::1/128", "fc00::/7", "fe80::/10", "ff00::/8"),
        *os.environ.get("NEEDED", "").split(),
    )
]
SHORTEST = {4: 8, 6: 16}
MAX_ENTRIES = 50000
MAX_BYTES = 8 * 1024 * 1024


def checked(entries, version):
    if not 0 < len(entries) <= MAX_ENTRIES:
        raise ValueError(f"{len(entries)} entries")
    for entry in entries:
        network = ipaddress.ip_network(entry)
        if network.version != version or network.prefixlen < SHORTEST[version]:
            raise ValueError(f"{network} is no such network")
        if any(network.overlaps(n) for n in NEEDED if n.version == version):
            raise ValueError(f"{network} covers what the house needs")
    return entries


def spamhaus(text, version):
    records = [json.loads(line) for line in text.splitlines() if line.strip()]
    if not records or not all(isinstance(r, dict) for r in records):
        raise ValueError("no such list")
    if records[-1].get("type") != "metadata" or records[-1].get("records") != len(records) - 1:
        raise ValueError("the list is not complete")
    return checked([r["cidr"] for r in records[:-1]], version)


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "blocklist-update"})
    with urllib.request.urlopen(request, timeout=30) as response:
        data = response.read(MAX_BYTES + 1)
        length = response.headers.get("Content-Length")
    if len(data) > MAX_BYTES:
        raise ValueError("too long")
    # read() with a limit says nothing when the connection ends early.
    if length is not None and len(data) != int(length):
        raise ValueError(f"{len(data)} of {length} bytes")
    return data.decode()


def still_fine(lists):
    """The stored lists without what the house has come to need since, such as a tunnel's new address."""
    return {
        name: [e for e in entries if not any(n.overlaps(ipaddress.ip_network(e)) for n in NEEDED if n.version == version(e))]
        for name, entries in lists.items()
    }


def version(entry):
    return 6 if ":" in entry else 4


def rules(lists):
    def elements(names):
        entries = [e for name in names for e in lists.get(name, [])]
        return f"elements = {{ {', '.join(entries)} }}" if entries else ""

    cluster = ", ".join(CLUSTER)
    return f"""
table inet blocked
delete table inet blocked
table inet blocked {{
  set drop4 {{ type ipv4_addr; flags interval; auto-merge; {elements(["spamhaus4"])} }}
  set drop6 {{ type ipv6_addr; flags interval; auto-merge; {elements(["spamhaus6"])} }}
  set countries4 {{ type ipv4_addr; flags interval; auto-merge; {elements(COUNTRIES)} }}
  chain from_internet {{
    ip saddr @drop4 counter drop
    ip6 saddr @drop6 counter drop
    ip saddr @countries4 ip daddr {{ {cluster} }} counter drop
  }}
  chain to_internet {{
    ip daddr @drop4 counter drop
    ip6 daddr @drop6 counter drop
    ip daddr @countries4 ip saddr {{ {cluster} }} counter drop
  }}
  chain input {{
    type filter hook input priority -10; policy accept;
    iifname "{WAN}" jump from_internet
  }}
  chain forward {{
    type filter hook forward priority -10; policy accept;
    iifname "{WAN}" jump from_internet
    oifname "{WAN}" jump to_internet
  }}
  chain output {{
    type filter hook output priority -10; policy accept;
    oifname "{WAN}" jump to_internet
  }}
}}
"""


def main():
    cache = STATE / "lists.json"
    try:
        lists = still_fine(json.loads(cache.read_text()))
    except (FileNotFoundError, ValueError):
        lists = {}
    failed = False
    last = STATE / "last-fetch"
    if sys.argv[1] == "update":
        if last.exists():
            spacing = int(os.environ["REFRESH" if last.read_text() == "good" else "RETRY"])
            if 0 <= time.time() - last.stat().st_mtime < spacing:
                print("fetched a short time ago")
                return
        last.write_text("tried")
        sources = {f"spamhaus{v}": (f"{SPAMHAUS}/drop_v{v}.json", lambda t, v=v: spamhaus(t, v)) for v in (4, 6)}
        for country in COUNTRIES:
            sources[country] = (f"{COUNTRY}/{country}.zone", lambda t: checked(t.split(), 4))
        for name, (url, read) in sources.items():
            try:
                lists[name] = read(fetch(url))
                print(f"{name}: {len(lists[name])} networks")
            except (OSError, http.client.HTTPException, ValueError, KeyError, TypeError) as error:
                failed = True
                print(f"{name}: {type(error).__name__} {error}; the last list stays", file=sys.stderr)
    subprocess.run(["nft", "-f", "-"], input=rules(lists), text=True, check=True)
    new = cache.with_suffix(".new")
    with open(new, "w") as f:
        json.dump(lists, f)
        f.flush()
        os.fsync(f.fileno())
    new.replace(cache)
    if sys.argv[1] == "update" and not failed:
        last.write_text("good")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
