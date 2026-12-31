#!/usr/bin/env python3
"""Keep Kea's reservations in step with NetBox.

Builds kea-dhcp4.conf from kea-base.json (subnets and HA, no reservations) and
the NetBox IP addresses tagged dhcp-reservation, whose comments carry
"MAC <mac>; DHCP server <dhcp-vlanNN>". Each reservation goes into the subnet
whose user-context names that router DHCP server.

It syncs at startup, every SYNC_INTERVAL seconds, and whenever NetBox's
webhook arrives at POST /hook (signed with WEBHOOK_SECRET). A changed config goes
to Kea over its control socket (/run/kea; kea-sync runs as Kea's user) with
config-test and config-set, and is written only once Kea has taken it, so a
restarted Kea reads one that worked. When that fails, the next sync tries
again. At startup, before Kea runs, the config is only written. NetBox unreachable, or an answer that is empty or not complete,
changes nothing. GET /healthz answers 200
once a config exists. One copy serves every host of the pair (nixos/modules/kea,
from home-ops docker/dns-0x/05-kea).
"""
import hashlib
import hmac
import json
import os
import re
import socket
import sys
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BASE = os.environ.get("KEA_BASE", "/script/kea-base.json")
OUT = os.environ.get("KEA_CONFIG", "/config/kea-dhcp4.conf")
HASH = OUT + ".hash"
KEA_SOCKET = os.environ.get("KEA_SOCKET", "/run/kea/kea4-ctrl-socket")
KEA_INTERFACE = os.environ["KEA_INTERFACE"]
KEA_SERVER_NAME = os.environ["KEA_SERVER_NAME"]
LISTEN = os.environ["LISTEN"]
NETBOX_URL = os.environ.get("NETBOX_URL", "https://netbox.greyrock.io")
# NetBox's copy button includes the header word ("Bearer nbt_..."); accept it either way.
NETBOX_TOKEN = re.sub(r"^(Bearer|Token)\s+", "", os.environ["NETBOX_TOKEN"].strip())
SYNC_INTERVAL = int(os.environ.get("SYNC_INTERVAL", "900"))
WEBHOOK_SECRET = os.environ["WEBHOOK_SECRET"].encode()
# Which reservations carry their NetBox name, for the names Kea registers: unset for none, "all", or a list of short
# names with commas.
KEA_HOSTNAMES = os.environ.get("KEA_HOSTNAMES", "")
ZONE = ".internal.greyrock.io"

lock = threading.Lock()


def log(msg):
    print(time.strftime("%Y-%m-%dT%H:%M:%S"), msg, flush=True)


def hostname(dns_name):
    """The short name Kea may use for a reservation, or None."""
    dns_name = dns_name.rstrip(".")
    short = dns_name.removesuffix(ZONE)
    if short in ("", dns_name) or not (KEA_HOSTNAMES == "all" or short in KEA_HOSTNAMES.split(",")):
        return None
    return short


