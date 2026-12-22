#!/usr/bin/env python3
"""Send one command to Kea DHCPv4's control socket and print the JSON answer.

Runs on a dns host, fed on stdin, so nothing has to be installed there. Fedora (Kea in a container; the kea-sync
container shares the socket): `ssh <host> sudo docker exec -i kea-sync python3 - <command> [arguments-json]
< scripts/kea-command.py`. NixOS (no python3 on the system): `ssh <host> sudo nix shell nixpkgs#python3 -c python3 -
<command> [arguments-json] < scripts/kea-command.py`. docs/servers/README.md (dns-02, Install (step 19)) uses it for
`ha-heartbeat`.
"""
import json
import socket
import sys

if len(sys.argv) < 2:
    sys.exit("usage: kea-command.py <command> [arguments-json]")
request = {"command": sys.argv[1]}
if len(sys.argv) > 2:
    request["arguments"] = json.loads(sys.argv[2])
s = socket.socket(socket.AF_UNIX)
s.connect("/run/kea/kea4-ctrl-socket")
s.sendall(json.dumps(request).encode())
s.shutdown(socket.SHUT_WR)
print(b"".join(iter(lambda: s.recv(4096), b"")).decode())
