"""The devices of the test `gateway`: `serve <name>` answers on a set of ports with its name and who asked, `probe` asks.

`probe` reads [[address, protocol, port], ...] as JSON from standard input and writes, for each, the answer, "refused" or
"silent".
"""

import json
import socket
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

TCP = [22, 53, 80, 443, 853, 1234, 8080, 8443]
UDP = [53, 123, 853, 1234]


def family(address):
    return socket.AF_INET6 if ":" in address else socket.AF_INET


def serve(name):
    def tcp(sock):
        while True:
            conn, peer = sock.accept()
            with conn:
                conn.sendall(f"{name} {peer[0]}".encode())

    def udp(sock):
        while True:
            _, peer = sock.recvfrom(100)
            sock.sendto(f"{name} {peer[0]}".encode(), peer)

    threads = []
    for kind, ports, loop in ((socket.SOCK_STREAM, TCP, tcp), (socket.SOCK_DGRAM, UDP, udp)):
        for port in ports:
            for fam, everywhere in ((socket.AF_INET, "0.0.0.0"), (socket.AF_INET6, "::")):
                sock = socket.socket(fam, kind)
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                if fam == socket.AF_INET6:
                    sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
                elif kind == socket.SOCK_DGRAM:
                    # Answer from the address that was asked, as a server on several addresses has to.
                    sock.setsockopt(socket.IPPROTO_IP, socket.IP_PKTINFO, 1)
                sock.bind((everywhere, port))
                if kind == socket.SOCK_STREAM:
                    sock.listen(64)
                    threads.append(threading.Thread(target=loop, args=(sock,)))
                elif fam == socket.AF_INET:
                    threads.append(threading.Thread(target=udp4, args=(sock, name)))
                else:
                    threads.append(threading.Thread(target=loop, args=(sock,)))
    for thread in threads:
        thread.start()


def udp4(sock, name):
    while True:
        _, control, _, peer = sock.recvmsg(100, 100)
        asked = next(data[8:12] for level, kind, data in control if kind == socket.IP_PKTINFO)
        info = bytes(4) + asked + bytes(4)
        sock.sendmsg(
            [f"{name} {peer[0]}".encode()], [(socket.IPPROTO_IP, socket.IP_PKTINFO, info)], 0, peer
        )


def ask(question):
    address, protocol, port = question
    kind = socket.SOCK_STREAM if protocol == "tcp" else socket.SOCK_DGRAM
    for attempt in range(2):
        with socket.socket(family(address), kind) as sock:
            sock.settimeout(1.5)
            try:
                sock.connect((address, port))
                if protocol == "udp":
                    sock.send(b"?")
                return sock.recv(100).decode(errors="replace").strip() or "empty"
            except TimeoutError:
                continue
            except ConnectionRefusedError:
                return "refused"
            except OSError as error:
                return f"error {error.errno}"
    return "silent"


if sys.argv[1] == "serve":
    serve(sys.argv[2])
else:
    questions = json.load(sys.stdin)
    with ThreadPoolExecutor(256) as pool:
        print(json.dumps(list(pool.map(ask, questions))))
