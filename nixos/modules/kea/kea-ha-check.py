"""Exit with 0 when Kea's failover pair is healthy: this server and its peer in hot-standby, and in touch."""

import json
import socket
import sys

s = socket.socket(socket.AF_UNIX)
s.settimeout(10)
s.connect("/run/kea/kea4-ctrl-socket")
s.sendall(b'{"command": "status-get"}')
s.shutdown(socket.SHUT_WR)
answer = json.loads(b"".join(iter(lambda: s.recv(4096), b"")))
servers = answer["arguments"]["high-availability"][0]["ha-servers"]
local, remote = servers["local"], servers["remote"]
print(f"kea: local {local['state']}, peer {remote['last-state']}, in touch {remote['in-touch']}")
sys.exit(not (local["state"] == remote["last-state"] == "hot-standby" and remote["in-touch"]))
