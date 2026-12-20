#!/usr/bin/env bash
# Compare the files the flake's home-manager configuration would create with the ones chezmoi manages, from a
# checkout of the old dotfiles repository (docs/migration/README.md#parity-check). Needs podman or docker for the
# build and `chezmoi` on the PATH. Prints one line per difference and a summary; secret files are compared by hash
# only. Usage: scripts/home-parity.sh [host]   (default: todds-desktop)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[@]}")/.."
host="${1:-todds-desktop}"
# The home files refer to store paths (the FFXIV launcher among them) that only the binary cache has built; without it
# Nix compiles them here. The core cap keeps a cache miss from using the whole machine.
. scripts/cache.env
user="$(grep -m1 -o 'default = "[a-z]*"' nixos/modules/options.nix | cut -d'"' -f2)"
# The copied files keep the read-only mode of the Nix store, so make them writable before removing the last run.
[ -d .parity ] && chmod -R u+w .parity
rm -rf .parity && mkdir .parity
COPY_BACK=.parity/home-files scripts/nix-in-container.sh shell --inputs-from . nixpkgs#coreutils --command bash -c "
  set -e
  p=\$(nix --extra-experimental-features 'nix-command flakes' build --no-link --print-out-paths \
    --option extra-substituters ${NIKS3_URL} --option extra-trusted-public-keys ${CACHE_PUBLIC_KEY} --cores 4 \
    '.#nixosConfigurations.${host}.config.home-manager.users.${user}.home-files')
  rm -rf /src/.parity/home-files && mkdir -p /src/.parity/home-files && cp -rL --no-preserve=mode \"\$p\"/. /src/.parity/home-files/
" >/dev/null
python3 -I - "$HOME" <<'PY'
import hashlib, os, subprocess, sys
home = sys.argv[1]
root = ".parity/home-files"
managed = subprocess.run(["chezmoi", "managed", "--include=files", "--path-style=absolute"],
                         capture_output=True, text=True, check=True).stdout.split("\n")
managed = [m for m in managed if m.startswith(home + "/")]
mine = set()
for d, _, fs in os.walk(root):
    for f in fs:
        mine.add(os.path.relpath(os.path.join(d, f), root))
# Files that are deliberately not in the flake's home-files, with the reason (docs/migration/home.md).
EXPECTED = {
    ".claude-sync/age-key.txt": "written by home-secrets-sync",
    ".claude-sync/config.yaml": "written by home-secrets-sync",
    ".config/mise/secrets.env.toml": "written by home-secrets-sync",
    ".config/sops/age/keys.txt": "written by home-secrets-sync",
    ".ssh/allowed_signers": "written by home-secrets-sync",
    ".ssh/config": "written by home-secrets-sync",
    ".config/fish/conf.d/memini.fish": "dropped, all comments and no longer used",
    ".config/fish/fish_plugins": "fisher's list, replaced by nixpkgs plugins",
}
same = diff = missing = skipped = expected = 0
seen = set()
for m in sorted(managed):
    rel = os.path.relpath(m, home)
    seen.add(rel)
    if rel.startswith(".chezmoiscripts") or rel == "":
        continue
    if rel not in mine:
        if rel in EXPECTED:
            expected += 1
            print(f"EXPECTED    {rel}  ({EXPECTED[rel]})")
        else:
            missing += 1
            print(f"NOT PORTED  {rel}")
        continue
    src = subprocess.run(["chezmoi", "source-path", m], capture_output=True, text=True).stdout.strip()
    import re
    if src.endswith(".tmpl") and re.search(r"\{\{[^}]*(secret|onepassword|op )", open(src, errors="replace").read()):
        # Rendering would call the secrets backend with the owner's login; never done from this script.
        skipped += 1
        print(f"SECRET TEMPLATE (not rendered) {rel}")
        continue
    want = subprocess.run(["chezmoi", "cat", m], capture_output=True).stdout
    got = open(os.path.join(root, rel), "rb").read()
    if want == got:
        same += 1
    else:
        diff += 1
        print(f"DIFFERS     {rel}  (chezmoi sha256 {hashlib.sha256(want).hexdigest()[:12]}, flake {hashlib.sha256(got).hexdigest()[:12]})")
ext = sorted(r for r in mine if r.startswith(".vscode/extensions/"))
if ext:
    print(f"EXTENSIONS    {len(os.listdir(os.path.join(root, '.vscode/extensions')))} VS Code extensions ({len(ext)} files), not compared with chezmoi")
extra = sorted(r for r in mine if r not in seen and not r.startswith(".vscode/extensions/"))
for r in extra:
    print(f"ONLY IN FLAKE {r}")
print(f"identical {same}, differ {diff}, expected absent {expected}, not ported {missing}, secret templates skipped {skipped}, only in flake {len(extra)}")
PY
