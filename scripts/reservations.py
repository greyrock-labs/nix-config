#!/usr/bin/env python3
"""Read and change the DHCP reservations in secrets/gateway/reservations (docs/servers/dns-redesign.md, "Reservations").

The repository is public, so sops encrypts the whole file (`binary`). The plain text goes through pipes only, never to a disk,
and the tool prints only what was asked for: a message about an entry that the caller did not name says how many, not which.
Plain text: {"<subnet id of kea-base.json>": {"<name>": {"mac": ..., "address": ..., "dns": [...]}}}, `dns` only where needed.

Every command but `from-netbox` into a new file opens the file, so sops needs a key: SOPS_AGE_KEY or SOPS_AGE_KEY_FILE.
`from-netbox` reads NETBOX_TOKEN, and NETBOX_URL if it is set. Needs `sops` in the PATH.
Exit code: 0 done, 1 NetBox differs from the file (`from-netbox --compare`), 2 refused or failed.
"""

import argparse
import copy
import fcntl
import http.client
import ipaddress
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request
from pathlib import Path

FILE = "secrets/gateway/reservations"
BASE = "nixos/modules/kea/kea-base.json"
ZONE = ".internal.greyrock.io"
# The networks whose devices get a name in ZONE, so a name may be in only one of them.
NAMED = {"10", "20", "50", "60", "99"}
LABEL = re.compile(r"[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?")
MAC = re.compile(r"[0-9a-f]{2}(:[0-9a-f]{2}){5}")
BINARY = ["--input-type", "binary", "--output-type", "binary"]


class Failed(Exception):
    """One message per line for the caller."""


# The repository: networks, static names


class Network:
    def __init__(self, subnet):
        self.id = str(subnet["id"])
        self.range = ipaddress.IPv4Network(subnet["subnet"])
        self.server = subnet["user-context"]["router-dhcp-server"]
        routers = [o["data"] for o in subnet.get("option-data", []) if o.get("name") == "routers"]
        self.reserved = {self.range.network_address, self.range.broadcast_address}
        self.reserved |= {ipaddress.IPv4Address(a.strip()) for data in routers for a in data.split(",")}


def load_networks(root):
    base = json.loads((root / BASE).read_text())
    return {n.id: n for n in map(Network, base["Dhcp4"]["subnet4"])}


def load_static(root):
    """{name: address} of nixos/dns-static.nix, and Kea's own addresses on the old pair under what no device can be called."""
    hosts = (root / "nixos/addresses.nix").read_text()
    static = {}
    for name, value in re.findall(r'^\s*"?([a-z0-9-]+)"?\s*=\s*([^{;]+);', (root / "nixos/dns-static.nix").read_text(), re.M):
        if text := re.fullmatch(r'"([0-9.]+)"', value):
            static[name] = text.group(1)
            continue
        # `name = "…";`, `name.address = "…";` or `name = { … address = "…"; … }`. lint.nix compares the result with Nix's own.
        host = re.fullmatch(r"addresses\.([a-zA-Z0-9-]+)(\.address)?", value)
        form = r'(?:\.address\s*=\s*|\s*=\s*\{[^{}]*?\baddress\s*=\s*)' if host and host.group(2) else r"\s*=\s*"
        found = host and re.search(rf'^\s*{host.group(1)}{form}"([0-9.]+)";', hosts, re.M)
        if not found:
            raise Failed(f"the address of {name} in nixos/dns-static.nix cannot be read")
        static[name] = found.group(1)
    if not static:
        raise Failed("no names found in nixos/dns-static.nix")
    return static | {f"Kea {address}": address for address in re.findall(r'^\s*kea = "([0-9.]+)";', hosts, re.M)}


# sops