def netbox_reservations():
    auth = "Bearer" if NETBOX_TOKEN.startswith("nbt_") else "Token"  # v2 tokens, else legacy v1
    req = urllib.request.Request(
        f"{NETBOX_URL}/api/ipam/ip-addresses/?tag=dhcp-reservation&limit=1000",
        headers={"Authorization": f"{auth} {NETBOX_TOKEN}", "Accept": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        page = json.load(r)
    rows = page["results"]
    if page["next"] or not rows:
        raise ValueError(f"got {len(rows)} of {page['count']} reservations")
    out = {}
    for r in rows:
        mac = re.search(r"MAC ([0-9A-Fa-f:]{17})", r["comments"])
        server = re.search(r"DHCP server (dhcp-vlan\d+)", r["comments"])
        if not (mac and server):
            raise ValueError(f"cannot parse reservation {r['address']}")
        reservation = {
            "hw-address": mac.group(1).lower(),
            "ip-address": r["address"].split("/")[0],
            "user-context": {"name": r["description"]},
        }
        if name := hostname(r["dns_name"]):
            reservation["hostname"] = name
        out.setdefault(server.group(1), []).append(reservation)
    for res in out.values():
        res.sort(key=lambda h: tuple(int(o) for o in h["ip-address"].split(".")))
    return out


def build():
    with open(BASE) as f:
        cfg = json.load(f)
    d = cfg["Dhcp4"]
    d["interfaces-config"]["interfaces"] = [KEA_INTERFACE]
    for lib in d["hooks-libraries"]:
        for ha in lib.get("parameters", {}).get("high-availability", []):
            ha["this-server-name"] = KEA_SERVER_NAME
    res = netbox_reservations()
    for s in d["subnet4"]:
        s["reservations"] = res.get(s["user-context"]["router-dhcp-server"], [])
    count = sum(len(s["reservations"]) for s in d["subnet4"])
    return cfg, count


def kea(command, arguments=None):
    body = {"command": command}
    if arguments is not None:
        body["arguments"] = arguments
    # Kea's control socket takes one JSON command and answers, then closes.
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(30)
        s.connect(KEA_SOCKET)
        s.sendall(json.dumps(body).encode())
        data = b""
        while True:
            chunk = s.recv(65536)
            if not chunk:
                raise ConnectionError(f"Kea closed the connection before answering {command}")
            data += chunk
            try:
                reply = json.loads(data)
                break
            except ValueError:  # not all of it yet
                continue
    return reply[0] if isinstance(reply, list) else reply


def kea_running():
    """False only when nothing listens; a Kea that does not answer is an error."""
    try:
        kea("version-get")
        return True
    except (FileNotFoundError, ConnectionRefusedError):
        return False


def read(path):
    try:
        with open(path) as f:
            return f.read()
    except FileNotFoundError:
        return None


def write(path, text):
    with open(path + ".tmp", "w") as f:
        f.write(text)
    os.replace(path + ".tmp", path)


def sync(reason):
    with lock:
        try:
            cfg, count = build()
        except Exception as e:  # NetBox unreachable or a bad entry: keep the current config
            log(f"sync ({reason}): NetBox read failed, config unchanged: {e}")
            return False
        try:
            return apply(reason, cfg, count)
        except Exception as e:  # must not end the periodic thread
            log(f"sync ({reason}): not applied, the next sync tries again: {e!r}")
            return False


def apply(reason, cfg, count):
    """Bring Kea and OUT to this config.

    HASH holds Kea's own hash of OUT and exists only while Kea is known to have
    taken it. A sync is done only when OUT is this config and Kea still reports that
    hash, so the next one puts right a change that failed or a Kea that started with
    an older file. While Kea is stopped OUT is always written: it may be the
    correction that lets Kea start.
    """
    text = json.dumps(cfg, indent=2) + "\n"
    current, confirmed = read(OUT), read(HASH)
    if not kea_running():
        if current == text:
            return True
        if confirmed:
            os.remove(HASH)
        write(OUT, text)
        log(f"sync ({reason}): {count} reservations written (Kea not running yet)")
        return True
    if current == text and confirmed and kea("config-hash-get")["arguments"]["hash"] == confirmed:
        return True
    result = kea("config-test", cfg)
    if result.get("result") != 0:
        log(f"sync ({reason}): Kea rejected the new config, not applied: {result.get('text')}")
        return False
    if confirmed:
        os.remove(HASH)
    result = kea("config-set", cfg)
    if result.get("result") != 0:
        log(f"sync ({reason}): config-set failed, the next sync tries again: {result.get('text')}")
        return False
    write(OUT, text)
    write(HASH, result["arguments"]["hash"])
    log(f"sync ({reason}): {count} reservations written; config-set: {result.get('text')}")
    return True


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        ok = self.path == "/healthz" and os.path.exists(OUT)
        self.send_response(200 if ok else 503)
        self.end_headers()

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        want = hmac.new(WEBHOOK_SECRET, body, hashlib.sha512).hexdigest()
        if self.path != "/hook" or not hmac.compare_digest(want, self.headers.get("X-Hook-Signature", "")):
            self.send_response(403)
            self.end_headers()
            return
        self.send_response(202)
        self.end_headers()
        threading.Thread(target=sync, args=("webhook",), daemon=True).start()


def periodic():
    while True:
        time.sleep(SYNC_INTERVAL)
        sync("timer")


def main():
    # The first config has to exist before Kea can start; retry until NetBox answers.
    while not sync("startup") and not os.path.exists(OUT):
        time.sleep(15)
    threading.Thread(target=periodic, daemon=True).start()
    host, port = LISTEN.rsplit(":", 1)
    log(f"listening on {LISTEN}")
    ThreadingHTTPServer((host, int(port)), Handler).serve_forever()


if __name__ == "__main__":
    sys.exit(main())
