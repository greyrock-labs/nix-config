"""Hand office-crs309 its /59 of the provider's prefix (docs/servers/gateway.md, "IPv6").

systemd-networkd has the prefix; Kea's DHCPv6 server gives the switch its part. This writes Kea's configuration whenever the
prefix changes and keeps the route to the /59 by way of the switch. Without a prefix that is good for some minutes more, Kea
gets a configuration that hands out none, and the route goes.
"""

import ipaddress
import json
import os
import subprocess
import sys
import time

WAN = os.environ["WAN"]
TRANSIT = os.environ["TRANSIT"]
SWITCH = os.environ["SWITCH_ADDRESS"]
DUID = os.environ["SWITCH_DUID"]
LINK_SUBNET = os.environ["LINK_SUBNET"]
CONFIG = os.environ.get("CONFIG", "/run/gateway-prefix/kea-dhcp6.json")
LIFETIME = 300
# Less left than this, and nothing new is promised: the lease itself and a minute.
MARGIN = 120
PROTOCOL = "251"


def delegated(status, now_usec):
    """The provider's prefix and the seconds it is valid for, or None. `status` is `networkctl --json` of the WAN."""
    best = None
    for entry in (status.get("DHCPv6Client") or {}).get("Prefixes") or []:
        network = ipaddress.ip_network((bytes(entry["Prefix"]), entry["PrefixLength"]))
        left = (entry["ValidLifetimeUSec"] - now_usec) // 1_000_000
        if network.prefixlen <= 59 and left > MARGIN and (best is None or left > best[1]):
            best = (network, left)
    return best


def part(network):
    """The first /59 of it, which holds the /64s `a` and `14`."""
    return next(network.subnets(new_prefix=59)) if network.prefixlen < 59 else network


def kea(prefix, left):
    """Kea's configuration: one prefix, for the switch alone, or none at all."""
    subnet = {
        "id": 4090,
        "subnet": LINK_SUBNET,
        "interface": TRANSIT,
        "reservations": [],
    }
    lifetime = LIFETIME
    if prefix is not None:
        lifetime = max(60, min(LIFETIME, left - 60))
        subnet["reservations"] = [{"duid": DUID, "prefixes": [str(prefix)]}]
    return {
        "Dhcp6": {
            "interfaces-config": {"interfaces": [TRANSIT], "service-sockets-max-retries": 1000000},
            "lease-database": {"type": "memfile", "persist": False},
            "valid-lifetime": lifetime,
            "preferred-lifetime": lifetime,
            "renew-timer": lifetime // 2,
            "rebind-timer": lifetime * 4 // 5,
            "subnet6": [subnet],
            "loggers": [{"name": "kea-dhcp6", "severity": "INFO", "output-options": [{"output": "stdout"}]}],
        }
    }


def run(*command):
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout


def routes():
    return {r["dst"] for r in json.loads(run("ip", "-j", "-6", "route", "show", "proto", PROTOCOL) or "[]")}


def set_route(prefix):
    wanted = {str(prefix)} if prefix else set()
    for old in routes() - wanted:
        run("ip", "-6", "route", "del", old, "proto", PROTOCOL)
    for new in wanted:
        run("ip", "-6", "route", "replace", new, "via", SWITCH, "dev", TRANSIT, "proto", PROTOCOL)


def write(config):
    """Write it if it says something else than the last one. True when it does."""
    text = json.dumps(config, indent=1, sort_keys=True)
    try:
        with open(CONFIG) as f:
            if f.read() == text:
                return False
    except FileNotFoundError:
        pass
    with open(CONFIG + ".new", "w") as f:
        f.write(text)
    os.replace(CONFIG + ".new", CONFIG)
    return True


def step(due):
    """One round. `due` is whether Kea still has to take the file; the answer is the same for the next round."""
    status = json.loads(run("networkctl", "--json=short", "status", WAN))
    found = delegated(status, time.clock_gettime_ns(time.CLOCK_BOOTTIME) // 1000)
    prefix, left = (part(found[0]), found[1]) if found else (None, 0)
    set_route(prefix)
    if write(kea(prefix, left)):
        # Never the prefix itself: it is the house's address on the internet.
        print("office-crs309's prefix:", "set" if prefix else "none", flush=True)
        due = True
    if due:
        try:
            run("systemctl", "restart", "--no-block", "gateway-prefix-server.service")
        except subprocess.CalledProcessError as error:
            print("Kea did not restart:", error.stderr, file=sys.stderr, flush=True)
            return True
    return False


def main():
    due = True
    while True:
        try:
            due = step(due)
        except (subprocess.CalledProcessError, OSError, KeyError, ValueError) as error:
            print("failed:", type(error).__name__, getattr(error, "stderr", ""), file=sys.stderr, flush=True)
        time.sleep(int(os.environ.get("INTERVAL", "30")))


if __name__ == "__main__":
    main()
