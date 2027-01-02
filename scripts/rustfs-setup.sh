#!/usr/bin/env bash
# RustFS's consumers on the NAS (docs/servers/nas-rustfs.md, "Buckets and permissions"): which buckets each may use, and the policy that says so.
# The VM test (nixos/tests/nas.py) checks these policies.
# Usage:
#   scripts/rustfs-setup.sh consumers            name, access (rw or ro), where its key is, buckets; one consumer per line
#   scripts/rustfs-setup.sh policy <consumer>    its policy, as JSON
#   scripts/rustfs-setup.sh create [consumer…]   the buckets, users, policies and keys of these consumers, or of all. A new key goes
#                                                straight to its place, 1Password for the cluster's consumers and OpenBao for the
#                                                desktops'; a consumer that has one there keeps it. A user without one is an error.
#   scripts/rustfs-setup.sh protect [consumer…]  old versions kept for 7 days on their buckets, caches apart; without a name also the
#                                                policy of the Console's administrators. After a restore or a copy, which then leaves no versions.
# Needs jq; `create` and `protect` also rc with RC_HOST_root set to RustFS's root key (https://key:secret@host); `create` also curl, openssl,
# op with a login that writes to the vault Kubernetes (an agent: OP_SERVICE_ACCOUNT_TOKEN, its own), and bao with BAO_ADDR and BAO_TOKEN.
set -euo pipefail

consumers() {
  cat <<'LIST'
kopiur rw op://Kubernetes/rustfs-s3-kopiur kopiur
cnpg rw op://Kubernetes/rustfs-s3-cnpg cnpg
offsite-sync-cnpg ro op://Kubernetes/rustfs-s3-offsite-sync-cnpg cnpg
niks3 rw op://Kubernetes/rustfs-s3-niks3 niks3-cache
kritika rw op://Kubernetes/rustfs-s3-kritika kritika-cache
nextcloud rw op://Kubernetes/rustfs-s3-nextcloud nextcloud
offsite-sync-nextcloud ro op://Kubernetes/rustfs-s3-offsite-sync-nextcloud nextcloud
silo rw op://Kubernetes/rustfs-s3-silo silo-assets silo-private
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

# The consumers of the names given, all without one.
selected() {
  local name
  [ $# -gt 0 ] || { consumers; return; }
  for name; do
    consumers | NAME=$name awk '$1 == ENVIRON["NAME"] { print; found = 1 } END { exit !found }' || { echo "unknown consumer: $name" >&2; return 1; }
  done
}

buckets_of() { cut -d ' ' -f 4- <<<"$1" | tr ' ' '\n' | sort -u; }

# rule <bucket> <jq condition> <rc's options for it>: the bucket's one rule for this, for the whole bucket. A different rule of the same
# kind is an error, to be looked at by hand.
rule() {
  local bucket=$1 wanted=$2 kind=$3 rules
  shift 3
  if ! rules=$(rc bucket lifecycle rule list "root/$bucket" --json); then
    echo "$bucket: cannot list its lifecycle rules" >&2
    return 1
  fi
  if jq -e ".rules // [] | any(.status == \"Enabled\" and (.prefix // \"\") == \"\" and $wanted)" <<<"$rules" >/dev/null; then return; fi
  if jq -e ".rules // [] | any($kind)" <<<"$rules" >/dev/null; then
    echo "$bucket: has another rule of this kind: $(jq -c .rules <<<"$rules")" >&2
    return 1
  fi
  # Without the empty prefix RustFS refuses the rule.
  rc bucket lifecycle rule add "root/$bucket" "$@" --prefix '' >/dev/null
}

# add_user <name> <secret>: not with rc, which takes the secret as an argument that every local user can read.
add_user() {
  local root=${RC_HOST_root:?} url code
  url=${root#*://}
  code=$(curl -sS -o /dev/null -w '%{http_code}' -X PUT --aws-sigv4 aws:amz:us-east-1:s3 -K - <<EOF
url = "${root%%://*}://${url##*@}/rustfs/admin/v3/add-user?accessKey=$1"
user = "${url%@*}"
data = "{\"secretKey\": \"$2\", \"status\": \"enabled\"}"
EOF
  )
  [ "$code" = 200 ] || { echo "user $1: RustFS answered $code" >&2; return 1; }
}

# has_key <place>: whether it holds a key. Anything but a clear yes or no is an error: a new key would lock out the consumer.
has_key() {
  local answer vault item json
  case "$1" in
    op://*)
      IFS=/ read -r vault item <<<"${1#op://}"
      if json=$(op item get "$item" --vault "$vault" --format json 2>"$dir/answer"); then
        jq -e '[.fields[] | select(.label == "secret_access_key" and (.value // "") != "")] | length == 1' <<<"$json" >/dev/null && return
        answer="the item has no single secret_access_key"
      else
        answer=$(<"$dir/answer")
        if grep -qF "isn't an item in the \"$vault\" vault" <<<"$answer"; then return 1; fi
      fi
      ;;
    *)
      answer=$(bao kv get -field=secret_access_key "$1" 2>&1 >/dev/null) && return
      if grep -qE '^No (value|data) found at ' <<<"$answer"; then return 1; fi
      ;;
  esac
  echo "cannot tell whether $1 holds a key: $answer" >&2
  return 2
}

# no_user <name>: fails unless RustFS says that it has no such user. A new key for one that exists would lock out who uses it.
no_user() {
  local answer
  if answer=$(rc admin user info root "$1" 2>&1); then
    echo "user $1 exists, but its key is not where it belongs: bring that back, or remove the user for a new key" >&2
    return 1
  fi
  if grep -qF "User '$1' not found" <<<"$answer"; then return; fi
  echo "cannot tell whether the user $1 exists: $answer" >&2
  return 1
}

# store_key <place> <name> <secret>
store_key() {
  local vault item
  case "$1" in
    op://*)
      IFS=/ read -r vault item <<<"${1#op://}"
      NAME=$2 SECRET=$3 jq -n --arg item "$item" '{
        title: $item, category: "SERVER",
        fields: [
          {label: "access_key_id", type: "CONCEALED", value: env.NAME},
          {label: "secret_access_key", type: "CONCEALED", value: env.SECRET}
        ]
      }' | op item create --vault "$vault" --format json - >/dev/null
      ;;
    *) printf '{"access_key_id": "%s", "secret_access_key": "%s"}' "$2" "$3" | bao kv put "$1" - >/dev/null ;;
  esac
}

