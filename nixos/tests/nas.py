import contextlib
import json
import time
import urllib.parse

failures = []


@contextlib.contextmanager
def check(name):
    # One failure does not hide what the later ones would show.
    with subtest(name):
        try:
            yield
        except Exception as e:
            failures.append(f"{name}: {e}")
            print(f"CHECK FAILED {name}: {e}")



ENV = "BAO_ADDR=http://127.0.0.1:8200"
APPS = "/mnt/tank/apps"

start_all()

with subtest("without the pools the machine boots and answers SSH"):
    nas.wait_for_unit("sshd.service")
    nas.wait_for_unit("network-online.target")
    nas.fail("mountpoint /mnt/tank/media")
    nas.fail("systemctl is-active openbao rustfs zot")

with subtest("unlocker"):
    peer.wait_for_unit("network-online.target")
    peer.wait_for_open_port(8200, "10.1.20.23")
    u = "BAO_ADDR=https://10.1.20.23:8200 BAO_SKIP_VERIFY=true"
    root = json.loads(peer.succeed(f"{u} bao operator init -recovery-shares=1 -recovery-threshold=1 -format=json"))["root_token"]
    u += f" BAO_TOKEN={root}"
    peer.wait_until_succeeds(f"{u} bao token lookup")
    peer.succeed(f"{u} bao secrets enable transit && {u} bao write -f transit/keys/nas-unseal")
    peer.succeed(
        "printf 'path \"transit/encrypt/nas-unseal\" {{ capabilities = [\"update\"] }}\\npath \"transit/decrypt/nas-unseal\" {{ capabilities = [\"update\"] }}\\n'"
        .replace("{{", "{").replace("}}", "}") + f" | {u} bao policy write nas -"
    )
    seal = peer.succeed(f"{u} bao token create -orphan -policy=nas -period=768h -field=token").strip()

with subtest("pools as TrueNAS makes them"):
    nas.succeed("zgenhostid -f 4baf7f2e || true")
    nas.succeed("zpool create -f -o altroot=/mnt -O compression=lz4 -O mountpoint=/tank tank /dev/vdb")
    nas.succeed("zfs create tank/media; zfs create tank/apps; zfs create tank/iso; zfs create tank/garage; zfs create tank/garage/data")
    nas.succeed(
        "chown 2000:2000 /mnt/tank/media; chmod 2775 /mnt/tank/media; echo film >/mnt/tank/media/film; chown 2000:2000 /mnt/tank/media/film",
        f"mkdir -p {APPS}/openbao/data {APPS}/openbao/audit {APPS}/openbao/backup {APPS}/zot/data {APPS}/paperless",
        f"chmod 700 {APPS}/openbao/backup {APPS}/openbao/audit; chown 100:1000 {APPS}/openbao/data {APPS}/openbao/audit; chown 1000:1000 {APPS}/zot {APPS}/zot/data",
    )

with subtest("RustFS's disks as the owner formats them"):
    for n, disk in enumerate(("vdc", "vdd", "vde", "vdf")):
        nas.succeed(
            f"mkfs.xfs -q -L RUSTFS{n} /dev/{disk}",
            f"mkdir -p /mnt/rustfs/{n}; chmod 0000 /mnt/rustfs/{n}",
            f"mount /dev/{disk} /mnt/rustfs/{n}; chown rustfs:rustfs /mnt/rustfs/{n}; chmod 0750 /mnt/rustfs/{n}; umount /mnt/rustfs/{n}",
        )