def run_sops(root, arguments, data, keys=()):
    # Without the other SOPS_ variables: SOPS_AGE_RECIPIENTS, for one, would take the place of the rule in .sops.yaml.
    env = {k: v for k, v in os.environ.items() if k in keys or not k.startswith(("SOPS_", "NETBOX_"))}
    if env.get("SOPS_AGE_KEY_FILE"):
        # sops runs in the repository, and the caller may be elsewhere.
        env["SOPS_AGE_KEY_FILE"] = os.path.abspath(env["SOPS_AGE_KEY_FILE"])
    try:
        done = subprocess.run(
            ["sops", "--config", str(root / ".sops.yaml"), *arguments], input=data, capture_output=True, cwd=root, env=env
        )
    except FileNotFoundError:
        raise Failed("sops is not in the PATH: nix shell nixpkgs#sops") from None
    if done.returncode:
        # A hybrid key is 2000 characters long, and a secret one must not be shown.
        error = re.sub(r"(age1|AGE-)[0-9A-Za-z-]{20,}", r"\1…", done.stderr.decode(errors="replace")).strip()
        raise Failed(f"sops {arguments[0]} failed:\n{error}")
    return done.stdout


def decrypt(root):
    """The plain text of the file."""
    path = root / FILE
    if not path.exists():
        raise Failed(f"there is no {FILE} yet: `from-netbox` makes it")
    keys = ("SOPS_AGE_KEY", "SOPS_AGE_KEY_FILE")
    if not any(os.environ.get(key) for key in keys):
        raise Failed(f"{FILE} has to be opened: set SOPS_AGE_KEY_FILE (a file on tmpfs) or SOPS_AGE_KEY to a key of its rule")
    return run_sops(root, ["decrypt", *BINARY, "/dev/stdin"], path.read_bytes(), keys)


def encrypt(root, text):
    sealed = run_sops(root, ["encrypt", *BINARY, "--filename-override", FILE, "/dev/stdin"], text)
    try:
        good = set(data := json.loads(sealed)) == {"data", "sops"} and data["data"].startswith("ENC[")
    except (ValueError, TypeError, AttributeError):
        good = False
    if not good:
        raise Failed("sops gave something else than an encrypted binary file; nothing written")
    return sealed


# The file


def unique(pairs):
    if len({key for key, _ in pairs}) != len(pairs):
        raise ValueError("a key is there twice")
    return dict(pairs)


def parse(text):
    try:
        return json.loads(text.decode("utf-8"), object_pairs_hook=unique)
    except ValueError as error:
        # Not the error's own text, which can quote a value.
        why = "a key is there twice" if "twice" in str(error) else "not JSON in UTF-8"
        raise Failed(f"the opened file cannot be read: {why}") from None


def load(root):
    data = parse(decrypt(root))
    if not (
        isinstance(data, dict)
        and all(isinstance(entries, dict) for entries in data.values())
        and all(isinstance(entry, dict) for entries in data.values() for entry in entries.values())
    ):
        raise Failed("the opened file does not have the form network, name, entry")
    return data


def dump(data):
    return (json.dumps({n: e for n, e in data.items() if e}, sort_keys=True, indent=1, ensure_ascii=False) + "\n").encode()


def save(root, data, old):
    """Write the file, unless it is as before: sops' output differs every time."""
    text = dump(data)
    if old is not None and text == dump(old):
        print("nothing to change")
        return
    sealed = encrypt(root, text)
    path = root / FILE
    path.parent.mkdir(parents=True, exist_ok=True)
    directory = os.open(path.parent, os.O_RDONLY)
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".reservations.", delete=False) as out:
            try:
                out.write(sealed)
                out.flush()
                os.chmod(out.name, 0o644)
                os.fsync(out.fileno())
                os.replace(out.name, path)
            except BaseException:
                os.unlink(out.name)
                raise
        try:
            os.fsync(directory)
        except OSError as error:
            raise Failed(f"the file is changed, but a power cut now could undo it: {error.strerror}") from None
    finally:
        os.close(directory)
    print(f"written, {sum(map(len, data.values()))} reservations")


# Checks