# record_key <place> <name> <buckets>: where the key comes from and who uses it, beside the key.
record_key() {
  local vault item notes json
  case "$1" in
    op://*)
      IFS=/ read -r vault item <<<"${1#op://}"
      notes=$(printf 'issuer: RustFS on nas\nname: %s\nused_by: %s, buckets: %s' "$2" "$2" "$3")
      json=$(op item get "$item" --vault "$vault" --format json)
      # Writes are limited (100 an hour).
      if jq -e --arg notes "$notes" 'any(.fields[]; .id == "notesPlain" and .value == $notes)' <<<"$json" >/dev/null; then return; fi
      jq --arg notes "$notes" '.fields |= map(select(.id != "notesPlain"))
        + [{id: "notesPlain", type: "STRING", purpose: "NOTES", label: "notesPlain", value: $notes}]' <<<"$json" |
        op item edit "$item" --vault "$vault" --format json - >/dev/null
      ;;
    *)
      bao kv metadata patch -custom-metadata=issuer="RustFS on nas" -custom-metadata=name="$2" \
        -custom-metadata=used_by="$2, buckets: $3" "$1" >/dev/null
      ;;
  esac
}

create() {
  local dir list name path buckets bucket secret code
  list=$(selected "$@")
  # For the policy and op's messages, never for a key.
  dir=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$dir'" EXIT
  for bucket in $(buckets_of "$list"); do
    rc bucket create --ignore-existing "root/$bucket" >/dev/null
    echo "bucket $bucket"
    if [ "$bucket" = kritika-cache ]; then
      # A cache that may be lost.
      rc bucket quota set root/kritika-cache 20G >/dev/null
      rule kritika-cache '.expiration.days == 3' '.expiration != null' --expiry-days 3
    fi
  done

  while read -r -u 3 name _ path buckets; do
    policy "$name" >"$dir/policy.json"
    code=0
    has_key "$path" || code=$?
    case $code in
      0)
        # Its buckets may have changed.
        rc admin policy create root "$name" "$dir/policy.json" >/dev/null
        rc admin policy attach root "$name" --user "$name" >/dev/null
        echo "user $name: has a key at $path, kept"
        ;;
      1)
        no_user "$name"
        secret=$(openssl rand -hex 32)
        rc admin policy create root "$name" "$dir/policy.json" >/dev/null
        add_user "$name" "$secret"
        rc admin policy attach root "$name" --user "$name" >/dev/null
        store_key "$path" "$name" "$secret"
        echo "user $name: key at $path"
        ;;
      *) return 1 ;;
    esac
    record_key "$path" "$name" "$buckets"
  done 3<<<"$list"
}

protect() {
  local list bucket
  list=$(selected "$@")
  for bucket in $(buckets_of "$list"); do
    case "$bucket" in niks3-cache | kritika-cache) continue ;; esac
    rc bucket version enable "root/$bucket" >/dev/null
    rule "$bucket" '.noncurrentVersionExpiration.noncurrentDays == 7' '.noncurrentVersionExpiration != null' --noncurrent-expiry-days 7
    echo "bucket $bucket: versions kept for 7 days"
  done
  [ $# -eq 0 ] || return 0
  rc admin group info root rustfs-admins >/dev/null 2>&1 || rc admin group add root rustfs-admins >/dev/null
  rc admin policy attach root consoleAdmin --group rustfs-admins >/dev/null
  echo "group rustfs-admins: consoleAdmin"
}

case "${1:-}" in
  create | protect) "$@" ;;
  consumers) consumers ;;
  policy) policy "${2:?consumer}" ;;
  *)
    sed -n '4,10p' "$0" >&2
    exit 2
    ;;
esac