with subtest("OpenBao data written by the release's own binary"):
    nas.succeed(
        f"mkdir -p /openbao/secrets; ln -s {APPS}/openbao/data /openbao/file; ln -s {APPS}/openbao/audit /openbao/audit",
        f"printf %s {seal} >/openbao/secrets/seal-token; cp /etc/ssl/certs/ca-certificates.crt /openbao/secrets/unseal-ca.crt; chown -R 100:1000 /openbao/secrets",
        "systemctl stop openbao; systemd-run --unit old-bao $(command -v setpriv) --reuid=100 --regid=1000 --clear-groups /etc/old-bao/bao server -config=/etc/old-bao/config.hcl",
    )
    nas.wait_for_open_port(8200, "127.0.0.1")
    init = json.loads(nas.succeed(f"{ENV} bao operator init -recovery-shares=1 -recovery-threshold=1 -format=json"))
    R = f"{ENV} BAO_TOKEN={init['root_token']}"
    nas.wait_until_succeeds(f"{R} bao token lookup")
    nas.succeed(
        f"{R} bao secrets enable -path=kv -version=2 kv",
        f"{R} bao auth enable approle",
        f"{R} bao kv put kv/hosts/someone/app token=old",
    )
    snap = 'path "sys/storage/raft/snapshot" { capabilities = ["read"] }\npath "auth/token/renew-self" { capabilities = ["update"] }\n'
    nas.succeed(
        f"echo '{snap}' | {R} bao policy write openbao-snapshot -",
        f"{R} bao write auth/approle/role/nas token_policies=default token_ttl=1h token_max_ttl=4h secret_id_bound_cidrs=10.1.25.21/32 token_bound_cidrs=10.1.25.21/32",
        f"{R} bao token create -orphan -no-default-policy -policy=openbao-snapshot -period=768h -field=token >{APPS}/openbao/backup/snapshot-token; chmod 400 {APPS}/openbao/backup/snapshot-token",
    )
    nas.succeed("systemctl stop old-bao; cp /openbao/audit/audit.log /root/old-audit.log; rm -r /openbao")

with subtest("what the install does by hand"):
    nas.succeed(
        f"cp /etc/ssl/certs/ca-certificates.crt /var/lib/openbao-seal/unseal-ca.crt; printf %s {seal} >/var/lib/openbao-seal/seal-token; chmod 400 /var/lib/openbao-seal/*",
        f"chown -R 2003:2003 {APPS}/openbao/data {APPS}/openbao/audit; chown -R 2002:2002 {APPS}/zot; chown 2001:2001 {APPS}/paperless",
        "zfs get -Hpo name,property,value mountpoint -t filesystem | sed s,/mnt/,/, >/root/mountpoints",
        "zpool export tank",
    )
    peer.succeed("systemctl stop openbao")
    nas.shutdown()
    nas.start()

with subtest("datasets are mounted under /mnt, and only the listed ones"):
    nas.wait_for_unit("sshd.service")
    for d in ("tank/media", "tank/apps"):
        nas.wait_until_succeeds(f"findmnt -no SOURCE /mnt/{d} | grep -qx {d}")
    nas.fail("test -e /tank -o -e /mnt/tank/iso -o -e /mnt/tank/garage")
    nas.succeed("zfs get -Hpo name,property,value mountpoint -t filesystem | diff /root/mountpoints -")

curl = "curl -sk --resolve '*:443:10.1.25.21'"

with subtest("the services have their secrets and run while OpenBao is sealed"):
    nas.succeed("! test -e /run/secrets/caddy-desec-env")
    for s in ("caddy-desec-env", "rustfs-env", "zot-htpasswd", "zot-session-keys.json", "zot-oidc.json", "openbao-backup-env"):
        nas.succeed(f"test -s /run/secrets/rendered/{s}")
    nas.succeed("stat -Lc '%U %a' /run/secrets/rendered/zot-oidc.json | grep -qx 'zot 400'")
    for s in ("rustfs", "caddy", "zot", "nfs-server", "frr", "coolercontrold"):
        nas.wait_for_unit(f"{s}.service", timeout=180)
    for url in ("https://s3.greyrock.io/health/ready", "https://registry.greyrock.io/v2/_catalog"):
        peer.wait_until_succeeds(f"{curl} -f {url}", timeout=120)
    nas.fail("curl -sf http://10.1.25.21:8200/v1/sys/health")

with subtest("OpenBao waits for the unlocker, then opens the old data"):
    nas.sleep(30)
    print(nas.succeed("systemctl show openbao -p NRestarts -p ActiveState"))
    peer.succeed("systemctl start openbao")
    nas.wait_until_succeeds("curl -sf http://10.1.25.21:8200/v1/sys/health", timeout=120)
    R = f"BAO_ADDR=http://10.1.25.21:8200 BAO_TOKEN={init['root_token']}"
    nas.wait_until_succeeds(f"{R} bao kv get -field=token kv/hosts/someone/app | grep -qx old")
    print(nas.succeed(f"{R} bao audit list -detailed"))
    nas.succeed(f"tail -n 10 {APPS}/openbao/audit/audit.log | grep -q hosts/someone/app")