def ipv4(value):
    """The address, or None. IPv4Address alone would take a number too."""
    try:
        return ipaddress.IPv4Address(value) if isinstance(value, str) else None
    except ValueError:
        return None


def problems(data, networks, static):
    """All problems, as (what, [(network, name), ...]): what never names an entry or quotes a value."""
    found, macs, addresses, names = [], {}, {}, {}
    if not any(data.values()):
        # Kea's service refuses such a file too (nixos/modules/dhcp-node/kea-config.py).
        found.append(("there is no reservation left", []))
    for net, entries in data.items():
        network = networks.get(net)
        if network is None:
            found.append(("network that kea-base.json does not have", [(net, name) for name in entries]))
        for name, entry in entries.items():
            where = [(net, name)]
            if not LABEL.fullmatch(name):
                found.append(("name that is not a short lower-case DNS label", where))
            if name in static:
                found.append(("name of the static list (nixos/dns-static.nix)", where))
            if net in NAMED:
                names.setdefault(name, []).extend(where)
            if set(entry) - {"mac", "address", "dns"}:
                found.append(("unknown key", where))
            mac = entry.get("mac")
            if isinstance(mac, str) and MAC.fullmatch(mac):
                macs.setdefault((net, mac), []).extend(where)
            else:
                found.append(("MAC that is missing or not six lower-case pairs with colons", where))
            address = ipv4(entry.get("address"))
            if address is None:
                found.append(("address that is missing or not IPv4", where))
            else:
                addresses.setdefault(address, []).extend(where)
                if str(address) in static.values():
                    found.append(("address of the static list (nixos/dns-static.nix) or of Kea itself", where))
                if network and address not in network.range:
                    found.append(("address outside its network", where))
                elif network and address in network.reserved:
                    found.append(("address that is the network's, its broadcast's or its router's", where))
            if "dns" in entry:
                dns = entry["dns"]
                good = isinstance(dns, list) and dns and all(map(ipv4, dns)) and len(set(dns)) == len(dns)
                if not good:
                    found.append(("`dns` that is not a list of different IPv4 addresses", where))
    found += [("MAC twice in one network", w) for w in macs.values() if len(w) > 1]
    found += [("address twice", w) for w in addresses.values() if len(w) > 1]
    found += [("name twice in the networks that get DNS names", w) for w in names.values() if len(w) > 1]
    return found


def refuse(found, shown=None, hint="`check`"):
    """Fail if there are problems. `shown` has the names the message may have; None is all of them. `hint` is what shows the rest."""
    lines = []
    for what, where in found:
        known = [f"{net}/{name}" for net, name in where if shown is None or name in shown]
        hidden = len(where) - len(known)
        if hidden:
            known.append(f"{hidden} {'other ' if known else ''}{'entry' if hidden == 1 else 'entries'} ({hint} says which)")
        lines.append(f"{what}: {', '.join(known)}" if known else what)
    if lines:
        raise Failed("\n".join(lines))


# NetBox


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """A redirect is an error: what another server answers is not NetBox's."""

    def redirect_request(self, *args):
        return None


def fetch(request, local):
    """The answer's text. To this machine without a proxy from the environment, which would see the token."""
    handlers = [NoRedirect, *([urllib.request.ProxyHandler({})] if local else [])]
    with urllib.request.build_opener(*handlers).open(request, timeout=30) as answer:
        return answer.read()


