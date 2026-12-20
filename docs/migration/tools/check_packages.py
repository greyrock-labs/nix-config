#!/usr/bin/env python3
"""Check that every package of the old install is accounted for in the flake.

Run from the repository root: python3 -I docs/migration/tools/check_packages.py

A name is accounted for when it is dropped in package-mapping.json, mapped to an attribute that appears in the Nix
files under nixos/ and pkgs/, has the same name in nixpkgs and appears there, is a VS Code extension listed in
nixos/home/vscode.nix, or is listed with a reason in data/package-exceptions.txt (declared under another name, provided by an option or by NixOS itself, or deliberately not carried over). Option targets are not checked
here: they are evaluated by `nix flake check` and the CI build. Exit status 1 when anything is unaccounted for.
"""
import json
import pathlib
import re
import sys

data = pathlib.Path("docs/migration/data")
mapping = json.loads((data / "package-mapping.json").read_text())
same = (data / "package-same-name.txt").read_text().split()
skipped = {}
for line in (data / "package-exceptions.txt").read_text().splitlines():
    if line.strip() and not line.startswith("#"):
        line = line.removeprefix("open:").strip()
        name, _, reason = line.partition(":")
        skipped[name.strip()] = reason.strip()

nix = "\n".join(p.read_text() for p in sorted(pathlib.Path(".").glob("nixos/**/*.nix")) + sorted(pathlib.Path(".").glob("pkgs/**/*.nix")))
words = set(re.findall(r"[A-Za-z0-9_.+-]+", nix))
# `kdePackages.ark`, `virtualisation.podman` and the like also count as their last and every dotted part
words |= {part for w in list(words) for part in w.split(".")}
lowered = {w.lower() for w in words}

missing = []
for name, entry in mapping.items():
    kind, target = entry["kind"], entry["target"]
    if kind in ("drop", "opt"):
        continue
    if name in skipped:
        continue
    if kind == "pkg":
        ok = target in words or target.split(".")[-1] in words
    elif kind in ("vsc-nixpkgs", "vsc-marketplace"):
        ok = target.lower() in lowered or target.lower().split(".")[-1] in lowered
    else:  # custom: a package built in this repository
        ok = name in words
    if not ok:
        missing.append((name, kind, target))
for name in same:
    if name in skipped or name in words:
        continue
    missing.append((name, "same-name", name))

if missing:
    print("Not declared and not listed in package-exceptions.txt:")
    for name, kind, target in missing:
        print(f"  {name} ({kind}) -> {target}")
    sys.exit(1)
print(f"All {len(mapping) + len(same)} mapped and same-name packages are accounted for "
      f"({len(skipped)} with a reason in package-exceptions.txt).")