with check("Caddy: the deployed configuration asks deSEC for the challenge and does not hold the token"):
    caddy = nas.succeed("systemctl show -p ExecStart --value caddy | grep -o '/nix/store/[^ ;]*/bin/caddy' | head -n 1").strip()
    adapted = nas.succeed(
        f"DESEC_TOKEN=secret-x GTS_EAB_KID=kid GTS_EAB_HMAC=eA {caddy} adapt --adapter caddyfile --config /etc/caddy-as-deployed 2>/dev/null"
    )
    assert "secret-x" not in adapted
    policy = next(p for p in json.loads(adapted)["apps"]["tls"]["automation"]["policies"] if p.get("subjects") == ["*.greyrock.io"])
    issuer = policy["issuers"][0]
    assert issuer["ca"] == "https://dv.acme-v02.api.pki.goog/directory", issuer["ca"]
    assert issuer["challenges"]["dns"] == {
        "provider": {"name": "desec", "token": "{env.DESEC_TOKEN}"},
        "resolvers": ["1.1.1.1", "1.0.0.1"],
        "propagation_delay": 300 * 10**9,
        "propagation_timeout": -1,
    }, issuer["challenges"]

with check("Caddy: OpenBao with the client's address, zot"):
    peer.wait_until_succeeds(f"{curl} -f https://bao.greyrock.io/v1/sys/health")

    def login(name):
        role = nas.succeed(f"{R} bao read -field=role_id auth/approle/role/{name}/role-id").strip()
        sid = nas.succeed(f"{R} bao write -f -field=secret_id auth/approle/role/{name}/secret-id").strip()
        return f"{curl} -o /dev/null -w '%{{http_code}}' -d '{{\"role_id\":\"{role}\",\"secret_id\":\"{sid}\"}}' https://bao.greyrock.io/v1/auth/approle/login"

    cidr = "10.1.20.0/24"
    nas.succeed(f"{R} bao write auth/approle/role/peer token_policies=default secret_id_bound_cidrs={cidr} token_bound_cidrs={cidr}")
    assert peer.succeed(login("peer")) == "200", "an AppRole bound to a host's own address does not work through Caddy"
    assert peer.succeed(login("nas")) != "200", "an AppRole bound to the NAS works from another host"
    assert peer.succeed(login("nas") + " -H 'X-Forwarded-For: 10.1.25.21'") != "200", "a client can forge its address"
    # The unit is up before zot listens.
    peer.wait_until_succeeds(f"{curl} https://registry.greyrock.io/v2/_catalog | grep repositories", timeout=60)
    peer.fail("curl -s -m 3 http://10.1.25.21:8200/v1/sys/health")
    peer.succeed("curl -sf http://10.1.20.12:9201/v1/sys/metrics?format=prometheus | grep vault_core_unsealed")

RC = "RC_HOST_root=http://rustfsroot:rustfsrootsecret@127.0.0.1:9000 rc"


def s3(user, secret, args, path, url="http://127.0.0.1:9000"):
    # The HTTP status of a signed request; the body goes to /tmp/body.
    return nas.succeed(
        f"curl -sk -o /tmp/body -w '%{{http_code}}' --aws-sigv4 aws:amz:us-east-1:s3 -u {user}:{secret} {args} '{url}/{path}'"
    ).strip()


def root(args, path, **kw):
    return s3("rustfsroot", "rustfsrootsecret", args, path, **kw)