def netbox_rows():
    """The IP addresses tagged dhcp-reservation, all of them or none; as nixos/modules/kea/kea-sync.py."""
    # NetBox's copy button includes the header word ("Bearer nbt_..."); accept it either way.
    token = re.sub(r"^(Bearer|Token)\s+", "", os.environ.get("NETBOX_TOKEN", "").strip())
    if not token:
        raise Failed("set NETBOX_TOKEN")
    if not re.fullmatch("[!-~]+", token):
        # Python's own message about such a header would quote it.
        raise Failed("NETBOX_TOKEN is not one word")
    auth = "Bearer" if token.startswith("nbt_") else "Token"  # v2 tokens, else legacy v1
    url = os.environ.get("NETBOX_URL", "https://netbox.greyrock.io")
    parts = urllib.parse.urlsplit(url)
    local = parts.scheme == "http" and parts.hostname in ("127.0.0.1", "::1", "localhost")
    if parts.scheme != "https" and not local:
        raise Failed("NETBOX_URL must begin with https://, or the token would go out readable")
    request = urllib.request.Request(
        f"{url}/api/ipam/ip-addresses/?tag=dhcp-reservation&limit=1000",
        headers={"Accept": "application/json", "Authorization": f"{auth} {token}"},
    )
    try:
        page = json.loads(fetch(request, local))
    except (OSError, ValueError, http.client.HTTPException) as error:
        raise Failed(f"NetBox cannot be read: {error}") from None
    rows = page["results"]
    if page["next"] or not rows or len(rows) != page["count"]:
        raise Failed(f"NetBox gave {len(rows)} of {page['count']} reservations")
    return rows


def label(text, taken):
    """A name made from a description, unlike the ones in `taken`."""
    base = re.sub(r"[^a-z0-9]+", "-", re.sub(r"['’]", "", text.lower())).strip("-")[:50].strip("-") or "device"
    name, number = base, 1
    while name in taken:
        number += 1
        name = f"{base}-{number}"
    return name


def from_netbox(networks, static):
    """(data, entries with a derived name, entries left out, problems). Entries are (network, name)."""
    servers = {network.server: network.id for network in networks.values()}
    data, unnamed, left_out, found = {}, [], [], []
    for row in netbox_rows():
        address = row["address"].split("/")[0]
        dns_name = (row["dns_name"] or "").rstrip(".").lower()
        name = dns_name.removesuffix(ZONE)
        if name == dns_name or not LABEL.fullmatch(name):
            name = None
        comments = row["comments"] or ""
        # The whole word each time, or a wrong one could pass for the right one that it begins with.
        macs = {mac.lower() for mac in re.findall(r"\bMAC ([^;\s]+)", comments)}
        named = set(re.findall(r"\bDHCP server ([^;\s]+)", comments))
        # Two different ones: nobody here knows which is right.
        mac = macs.pop() if len(macs) == 1 else None
        net = servers.get(named.pop()) if len(named) == 1 else None
        where = (net or "?", name or address)
        if address in static.values():
            # Set on the device itself.
            left_out.append(where)
        elif name in static:
            found.append(("name of the static list at another address", [where]))
        elif dns_name and name is None and net in NAMED:
            found.append(("NetBox entry whose DNS name is not a short name in internal.greyrock.io", [where]))
        elif not (mac and MAC.fullmatch(mac) and net):
            found.append(("NetBox entry without one MAC and one DHCP server of kea-base.json in its comments", [where]))
        else:
            entry = {"mac": mac, "address": address}
            if name is None:
                unnamed.append((net, row["description"] or "", entry))
            elif name in data.setdefault(net, {}):
                found.append(("name twice in one network", [where]))
            else:
                data[net][name] = entry
    # Last, and in a fixed order, so that they make way for real names and come out the same every time.
    derived = []
    for net, text, entry in sorted(unnamed, key=lambda u: (u[0], u[2]["address"])):
        name = label(text, set(static).union(*data.values()))
        data.setdefault(net, {})[name] = entry
        derived.append((net, name))
    return data, derived, left_out, found + problems(data, networks, static)


