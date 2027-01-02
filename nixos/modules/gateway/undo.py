"""Take back a change that cuts the house off (docs/servers/gateway.md, "Safe by itself").

It knows the last system that worked. When another one runs, after a switch or a reboot, that one gets some minutes to show that
it works: the firewall's real rules are loaded, the provider's router answers, office-crs309 answers, every BGP session that was
up before is up, and a VPS answers through its tunnel. Then it is the one that works. If not, the previous one is switched back
to, and if that does not help either, the machine restarts into it. The first boot of a system is tried in the same way, and the
last one that passed that is kept for it. A system that does not even start gives way to an older one in systemd-boot
(nixos/modules/boot-fallback.nix), and this records that. A switch never restarts this, so the one that watches is not part of
the change.
"""

import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

STATE = Path(os.environ.get("STATE_DIRECTORY", "/var/lib/gateway-undo"))
RUN = Path(os.environ.get("RUNTIME_DIRECTORY", "/run/gateway-undo"))
GCROOT = Path("/nix/var/nix/gcroots/gateway-undo")
PROFILE = "/nix/var/nix/profiles/system"
IMAGES = Path("/boot/EFI/Linux")
SWITCH = os.environ["SWITCH_ADDRESS"]
DEADLINE = int(os.environ["DEADLINE"])
# Nothing is found good before this: the watch of the provider's router and the BGP sessions take a while to notice a fault.
SETTLE = int(os.environ["SETTLE"])
VPSS = os.environ["VPSS"].split()
PEERS = Path("/run/current-system/etc/gateway/bgp-peers")
LOCK = "/run/nixos/switch-to-configuration.lock"
STEP = 5
# When nothing but these is missing, it can just as well be the provider's fault.
OUTSIDE = ("the provider's router", "every VPS")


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


def port():
    return Path(os.environ.get("PORT", "/sys/class/net/wan0")).exists()


def rules():
    output("nft", "list", "counter", "inet", "gateway", "policy_loaded")
    return True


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
    # The guard alone lets the provider's router, office-crs309 and BGP through, and only the VPSs would be missing.
    if not quiet(rules):
        lacks.append("the firewall's real rules")
    if not port():
        lacks.append("the provider's port")
    if not quiet(provider):
        lacks.append(OUTSIDE[0])
    if not quiet(switch):
        lacks.append("office-crs309")
    if not quiet(vps):
        lacks.append(OUTSIDE[1])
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
    """The system that works, from the switch to it on."""
    root(GCROOT, system)
    write("good", system)


def keep_booted(system):
    """The last one that also worked after a boot. It is what remains when the first boot of a newer one goes wrong."""
    root(GCROOT.with_name(GCROOT.name + "-booted"), system)
    write("booted", system)


def root(link, system):
    new = link.with_name(link.name + ".new")
    new.unlink(missing_ok=True)
    new.symlink_to(system)
    new.replace(link)


def running():
    return os.path.realpath("/run/current-system")


def booted():
    return os.path.realpath("/run/booted-system")


def boot_id():
    return Path("/proc/sys/kernel/random/boot_id").read_text().strip()


def failed_starts():
    """The systems that systemd-boot gave up on: those whose image has no try left, `nixos-generation-<n>-<hash>+0-3.efi`. The
    one that runs is not one of them, although its image is named so until its last try counts as a good start. The router has
    Secure Boot, so these are lanzaboote's images; the entries of a plain systemd-boot are not read."""
    found = []
    for image in sorted(IMAGES.glob("nixos-generation-*+0*.efi")):
        name = re.fullmatch(r"nixos-generation-(\d+)-[A-Za-z0-9]+\+0(-\d+)?\.efi", image.name)
        link = Path(f"{PROFILE}-{name[1]}-link") if name else None
        if link and link.exists() and os.path.realpath(link) != booted():
            found.append(os.path.realpath(link))
    return found


def note_failed_starts():
    """Once for each start of this, since only a boot can add one."""
    failed = failed_starts()
    for system in failed:
        if system not in read("bad").splitlines():
            say(f"{system} did not start")
            reject(system)
    if read("booted") in failed:
        # It can have passed the check here and then lacked a unit that a start needs.
        (STATE / "booted").unlink()
    system = running()
    if read("good") in failed and system == booted() and system != read("good"):
        # Whatever is missing now, the one that does not start is not what to go back to. This one's own first boot is still
        # tried if it has not passed one.
        (STATE / "restoring").unlink(missing_ok=True)
        keep(system)


def reject(bad):
    """Never switched to again, and the alert."""
    write("bad", "\n".join([*read("bad").splitlines()[-20:], bad]).strip())
    write("undone", bad)
    metric(1)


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
    reject(bad)
    # From here on `good` is the one that has to run, also for a watcher that starts again in the middle of this.
    keep(good)
    write("restoring", bad)
    output("nix-env", "--profile", PROFILE, "--set", good, timeout=60)
    # Its own unit, because the switch may stop what started it.
    quiet(
        lambda: output(
            *("systemd-run", "--wait", "--collect", "--unit=gateway-undo-switch", "--setenv=NIXOS_NO_CHECK=1"),
            *(f"{good}/bin/switch-to-configuration", "switch"),
            timeout=300,
        )
    )
    restore(bad, good, before)


def restore(bad, good, before):
    """After switching back, or after the restart: whether that helped, and if not, the restart, once."""
    well, lacks = wait_for_health(before, DEADLINE, None)
    if well and running() == good:
        (STATE / "restoring").unlink(missing_ok=True)
        if booted() == good:
            keep_booted(good)
        say(f"{good} is back and works")
        # The next start is of that system's own watcher.
        sys.exit(0)
    if running() not in (bad, good):
        (STATE / "restoring").unlink(missing_ok=True)
        say(f"somebody switched to {running()}")
        return
    if read("rebooted").split()[:1] == [bad] and read("rebooted").split()[1:] != [boot_id()]:
        (STATE / "restoring").unlink(missing_ok=True)
        say("a restart did not help before; no second one")
        return
    say(f"restarting into {good}: {', '.join(lacks) or 'the switch failed'}")
    # When one of these fails, the service starts again and comes back here.
    output("nix-env", "--profile", PROFILE, "--set", good, timeout=60)
    output(f"{good}/bin/switch-to-configuration", "boot", timeout=300)
    write("rebooted", f"{bad} {boot_id()}")
    output("systemctl", "reboot")
    time.sleep(600)


def main():
    note_failed_starts()
    metric(1 if read("undone") else 0)
    while True:
        system, good = running(), read("good")
        before = set(read("sessions").split())
        if read("restoring"):
            restore(read("restoring"), good, before)
        elif not good:
            if not missing(set()):
                keep(system)
                if booted() == system:
                    keep_booted(system)
                say(f"{system} works; it is the first one known")
        elif system == good:
            # It worked when it was switched to, but its kernel and its start are only tried by the first boot.
            if booted() == system and read("booted") != system:
                say(f"the first boot of {system}")
                status(False)
                well, lacks = wait_for_health(before, DEADLINE, system)
                if well:
                    keep_booted(system)
                    say(f"{system} works after a boot too")
                elif well is False and set(lacks) <= set(OUTSIDE):
                    # It has worked since its switch, and the one that would come back can be months old.
                    say("only the internet is missing, so this waits")
                elif well is False and os.path.exists(read("booted", "/nowhere")):
                    undo(system, read("booted"), before, lacks)
                continue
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
