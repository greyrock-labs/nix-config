#!/usr/bin/env bash
# RustFS's consumers on the NAS (docs/servers/nas-rustfs.md, "Buckets and permissions"): which buckets each may use, and the policy that says so.
# The VM test (nixos/tests/nas.py) checks these policies.
# Usage:
#   scripts/rustfs-setup.sh consumers            name, access (rw or ro), OpenBao path, buckets; one consumer per line
#   scripts/rustfs-setup.sh policy <consumer>    its policy, as JSON
# Needs jq for `policy`.
set -euo pipefail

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

case "${1:-}" in
  consumers) consumers ;;
  policy) policy "${2:?consumer}" ;;
  *)
    sed -n '4,6p' "$0" >&2
    exit 2
    ;;
esac