def compare(netbox, derived, data, names):
    """Whether NetBox has the devices of the file. It knows no `dns`, and a derived name may have been changed since."""

    def devices(source):
        return {(net, e.get("mac")): (name, e.get("address")) for net, es in source.items() for name, e in es.items()}

    there, here = devices(netbox), devices(data)
    changed = []
    for key in there.keys() & here.keys():
        same_name = there[key][0] == here[key][0] or (key[0], there[key][0]) in derived
        if not same_name or there[key][1] != here[key][1]:
            changed.append((key[0], here[key][0]))
    groups = {
        "only in NetBox": [(key[0], there[key][0]) for key in there.keys() - here.keys()],
        "only in the file": [(key[0], here[key][0]) for key in here.keys() - there.keys()],
        "with another name or address": changed,
    }
    if not any(groups.values()):
        print(f"NetBox equals the file: {len(here)} reservations")
        return 0
    print("NetBox differs from the file: " + ", ".join(f"{len(group)} {what}" for what, group in groups.items()))
    if names:
        for what, group in groups.items():
            for net, name in sorted(group):
                print(f"  {what}: {net}/{name}")
    return 1


# Commands


def find(data, name, net):
    """The network of a name; `net` is what the caller gave with --in, or None."""
    nets = sorted((n for n, entries in data.items() if name in entries), key=number)
    if net is not None:
        nets = [n for n in nets if n == net]
    if not nets:
        raise Failed(f"no reservation {name}" + (f" in network {net}" if net else ""))
    if len(nets) > 1:
        raise Failed(f"{name} is in the networks {', '.join(nets)}: say which with --in")
    return nets[0]


def number(net):
    return (int(net), "") if net.isdecimal() else (sys.maxsize, net)


def line(net, name, entry):
    dns = entry.get("dns")
    dns = f"  dns {' '.join(map(str, dns)) if isinstance(dns, list) else dns}" if "dns" in entry else ""
    return f"{net:>4}  {str(entry.get('address')):<15}  {entry.get('mac')}  {name}{dns}"


def known_network(net, networks):
    if net not in networks:
        raise Failed(f"no network {net}; there are {', '.join(sorted(networks, key=number))}")


def mac_argument(text):
    return text.lower().replace("-", ":")


def command_from_netbox(args, root, networks, static):
    exists = (root / FILE).exists()
    if exists and not (args.compare or args.replace):
        raise Failed(f"{FILE} is there already: --compare it, or --replace it and lose what was changed in it")
    try:
        netbox, derived, left_out, found = from_netbox(networks, static)
    except (KeyError, TypeError, AttributeError) as error:
        raise Failed(f"NetBox's answer does not have the expected form ({type(error).__name__})") from None
    refuse(found, None if args.names else set(), "`--names`")
    old = load(root) if exists or args.compare else None
    if args.compare:
        # A device that is there twice would hide behind the other.
        refuse(problems(old, networks, static), None if args.names else set())
    print(
        f"{len(left_out)} left out, which never ask for a lease;"
        f" {len(derived)} without a DNS name got one from the description"
    )
    if args.names:
        for what, group in (("left out", left_out), ("name from the description", derived)):
            for net, name in sorted(group):
                print(f"  {what}: {net}/{name}")
    if args.compare:
        return compare(netbox, derived, old, args.names)
    save(root, netbox, old)
    return 0


def command_add(args, root, networks, static):
    known_network(args.network, networks)
    old = load(root)
    data = copy.deepcopy(old)
    if args.name in data.setdefault(args.network, {}):
        raise Failed(f"{args.name} is in network {args.network} already: `change` it")
    data[args.network][args.name] = {"mac": args.mac, "address": args.address, **({"dns": args.dns} if args.dns else {})}
    refuse(problems(data, networks, static), {args.name})
    save(root, data, old)


def command_change(args, root, networks, static):
    given = (args.network, args.mac, args.address, args.dns, args.rename)
    if not args.no_dns and all(value is None for value in given):
        raise Failed("nothing to change given")
    old = load(root)
    data = copy.deepcopy(old)
    net = find(data, args.name, args.within)
    entry = data[net].pop(args.name)
    # An empty one is refused below like any other that is wrong.
    new_net = net if args.network is None else args.network
    new_name = args.name if args.rename is None else args.rename
    known_network(new_net, networks)
    if new_name in data.setdefault(new_net, {}):
        raise Failed(f"{new_name} is in network {new_net} already")
    entry |= {key: value for key in ("mac", "address", "dns") if (value := getattr(args, key)) is not None}
    if args.no_dns:
        entry.pop("dns", None)
    data[new_net][new_name] = entry
    refuse(problems(data, networks, static), {args.name, new_name})
    save(root, data, old)


