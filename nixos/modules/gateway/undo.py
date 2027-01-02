"""Take back a change that cuts the house off (docs/servers/gateway.md, "Safe by itself").

It knows the last system that worked. When another one runs, after a switch or a reboot, that one gets some minutes to show that
it works: the provider's router answers, office-crs309 answers, every BGP session that was up before is up, and a VPS answers
through its tunnel. Then it is the one that works. If not, the previous one is switched back to, and if that does not help
either, the machine restarts into it. A switch never restarts this, so the one that watches is not part of the change.
"""

import json
import os
import subprocess
import sys
import time
from pathlib import Path

STATE = Path(os.environ.get("STATE_DIRECTORY", "/var/lib/gateway-undo"))
RUN = Path(os.environ.get("RUNTIME_DIRECTORY", "/run/gateway-undo"))
GCROOT = Path("/nix/var/nix/gcroots/gateway-undo")
PROFILE = "/nix/var/nix/profiles/system"
SWITCH = os.environ["SWITCH_ADDRESS"]
DEADLINE = int(os.environ["DEADLINE"])
# Nothing is found good before this: the watch of the provider's router and the BGP sessions take a while to notice a fault.
SETTLE = int(os.environ["SETTLE"])
VPSS = os.environ["VPSS"].split()
PEERS = Path("/run/current-system/etc/gateway/bgp-peers")
LOCK = "/run/nixos/switch-to-configuration.lock"
STEP = 5


def output(*command, timeout=10):
    return subprocess.run(command, check=True, capture_output=True, text=True, timeout=timeout).stdout


def quiet(function):
    """A program that fails or hangs says "no"."""
    try:
        return function()
    except (subprocess.SubprocessError, OSError, ValueError, KeyError):
        return None


def peers():
    """The BGP peers that FRR has, and whether their session is up."""
    summary = json.loads(output("vtysh", "-c", "show bgp ipv4 unicast summary json"))
    return {peer: p["state"] == "Established" for peer, p in summary["peers"].items()}


def wanted(before):
    """Those of `before` that the running system still means to have. Not asked of FRR, which may have lost one by a fault."""
    meant = quiet(lambda: PEERS.read_text().split())
    return before if meant is None else before & set(meant)


def provider():
    return bool(output("ip", "route", "show", "proto", "250").strip())


def switch():
    output("ping", "-c1", "-W2", SWITCH)
    return True


def vps():
    """Through the tunnel and back: the provider, the firewall and WireGuard at once."""
    asked = [subprocess.Popen(["ping", "-c1", "-W2", a], stdout=subprocess.DEVNULL) for a in VPSS]
    return 0 in [p.wait(timeout=10) for p in asked]


def switching():
    """Whether a switch is under way. Read from the kernel, because trying the lock could make the switch fail."""
    inode = os.stat(LOCK).st_ino
    return any(f":{inode} " in line for line in Path("/proc/locks").read_text().splitlines())


def missing(before):
    """What is not as it has to be, in words; empty when all is well."""
    lacks = []
    if not quiet(provider):
        lacks.append("the provider's router")
    if not quiet(switch):
        lacks.append("office-crs309")
    if not quiet(vps):
        lacks.append("every VPS")
    known = quiet(peers) or {}
    for peer in sorted(wanted(before)):
        if not known.get(peer):
            lacks.append(f"the BGP session with {peer}")
    return lacks


def read(name, default=""):
    try:
        return (STATE / name).read_text().strip()
    except FileNotFoundError:
        return default


def write(name, text):
    new = STATE / (name + ".new")
    with open(new, "w") as f:
        f.write(text + "\n")
        f.flush()
        os.fsync(f.fileno())
    new.replace(STATE / name)


def say(text):
    print(text, flush=True)


def metric(undone):
    with open(RUN / "undo.prom.new", "w") as f:
        f.write("# HELP gateway_change_undone Whether the router took its last change back (1) or not (0).\n")
        f.write("# TYPE gateway_change_undone gauge\n")
        f.write(f"gateway_change_undone {undone}\n")
    (RUN / "undo.prom.new").replace(RUN / "undo.prom")


def status(healthy):
    """For the check before a switch: nothing is switched while the house is cut off already."""
    (RUN / "healthy").touch() if healthy else (RUN / "healthy").unlink(missing_ok=True)


def keep(system):
    link = GCROOT.with_suffix(".new")
    link.unlink(missing_ok=True)
    link.symlink_to(system)
    link.replace(GCROOT)
    write("good", system)


def running():
    return os.path.realpath("/run/current-system")


def wait_for_health(before, seconds, system):
    """Whether all is well within that time, and for three rounds. None when another system came meanwhile."""
    start = time.monotonic()
    end = start + seconds
    well = 0
    lacks = []
    while time.monotonic() < end or well:
        if system is not None and running() != system:
            return None, lacks
        if quiet(switching) and time.monotonic() < start + 600:
            # The units are still being restarted.
            end = time.monotonic() + seconds
            well = 0
            time.sleep(STEP)
            continue
        lacks = missing(before)
        well = 0 if lacks else well + 1
        if well >= 3 and time.monotonic() >= end - seconds + SETTLE:
            return True, []
        time.sleep(STEP)
    return False, lacks


def undo(bad, good, before, lacks):
    say(f"taking back {bad}: {', '.join(lacks)} missing after {DEADLINE} seconds")
    write("bad", "\n".join([*read("bad").splitlines()[-20:], bad]).strip())
    write("undone", bad)
    metric(1)
    output("nix-env", "--profile", PROFILE, "--set", good, timeout=60)
    # Its own unit, because the switch may stop what started it.
    quiet(
        lambda: output(
            *("systemd-run", "--wait", "--collect", "--unit=gateway-undo-switch", "--setenv=NIXOS_NO_CHECK=1"),
            *(f"{good}/bin/switch-to-configuration", "switch"),
            timeout=300,
        )
    )
    well, lacks = wait_for_health(before, DEADLINE, None)
    if well and running() == good:
        say(f"{good} is back and works")
        return
    if read("rebooted") == bad:
        say("a restart did not help before; no second one")
        return
    write("rebooted", bad)
    say(f"restarting into {good}: {', '.join(lacks) or 'the switch failed'}")
    output(f"{good}/bin/switch-to-configuration", "boot", timeout=300)
    output("systemctl", "reboot")


def main():
    metric(1 if read("undone") else 0)
    while True:
        system, good = running(), read("good")
        before = set(read("sessions").split())
        if not good:
            if not missing(set()):
                keep(system)
                say(f"{system} works; it is the first one known")
        elif system == good:
            lacks = missing(before)
            status(not lacks)
            up = {peer for peer, is_up in (quiet(peers) or {}).items() if is_up}
            # A session that goes away is not forgotten, or a slow fault would become the new normal. A peer that was taken
            # out of the configuration is, when the change that did it is found good.
            if not lacks and up - before:
                write("sessions", " ".join(sorted(before | up)))
        else:
            say(f"a change: {system}")
            status(False)
            well, lacks = wait_for_health(before, DEADLINE, system)
            if well:
                keep(system)
                (STATE / "undone").unlink(missing_ok=True)
                metric(0)
                write("sessions", " ".join(sorted(wanted(before))))
                say(f"{system} works")
                # The next start is of this system's own watcher.
                sys.exit(0)
            if well is False:
                undo(system, good, before, lacks)
        time.sleep(STEP)


if __name__ == "__main__":
    main()
