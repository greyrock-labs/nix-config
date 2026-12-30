#!/usr/bin/env bash
# RustFS's consumers on the NAS (docs/servers/nas-rustfs.md, "Buckets and permissions"): which buckets each may use, and the policy that says so.
# The VM test (nixos/tests/nas.py) checks these policies.
# Usage:
#   scripts/rustfs-setup.sh consumers            name, access (rw or ro), OpenBao path, buckets; one consumer per line
#   scripts/rustfs-setup.sh policy <consumer>    its policy, as JSON
#   scripts/rustfs-setup.sh create               the buckets, and every consumer's user, policy and key. The new key goes straight to
#                                                OpenBao; a consumer that has one there is left alone.
# Needs jq; `create` also rc with RC_HOST_root set to RustFS's root key, openssl, and bao with BAO_ADDR and BAO_TOKEN.
set -euo pipefail

# migration-rustfs only copies from Garage and goes with it (docs/servers/nas-rustfs-plan.md, task 11).
consumers() {
  cat <<'LIST'
kopiur rw kv/cluster/rustfs-s3-kopiur kopiur
cnpg rw kv/cluster/rustfs-s3-cnpg cnpg
offsite-sync-cnpg ro kv/cluster/rustfs-s3-offsite-sync-cnpg cnpg
niks3 rw kv/cluster/rustfs-s3-niks3 niks3-cache
kritika rw kv/cluster/rustfs-s3-kritika kritika-cache
nextcloud rw kv/cluster/rustfs-s3-nextcloud nextcloud
offsite-sync-nextcloud ro kv/cluster/rustfs-s3-offsite-sync-nextcloud nextcloud
silo rw kv/cluster/rustfs-s3-silo silo-assets silo-private
restic-todds-desktop rw kv/workstation/rustfs-s3-restic-todds-desktop restic-todds-desktop
restic-todds-workstation rw kv/workstation/rustfs-s3-restic-todds-workstation restic-todds-workstation
restic-andys-desktop rw kv/workstation/rustfs-s3-restic-andys-desktop restic-andys-desktop
migration-rustfs rw kv/hosts/nas/rustfs-s3-migration kopiur cnpg nextcloud silo-assets silo-private niks3-cache kritika-cache
LIST
}

# Deliberately absent: s3:DeleteObjectVersion, s3:PutBucketVersioning and (except for niks3) s3:PutLifecycleConfiguration. With
# any of them a stolen key could destroy the old versions, which are the way back for 7 days. niks3's bucket has none.
policy() {
  local name access buckets extra='[]'
  while read -r name access _ buckets; do
    [ "$name" != "$1" ] || break
  done < <(consumers)
  if [ "$name" != "$1" ]; then
    echo "unknown consumer: $1" >&2
    exit 1
  fi
  case "$1" in
    niks3) extra='["s3:GetLifecycleConfiguration", "s3:PutLifecycleConfiguration"]' ;;
    silo) extra='["s3:GetBucketCors", "s3:PutBucketCors"]' ;;
  esac
  jq -n --arg access "$access" --arg buckets "$buckets" --argjson extra "$extra" '
    ($buckets | split(" ")) as $b
    | {
        Version: "2012-10-17",
        Statement: [
          {
            Effect: "Allow",
            Action: (["s3:GetBucketLocation", "s3:ListBucket"]
              + (if $access == "rw" then ["s3:ListBucketMultipartUploads"] else [] end) + $extra),
            Resource: ($b | map("arn:aws:s3:::" + .))
          },
          {
            Effect: "Allow",
            Action: (["s3:GetObject"]
              + (if $access == "rw" then
                  ["s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts"]
                else [] end)),
            Resource: ($b | map("arn:aws:s3:::" + . + "/*"))
          }
        ]
      }'
}

create() {
  local dir name path buckets bucket secret
  dir=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$dir'" EXIT
  for bucket in $(consumers | cut -d ' ' -f 4- | tr ' ' '\n' | sort -u); do
    rc bucket create --ignore-existing "root/$bucket" >/dev/null
    echo "bucket $bucket"
  done
  # As on Garage: a cache that may be lost.
  rc bucket quota set root/kritika-cache 20G >/dev/null
  if ! rc bucket lifecycle rule list root/kritika-cache --json | grep -q '"Enabled"'; then
    rc bucket lifecycle rule add root/kritika-cache --expiry-days 3 --prefix '' >/dev/null
  fi

  while read -r -u 3 name _ path buckets; do
    if bao kv get -field=access_key_id "$path" >/dev/null 2>&1; then
      echo "user $name: has a key at $path, left alone"
      continue
    fi
    policy "$name" >"$dir/policy.json"
    secret=$(openssl rand -hex 32)
    rc admin policy create root "$name" "$dir/policy.json" >/dev/null
    rc admin user add root "$name" "$secret" >/dev/null
    rc admin policy attach root "$name" --user "$name" >/dev/null
    printf '{"access_key_id": "%s", "secret_access_key": "%s"}' "$name" "$secret" | bao kv put "$path" - >/dev/null
    bao kv metadata patch -custom-metadata=issuer="RustFS on nas" -custom-metadata=name="$name" \
      -custom-metadata=used_by="$name, buckets: $buckets" "$path" >/dev/null
    echo "user $name: key at $path"
  done 3< <(consumers)
}

case "${1:-}" in
  create) create ;;
  consumers) consumers ;;
  policy) policy "${2:?consumer}" ;;
  *)
    sed -n '4,8p' "$0" >&2
    exit 2
    ;;
esac