def oidc_login(groups):
    # As a browser does it, cookies included. Returns the temporary key the Console gets, or RustFS's answer without one.
    head = peer.succeed(f"rm -f /tmp/jar; {curl} -c /tmp/jar -D - -o /dev/null https://rustfs.greyrock.io/rustfs/admin/v3/oidc/authorize/default")
    fields = dict(line.split(": ", 1) for line in head.replace("\r", "").splitlines() if ": " in line)
    fields = {k.lower(): v for k, v in fields.items()}
    assert fields["location"].startswith("https://auth.greyrock.io/authorize?"), head
    assert fields["set-cookie"].startswith("rustfs_oidc_state="), head
    back = peer.succeed(
        f"curl -sk --resolve auth.greyrock.io:443:10.1.20.23 -o /dev/null -w '%{{redirect_url}}' '{fields['location']}&groups={groups}'"
    )
    assert back.startswith("https://rustfs.greyrock.io/rustfs/admin/v3/oidc/callback/default?"), back
    answer = peer.succeed(f"{curl} -b /tmp/jar -i '{back}'")
    location = next((v for v in answer.replace("\r", "").splitlines() if v.lower().startswith("location: ")), None)
    if location is None:
        return None, answer
    return dict(urllib.parse.parse_qsl(location.split("#", 1)[1])), answer


with check("RustFS through Caddy"):
    nas.wait_until_succeeds("curl -sf http://127.0.0.1:9000/health/ready", timeout=120)
    print(nas.succeed(f"{RC} admin info disk root; journalctl -u rustfs --no-pager | tail -n 40"))
    peer.succeed(f"{curl} -f https://s3.greyrock.io/health/ready")
    peer.succeed(f"{curl} -f https://rustfs.greyrock.io/rustfs/console/ | grep -i '<html'")
    nas.succeed(f"{RC} bucket create root/first")
    nas.succeed("head -c 20M /dev/urandom >/tmp/big")
    site = "https://s3.greyrock.io"
    assert root("-T /tmp/big", "first/big", url=site) == "200"
    assert root("", "first/big", url=site) == "200"
    nas.succeed("cmp /tmp/big /tmp/body")
    remote = f":s3,provider=Other,endpoint='{site}',force_path_style=true,region=us-east-1,access_key_id=rustfsroot,secret_access_key=rustfsrootsecret:first"
    nas.succeed(f"rclone copyto --no-check-certificate --s3-upload-cutoff 5M --s3-chunk-size 5M /tmp/big \"{remote}/parts\"")
    nas.succeed(f"rclone cat --no-check-certificate \"{remote}/parts\" | cmp - /tmp/big")
    idle_since = time.monotonic()

