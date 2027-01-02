# Formatting, shell scripts, workflows and the scripts' own tests. CI builds it; locally: scripts/flake-lint.sh.
# Not in the shellcheck here: nixos/modules/nas/fan.sh, nixos/modules/openbao-install.sh, nixos/modules/kea/*.sh,
# nixos/modules/bind/bind-zones.sh, nixos/modules/dns-node/shared-address.sh and nixos/home/files/private/home-secrets-sync.sh. They have no shebang because writeShellApplication adds it, and it
# runs shellcheck on them when it builds them.
{ pkgs, src }:
pkgs.runCommand "lint"
  {
    nativeBuildInputs = with pkgs; [
      actionlint
      age
      git
      jq
      nixfmt
      (python3.withPackages (p: [ p.pyyaml ]))
      shellcheck
      sops
    ];
  }
  ''
    export HOME=$TMPDIR
    cd ${src}

    echo "nixfmt"
    find . -name '*.nix' -print0 | xargs -0 nixfmt --check

    echo "shellcheck"
    shellcheck -x -P SCRIPTDIR scripts/*.sh
    # They source files that exist only on the machine (SC1091).
    shellcheck -S warning -e SC1091 nixos/home/files/bin/claude-tank-setup nixos/home/files/claude/*.sh \
      nixos/home/files/ffxiv/*.sh nixos/home/files/ffxiv/*.sh.in

    echo "actionlint"
    actionlint -config-file .github/actionlint.yaml .github/workflows/*.yaml

    echo "the scripts' tests"
    bash scripts/test-ci-changes.sh
    bash scripts/test-identity-guard.sh
    bash scripts/test-home-secrets-sync.sh
    bash scripts/test-openbao-install.sh
    python3 scripts/test-netbox-sync.py
    python3 scripts/test-dns-static.py
    python3 scripts/test-compare-kea-leases.py
    python3 scripts/test-check-sops.py
    # With real keys and files: what age and sops are here for.
    STATIC_JSON=${
      pkgs.writeText "dns-static.json" (
        builtins.toJSON (import ../dns-static.nix { addresses = import ../addresses.nix; })
      )
    } python3 scripts/test-reservations.py
    python3 scripts/test-kea-config.py
    python3 scripts/test-gateway-undo.py
    python3 scripts/test-gateway-feeds.py

    echo "sops files"
    python3 scripts/check-sops.py

    touch $out
  ''