def command_remove(args, root, networks, static):
    old = load(root)
    data = copy.deepcopy(old)
    del data[find(data, args.name, args.within)][args.name]
    refuse(problems(data, networks, static), {args.name})
    save(root, data, old)


def command_show(args, root, _networks, _static):
    data = load(root)
    net = find(data, args.name, args.within)
    print(line(net, args.name, data[net][args.name]))


def command_list(args, root, networks, _static):
    if args.network:
        known_network(args.network, networks)
    data = load(root)
    for net in sorted(data, key=number):
        if args.network in (None, net):
            for name, entry in sorted(data[net].items(), key=lambda e: (int(ipv4(e[1].get("address")) or 0), e[0])):
                print(line(net, name, entry))


def command_check(_args, root, networks, static):
    data = load(root)
    refuse(problems(data, networks, static))
    print(f"{sum(map(len, data.values()))} reservations, no problems")


def parser():
    root = os.environ.get("RESERVATIONS_ROOT") or Path(__file__).resolve().parent.parent
    main_parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    main_parser.add_argument("--root", type=Path, default=root, help="the repository (default: RESERVATIONS_ROOT, or this one)")
    commands = main_parser.add_subparsers(dest="command", required=True)

    def command(name, run, text):
        sub = commands.add_parser(name, help=text, description=text)
        sub.set_defaults(run=run)
        return sub

    def name_arguments(sub):
        sub.add_argument("name", metavar="NAME")
        sub.add_argument("--in", dest="within", metavar="NETWORK", help="which one, if the name is in more than one network")

    sub = command("from-netbox", command_from_netbox, "make the file from NetBox, or compare the two")
    how = sub.add_mutually_exclusive_group()
    how.add_argument("--compare", action="store_true", help="write nothing, say whether NetBox equals the file")
    how.add_argument("--replace", action="store_true", help="overwrite a file that is there")
    sub.add_argument("--names", action="store_true", help="say which entries too, not only how many")

    sub = command("add", command_add, "add a device")
    sub.add_argument("network", metavar="NETWORK", help="the subnet's id in kea-base.json")
    sub.add_argument("name", metavar="NAME")
    sub.add_argument("mac", metavar="MAC", type=mac_argument)
    sub.add_argument("address", metavar="ADDRESS")
    sub.add_argument("--dns", nargs="+", metavar="IP", help="DNS servers of its own")

    sub = command("change", command_change, "change a device")
    name_arguments(sub)
    sub.add_argument("--network", metavar="NETWORK", help="move it to this network")
    sub.add_argument("--mac", type=mac_argument)
    sub.add_argument("--address")
    dns = sub.add_mutually_exclusive_group()
    dns.add_argument("--dns", nargs="+", metavar="IP", help="DNS servers of its own")
    dns.add_argument("--no-dns", action="store_true", help="the network's DNS servers again")
    sub.add_argument("--rename", metavar="NEW")

    name_arguments(command("remove", command_remove, "remove a device"))
    name_arguments(command("show", command_show, "print one device"))
    command("list", command_list, "print all devices").add_argument("network", metavar="NETWORK", nargs="?")
    command("check", command_check, "check the whole file")
    return main_parser


def main(arguments=None):
    args = parser().parse_args(arguments)
    try:
        root = args.root.resolve()
        # One at a time: each writes the whole file, and would undo what another changed since it was read.
        with open(root / BASE) as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            return args.run(args, root, load_networks(root), load_static(root)) or 0
    except Failed as error:
        print(error, file=sys.stderr)
    except OSError as error:
        print(f"{error.filename or 'failed'}: {error.strerror}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