with check("RustFS policies and old versions"):
    setup = f"OP_SERVICE_ACCOUNT_TOKEN=good {R} {RC.removesuffix(' rc')} rustfs-setup"
    # Without a login it can't tell whether a key exists, and makes none.
    for name, place, wrong in (
        ("kopiur", "op://Kubernetes/rustfs-s3-kopiur", setup.replace("good", "wrong")),
        ("restic-todds-desktop", "kv/workstation/rustfs-s3-restic-todds-desktop", setup.replace(init["root_token"], "wrong")),
    ):
        out = nas.fail(f"{wrong} create {name} 2>&1")
        assert f"cannot tell whether {place} holds a key" in out, out
        nas.fail(f"{RC} admin user info root {name}")
    nas.succeed(f"{setup} create kopiur")
    nas.fail(f"{RC} bucket version info root/cnpg")
    print(nas.succeed(f"{setup} create && {setup} protect"))
    stub = "/var/lib/op-stub/Kubernetes/rustfs-s3-"

    def item(name):
        fields = json.loads(nas.succeed(f"cat {stub}{name}"))["fields"]
        values = {f["label"]: f["value"] for f in fields}
        assert len(values) == len(fields) and values["access_key_id"] == name, fields
        return values

    kopiur = ("kopiur", item("kopiur")["secret_access_key"])
    offsite = ("offsite-sync-cnpg", item("offsite-sync-cnpg")["secret_access_key"])
    record = "issuer: RustFS on nas\nname: kopiur\nused_by: kopiur, buckets: kopiur"
    assert item("kopiur")["notesPlain"] == record
    desktop = f"{R} bao kv get -field=secret_access_key kv/workstation/rustfs-s3-restic-todds-desktop"
    restic = ("restic-todds-desktop", nas.succeed(desktop).strip())
    # Once more: the same keys and rules, and the records are right again.
    nas.succeed(f"sed -i 's/RustFS on nas/x/' {stub}kopiur")
    nas.succeed(f"{R} bao kv metadata put -custom-metadata=name=x kv/workstation/rustfs-s3-restic-todds-desktop")
    nas.succeed(f"{setup} create")
    nas.succeed(f"{setup} protect")
    assert item("kopiur")["secret_access_key"] == kopiur[1] and item("kopiur")["notesPlain"] == record
    assert nas.succeed(desktop).strip() == restic[1]
    assert s3(*restic, "", "restic-todds-desktop/?list-type=2") == "200"
    nas.succeed(f"{R} bao kv metadata get kv/workstation/rustfs-s3-restic-todds-desktop | grep -E 'name:restic-todds-desktop( |\\])'")
    # An item without a key, as when a field was renamed by hand, is not taken for a missing one.
    nas.succeed(f"cp {stub}kopiur /root/item; sed -i 's/secret_access_key/old/' {stub}kopiur")
    nas.fail(f"{setup} create kopiur")
    # Nor does a user get a new key because its item is gone: the old key may be in use.
    nas.succeed(f"rm {stub}kopiur")
    out = nas.fail(f"{setup} create kopiur 2>&1")
    assert "user kopiur exists" in out, out
    nas.succeed(f"! test -e {stub}kopiur; mv /root/item {stub}kopiur")
    assert s3(*kopiur, "", "kopiur/?list-type=2") == "200"
    nas.fail(f"{setup} create 'kopiu.'")
    assert root("", "kritika-cache/?lifecycle") == "200"
    rules = nas.succeed("cat /tmp/body")
    assert rules.count("<Rule>") == 1 and "<Days>3</Days>" in rules, rules
    assert root("", "kopiur/?lifecycle") == "200"
    rules = nas.succeed("cat /tmp/body")
    assert rules.count("<Rule>") == 1 and "<Status>Enabled</Status>" in rules and "<NoncurrentDays>7</NoncurrentDays>" in rules, rules
    nas.succeed("rustfs-setup policy kopiur | grep -q kopiur")
    nas.fail("rustfs-setup policy 'kop.*'")
    assert s3(*kopiur, "-T /etc/hosts", "kopiur/o") == "200"
    assert s3(*kopiur, "", "kopiur/?list-type=2") == "200"
    assert s3(*kopiur, "-X DELETE", "kopiur/o") == "204"
    assert s3(*kopiur, "", "kopiur/o") == "404"
    assert root("", "kopiur/?versions&prefix=o") == "200"
    version = nas.succeed("grep -oE '<Version>.*</Version>' /tmp/body | grep -oE '<VersionId>[^<]+' | head -n 1 | cut -d'>' -f2").strip()
    assert s3(*kopiur, "-X DELETE", f"kopiur/o?versionId={version}") == "403"
    assert s3(*kopiur, "-X DELETE -H 'x-rustfs-force-delete: true'", "kopiur/o") == "403"
    assert s3(*kopiur, "-X PUT -d '<VersioningConfiguration><Status>Suspended</Status></VersioningConfiguration>'", "kopiur/?versioning") == "403"
    assert s3(*kopiur, "-X DELETE", "kopiur/?lifecycle") == "403"
    assert s3(*kopiur, "", "cnpg/?list-type=2") == "403"
    assert s3(*kopiur, "-T /etc/hosts", "cnpg/o") == "403"
    nas.succeed(f"{RC} undo root/kopiur/o")
    assert s3(*kopiur, "", "kopiur/o") == "200"
    assert root("-T /etc/hosts", "cnpg/o") == "200"
    assert s3(*offsite, "", "cnpg/o") == "200"
    assert s3(*offsite, "-T /etc/hosts", "cnpg/p") == "403"
    assert s3(*offsite, "-X DELETE", "cnpg/o") == "403"
    assert s3("nobody", "nobodysecret", "", "cnpg/o") == "403"
    nas.succeed("curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:9000/cnpg/ | grep -qx 403")

