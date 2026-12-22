#!/usr/bin/env python3
"""Ask one DNS server for a name's A record and print the response code and answer count.

For hosts without dig (the Fedora dns hosts): `ssh <host> python3 - <name> <server> < scripts/dns-query.py`.
docs/servers/README.md (resolver-02, Install (step 13)) uses it to check that home resolves through a resolver.
"""
import socket
import struct
import sys

name, server = sys.argv[1], sys.argv[2]
query = (
    b"\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00"
    + b"".join(bytes([len(label)]) + label.encode() for label in name.split("."))
    + b"\x00\x00\x01\x00\x01"
)
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.settimeout(3)
sock.sendto(query, (server, 53))
reply = sock.recv(1500)
print(server, name, "rcode", reply[3] & 15, "answers", struct.unpack(">H", reply[6:8])[0])
