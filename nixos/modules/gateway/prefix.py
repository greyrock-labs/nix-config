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


def delegated(status):
    """The provider's prefix, and until when it is valid and preferred (CLOCK_BOOTTIME, seconds), or None. `status` is
    `networkctl --json` of the WAN. While the provider changes the prefix there are two, and the old one is not preferred."""
    found = []
    for entry in (status.get("DHCPv6Client") or {}).get("Prefixes") or []:
        network = ipaddress.ip_network((bytes(entry["Prefix"]), entry["PrefixLength"]))
        valid, preferred = (entry[f"{kind}LifetimeUSec"] // 1_000_000 for kind in ("Valid", "Preferred"))
        if network.prefixlen <= 59 and valid > now() + MARGIN:
            found.append((preferred > now(), valid, preferred, network))
    if not found:
        return None
    _, valid, preferred, network = max(found, key=lambda f: f[:3])
    return network, valid, preferred


def now():
    return int(time.clock_gettime(time.CLOCK_BOOTTIME))


def part(network):
    """The first /59 of it, which holds the /64s `a` and `14`."""
    return next(network.subnets(new_prefix=59)) if network.prefixlen < 59 else network


def kea(prefix, valid=0, preferred=0):
    """Kea's configuration: one prefix, for the switch alone, or none at all."""
    subnet = {
        "id": 4090,
        "subnet": LINK_SUBNET,
        "interface": TRANSIT,
        "reservations": [],
    }
    lifetime = preferred_lifetime = LIFETIME
    if prefix is not None:
        lifetime = max(60, min(LIFETIME, valid - now() - 60))
        preferred_lifetime = max(0, min(lifetime, preferred - now()))
        subnet["reservations"] = [{"duid": DUID, "prefixes": [str(prefix)]}]
    return {
        "Dhcp6": {
            "interfaces-config": {"interfaces": [TRANSIT], "service-sockets-max-retries": 1000000},
            "lease-database": {"type": "memfile", "persist": False},
            "valid-lifetime": lifetime,
            "preferred-lifetime": preferred_lifetime,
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


class Delegation:
    def __init__(self):
        # Whether Kea still has to take the file; after a start nobody knows.
        self.due = True
        self.last = None

    def find(self):
        """As `delegated`. When networkd does not answer or the WAN is gone, the last answer stands until it runs out."""
        try:
            status = json.loads(run("networkctl", "--json=short", "status", WAN))
            # Just after a start networkd has no lease yet, which says nothing about the prefix.
            if "DHCPv6Client" in status:
                self.last = delegated(status)
        except (subprocess.CalledProcessError, OSError, KeyError, ValueError) as error:
            print("no answer about the WAN:", type(error).__name__, file=sys.stderr, flush=True)
        if self.last and self.last[1] <= now() + MARGIN:
            self.last = None
        return self.last

    def step(self):
        found = self.find()
        prefix = part(found[0]) if found else None
        # Kea first: it has to stop promising a prefix even when the route cannot be changed.
        if write(kea(prefix, *found[1:]) if found else kea(None)):
            # Never the prefix itself: it is the house's address on the internet.
            print("office-crs309's prefix:", "set" if prefix else "none", flush=True)
            self.due = True
        try:
            if self.due:
                run("systemctl", "restart", "--no-block", "gateway-prefix-server.service")
                self.due = False
        finally:
            set_route(prefix)


def main():
    delegation = Delegation()
    while True:
        try:
            delegation.step()
        except (subprocess.CalledProcessError, OSError, KeyError, ValueError) as error:
            print("failed:", type(error).__name__, getattr(error, "stderr", ""), file=sys.stderr, flush=True)
        time.sleep(int(os.environ.get("INTERVAL", "30")))


if __name__ == "__main__":
    main()