with check("NFS"):
    peer.succeed("mkdir -p /m /p; mount -t nfs -o nfsvers=4.2 10.1.20.12:/mnt/tank/media /m || (dmesg | tail -n 5; exit 1)")
    peer.succeed("grep -q film /m/film; echo x >/m/new")
    nas.succeed("stat -c %u:%g /mnt/tank/media/new | grep -qx 2000:2000")
    peer.succeed("mount -t nfs -o nfsvers=4.2 10.1.20.12:/mnt/tank/apps/paperless /p; echo x >/p/new")
    nas.succeed("stat -c %u:%g /mnt/tank/apps/paperless/new | grep -qx 2001:2001")
    peer.fail("curl -s -m 3 --interface 10.1.20.99 telnet://10.1.20.12:2049 </dev/null")
    peer.fail("timeout 20 mount -t nfs -o nfsvers=3 10.1.20.12:/mnt/tank/media /mnt")

with check("BGP"):
    peer.wait_until_succeeds("vtysh -c 'show bgp ipv4 unicast json' | jq -e '.routes[\"10.1.25.21/32\"]'", timeout=120)

with check("OpenBao snapshot"):
    nas.succeed("systemctl start openbao-backup")
    peer.succeed("age -d -i /etc/backup-age.key /var/lib/b2/home-ops-openbao-backups/nas-*.snap.age | tar tz | grep state.bin")
    m = nas.succeed("curl -s http://10.1.20.12:9100/metrics")
    for k in ("openbao_snapshot_last_success_timestamp_seconds", "openbao_snapshot_last_size_bytes", "openbao_unseal_tls_not_after_seconds"):
        assert f"\n{k} " in m, k

with check("audit rotation"):
    nas.succeed("$(systemctl show -P ExecStart logrotate | grep -o '/nix/store/[^ ]*/bin/logrotate' | head -n 1) -f /etc/logrotate.conf")
    print(nas.succeed(f"ls -la {APPS}/openbao/audit"))
    nas.succeed(f"ls {APPS}/openbao/audit | grep -qE '^audit-[0-9-]{{10}}\\.log\\.gz$'")
    nas.succeed(f"{R} bao kv get kv/hosts/someone/app >/dev/null; test -s {APPS}/openbao/audit/audit.log")

with check("snapshots and scrub metric"):
    nas.succeed("systemctl start sanoid")
    for d in ("tank/media", "tank/apps"):
        nas.wait_until_succeeds(f"zfs list -Ht snapshot -o name {d} | grep autosnap", timeout=60)
    nas.fail("zfs list -Ht snapshot -o name tank/iso | grep autosnap")
    nas.succeed("zpool scrub -w tank; systemctl start zfs-scrub-metric; curl -s http://10.1.20.12:9100/metrics | grep zfs_scrub_last_end_timestamp_seconds{zpool=\\\"tank\\\"}")

with check("fans"):
    nas.wait_until_succeeds("systemctl is-active cc-plugin-custom-device", timeout=60)
    print(nas.succeed("journalctl -u coolercontrold -u cc-plugin-custom-device --no-pager | tail -n 60"))
    nas.wait_until_succeeds("journalctl -u coolercontrold | grep -q 38130835345f24d77ffcfffbf08825cf3518e7694ec494cd33ce00207cdf74b4", timeout=60)
    # CoolerControl reads the fans too. A read of its own that overlaps the set puts the old duties back in the cache for 2 s.
    nas.wait_until_succeeds("fan rpm 3 | grep -x 1300", timeout=30)
    nas.succeed("fan set 2 50")
    nas.wait_until_succeeds("fan duty 2 | grep -x 50", timeout=10)
    peer.succeed(f"{curl} https://coolercontrol.greyrock.io/ | grep -i '<html'")

with check("an upload through Caddy after a long silence"):
    # Longer than RustFS's default for an idle connection (75 s), shorter than Caddy's (2 minutes). The checks since then used
    # RustFS only directly, so this is mostly time that has already passed.
    nas.sleep(int(max(0, 100 - (time.monotonic() - idle_since))))
    assert root("-T /tmp/big", "first/later", url=site) == "200"

with check("RustFS login through Pocket ID"):
    nas.succeed(
        f"{RC} admin group add root rustfs-admins; {RC} admin policy attach root consoleAdmin --group rustfs-admins",
    )
    key, answer = oidc_login("rustfs-admins,other")
    assert key is not None and "sessionToken" in key, answer
    host_url = "http://{}:{}@127.0.0.1:9000?session_token={}".format(
        *(urllib.parse.quote(key[k], safe="") for k in ("accessKey", "secretKey", "sessionToken"))
    )
    nas.succeed(f"RC_HOST_oidc='{host_url}' rc admin service-account create oidc trialkey000 trialsecret00000 --user kopiur")
    assert s3("trialkey000", "trialsecret00000", "-T /etc/hosts", "kopiur/by-key") == "200"
    assert s3("trialkey000", "trialsecret00000", "", "cnpg/") == "403"
    nas.succeed("systemctl restart rustfs")
    nas.wait_until_succeeds("curl -sf http://127.0.0.1:9000/health/ready", timeout=120)
    assert s3("trialkey000", "trialsecret00000", "", "kopiur/by-key") == "200"
    # Right after the start RustFS may not know the provider yet: first the group's login again, then one without the group.
    assert oidc_login("rustfs-admins")[0] is not None
    other, answer = oidc_login("other")
    if other is None:
        assert "OIDC policy mapping did not resolve to current policies" in answer, answer
    else:
        url = "http://{}:{}@127.0.0.1:9000?session_token={}".format(
            *(urllib.parse.quote(other[k], safe="") for k in ("accessKey", "secretKey", "sessionToken"))
        )
        nas.fail(f"RC_HOST_oidc='{url}' rc object list oidc/kopiur/")
        nas.fail(f"RC_HOST_oidc='{url}' rc admin user ls oidc")

with check("RustFS with a disk missing"):
    assert root("-T /tmp/big", "first/before") == "200"
    # As a disk that is gone: the unit must not mount it again.
    nas.succeed("systemctl mask --runtime mnt-rustfs-3.mount; umount -l /mnt/rustfs/3")
    for when in ("running", "restarted"):
        assert root("", "first/before") == "200", when
        nas.succeed("cmp /tmp/big /tmp/body")
        assert root("-T /tmp/big", f"first/{when}") == "200", when
        if when == "running":
            nas.succeed("systemctl restart rustfs")
            nas.wait_until_succeeds("curl -sf http://127.0.0.1:9000/health/ready", timeout=120)
    nas.fail("mountpoint /mnt/rustfs/3")
    nas.succeed("test $(find /mnt/rustfs/3 | wc -l) = 1; stat -c '%U %a' /mnt/rustfs/3 | grep -qx 'root 0'")
    nas.succeed("systemctl unmask --runtime mnt-rustfs-3.mount; systemctl daemon-reload; systemctl start mnt-rustfs-3.mount; mountpoint /mnt/rustfs/3")
    # Refused until RustFS has noticed that the disk is back.
    nas.wait_until_succeeds(f"{RC} admin heal start root", timeout=180)
    for o in ("running", "restarted"):
        nas.wait_until_succeeds(f"test -e /mnt/rustfs/3/first/{o}/xl.meta", timeout=180)
    nas.succeed("umount -l /mnt/rustfs/0; umount -l /mnt/rustfs/1")
    assert root("", "first/running") == "200"
    nas.succeed("cmp /tmp/big /tmp/body")
    nas.succeed("systemctl stop rustfs; systemctl start mnt-rustfs-0.mount mnt-rustfs-1.mount; systemctl start rustfs")

with check("RustFS without disks, the trial"):
    nas.succeed(
        "systemctl stop rustfs; cp /etc/rustfs-trial.service /run/systemd/system/; systemctl daemon-reload; systemctl start rustfs-trial",
    )
    nas.wait_until_succeeds("curl -sf http://127.0.0.1:9000/health/ready", timeout=120)
    nas.succeed("stat -c '%U %a' /var/lib/rustfs-trial | grep -qx 'rustfs 700'")
    nas.succeed(f"{RC} bucket create root/trial")
    assert root("-T /etc/hosts", "trial/o") == "200"
    assert root("", "kopiur/?list-type=2") == "404"
    nas.succeed(f"{RC} admin group add root rustfs-admins; {RC} admin policy attach root consoleAdmin --group rustfs-admins")
    key, answer = oidc_login("rustfs-admins")
    assert key is not None and "sessionToken" in key, answer
    nas.succeed("systemctl stop rustfs-trial; systemctl start rustfs")

print(nas.succeed("systemctl --failed --no-pager || true"))
assert not failures, "\n".join(failures)
