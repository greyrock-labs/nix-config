# The two DHCP nodes as they are in the end: starting, BIND's zones, and the names Kea writes.

with subtest("first-boot-waits: nothing starts without its keys, and all of it starts when they come"):
    boot(services, client, dhcp1, dhcp2)
    for node in (dhcp1, dhcp2):
        node.wait_until_succeeds("journalctl -u kea-dhcp4-server | grep 'waiting for /var/lib/kea/kea-dhcp4.conf'")
        node.fail("pgrep -x named")
        node.fail("pgrep -x kea-dhcp4")
        write_keys(node)
        write_token(node)
    for node in (dhcp1, dhcp2):
        for unit in ("bind", "kea-dhcp4-server", "kea-dhcp-ddns-server", "kea-sync"):
            node.wait_for_unit(unit)
    dhcp1.wait_until_succeeds("test -s /var/lib/dns-static/applied.json")
    wait_pair(dhcp1, dhcp2)

with subtest("static: every name of the list, on both, with its PTR"):
    assert len(STATIC) == 28
    wait_for("dhcp2 has the zones", lambda: equal_serials(dhcp1, dhcp2), 30)
    for node in (dhcp1, dhcp2):
        for name, address in STATIC.items():
            assert dig(node, f"{name}.{INTERNAL}") == [address], name
            reverse = address.startswith("10.1.") or address.startswith("10.255.255.")
            # A name out of the three zones is refused, so it has no short answer either.
            assert dig(node, ptr(address), "PTR") == ([f"{name}.{INTERNAL}."] if reverse else []), name
    before = serials(dhcp1)
    dhcp1.succeed("systemctl restart dns-static")
    dhcp1.succeed("systemctl restart bind")
    dhcp1.wait_for_unit("bind")
    assert serials(dhcp1) == before

with subtest("transfer: a change arrives at once, and only the right key may copy a zone"):
    dhcp1.succeed(
        f"printf 'server 127.0.0.1 5301\\nzone {INTERNAL}\\nupdate add probe.{INTERNAL} 60 A 192.0.2.9\\nsend\\n' | runuser -u named -- nsupdate -k /run/named/session.key"
    )
    wait_for("the change is on dhcp2", lambda: dig(dhcp2, f"probe.{INTERNAL}") == ["192.0.2.9"], 5)
    axfr = f"dig @{OWN['dhcp1']} -p 5301 +onesoa {INTERNAL} AXFR"
    assert "XFR size" in dhcp2.succeed(f"{axfr} -k /var/lib/dns-keys/transfer-dhcp-02.conf")
    assert "Transfer failed" in dhcp2.succeed(axfr)
    assert "Transfer failed" in dhcp2.succeed(f"{axfr} -y hmac-sha256:kea-dhcp-02:{KEYS['kea-dhcp-02']}")
    # Kea's key may not touch what is no address: an alias, or the zone itself.
    refused = dhcp2.fail(
        f"printf 'server {OWN['dhcp1']} 5301\\nzone {INTERNAL}\\nupdate add x.{INTERNAL} 60 CNAME y.{INTERNAL}\\nsend\\n' | nsupdate -y hmac-sha256:kea-dhcp-02:{KEYS['kea-dhcp-02']} 2>&1"
    )
    assert "REFUSED" in refused, refused
    # Nobody else reaches BIND.
    services.fail(f"dig +tries=1 +time=2 @{OWN['dhcp1']} -p 5301 {INTERNAL} SOA")

with subtest("webhook: a signed request from the cluster starts a sync, anything else does not"):
    def hook(source, signature):
        return (
            f"curl -s -m 3 -o /dev/null -w '%{{http_code}}' --interface {source} -H 'X-Hook-Signature: {signature}' "
            f"--data-binary '{{}}' http://{OWN['dhcp2']}:8090/hook"
        )

    signed = services.succeed(f"printf '{{}}' | openssl dgst -sha512 -hmac {WEBHOOK_SECRET} -r | cut -d' ' -f1").strip()
    services.succeed("sed 's/server-a\",/server-b\",/' /etc/netbox.json >/root/netbox.json; mount --bind /root/netbox.json $(readlink -f /etc/netbox.json)")
    assert services.succeed(hook("10.1.20.10", "0")) == "403"
    services.fail(hook("10.1.20.9", signed))
    dhcp2.fail("journalctl -u kea-sync | grep 'sync (webhook)'")
    assert services.succeed(hook("10.1.20.10", signed)) == "202"
    dhcp2.wait_until_succeeds("journalctl -u kea-sync | grep 'sync (webhook): 2 reservations written; config-set'")
    services.succeed("umount $(readlink -f /etc/netbox.json)")
    assert services.succeed(hook("10.1.20.10", signed)) == "202"
    dhcp2.wait_until_succeeds("test $(journalctl -u kea-sync | grep -c 'sync (webhook).*config-set') = 2")
    wait_pair(dhcp1, dhcp2)

with subtest("the exporters answer the cluster"):
    for port, metric in ((9547, "kea_dhcp4"), (9119, "bind_up 1")):
        for node in ("dhcp1", "dhcp2"):
            services.wait_until_succeeds(f"curl -sf --interface 10.1.20.10 http://{OWN[node]}:{port}/metrics | grep -q '^{metric}'")
    print(services.succeed(f"curl -sf --interface 10.1.20.10 http://{OWN['dhcp1']}:9547/metrics | grep -v '^#' | cut -d'{{' -f1 | sort | uniq -c"))

with subtest("kea-reserved: a device that sends no name gets NetBox's, and a lease of a week"):
    desktop = Device("desktop-a", "02:00:00:00:10:50", 10)
    kind, address, seconds, _, t1 = desktop.ask()
    assert (address, seconds, int(t1, 16)) == ("10.1.10.50", "604800", 14400), desktop.last()
    wait_name("desktop-a", "10.1.10.50")

with subtest("kea-add, kea-renew: an unreserved device registers the name it sends"):
    phone = Device("phone", "02:00:00:00:00:01", 10, "phone")
    _, phone_address, seconds, _, t1 = phone.ask()
    assert (seconds, int(t1, 16)) == ("28800", 14400), phone.last()
    wait_name("phone", phone_address)
    dhcid = dig(dhcp1, f"phone.{INTERNAL}", "DHCID")
    assert dhcid
    phone.renew()
    time.sleep(3)
    assert has_name(dhcp1, "phone", phone_address) and dig(dhcp1, f"phone.{INTERNAL}", "DHCID") == dhcid

with subtest("kea-expire: the name goes with the lease"):
    sensor = Device("sensor", "02:00:00:00:00:02", 50, "sensor")
    _, sensor_address, seconds, *_ = sensor.ask()
    assert seconds == "40", sensor.last()
    wait_name("sensor", sensor_address)
    sensor.stop()
    for node in (dhcp1, dhcp2):
        wait_for(f"sensor is gone on {node.name}", lambda: no_name(node, "sensor", sensor_address), 90)

with subtest("kea-conflict: nobody takes a static name or another device's"):
    before = dig(dhcp1, f"unleashed.{INTERNAL}", extra="+noall +answer")
    thief = Device("thief", "02:00:00:00:00:03", 10, "unleashed")
    second = Device("second", "02:00:00:00:00:04", 10, "desktop-a")
    taken = [thief.ask()[1], second.ask()[1]]
    for name in ("unleashed", "desktop-a"):
        dhcp1.wait_until_succeeds(f"journalctl -u bind | grep 'update unsuccessful: {name}.{INTERNAL}/'", timeout=30)
    time.sleep(3)
    assert dig(dhcp1, f"unleashed.{INTERNAL}", extra="+noall +answer") == before
    assert has_name(dhcp1, "desktop-a", "10.1.10.50")
    for address in taken:
        assert dig(dhcp1, ptr(address), "PTR") == [], address
    print(dhcp1.succeed("journalctl -u kea-dhcp-ddns-server -o cat | tail -n 40"))

with subtest("static: a name Kea holds becomes static, and a PTR that went comes back"):
    # Both as they are after a device with a lease has joined the list.
    key = f"nsupdate -y hmac-sha256:kea-dhcp-01:{KEYS['kea-dhcp-01']}"
    address = STATIC["unleashed"]
    dhcid = dig(dhcp1, f"desktop-a.{INTERNAL}", "DHCID")[0].replace(" ", "")
    dhcp1.succeed(
        f"printf 'server {OWN['dhcp1']} 5301\nzone {INTERNAL}\nupdate add unleashed.{INTERNAL} 300 DHCID {dhcid}\nsend\n"
        f"zone {REVERSE}\nupdate delete {ptr(address)} PTR\nsend\n' | {key}"
    )
    assert not has_name(dhcp1, "unleashed", address)
    dhcp1.succeed("systemctl start dns-static")
    assert has_name(dhcp1, "unleashed", address) and dig(dhcp1, f"unleashed.{INTERNAL}", "DHCID") == []
    dhcp1.succeed("systemctl is-active dns-static.timer")

with subtest("kea-lost-update: a name that could not be written comes with the next renewal"):
    # Refused updates of the subtest before count as failed too.
    failed = "journalctl -u kea-dhcp-ddns-server | grep -cE 'DHCP_DDNS_ADD_FAILED'"
    before = int(dhcp1.succeed(failed))
    dhcp1.succeed("systemctl stop bind")
    late = Device("late", "02:00:00:00:00:05", 10, "late")
    late_address = late.ask()[1]
    wait_for("the update for late fails", lambda: int(dhcp1.succeed(failed)) > before, 60)
    dhcp1.succeed("systemctl start bind")
    assert dig(dhcp1, f"late.{INTERNAL}") == []
    late.renew()
    wait_name("late", late_address)

with subtest("reinstall: dhcp-01 takes its zones back, and does not start without them"):
    # The one setting of the first install is off by then.
    dhcp1.succeed("/run/current-system/specialisation/installed/bin/switch-to-configuration test")
    dhcp1.wait_for_unit("bind")
    wait_for("equal serials", lambda: equal_serials(dhcp1, dhcp2), 30)
    wait_pair(dhcp1, dhcp2)
    before = serials(dhcp1), [dig(dhcp1, f"{n}.{INTERNAL}", k) for n in ("phone", "late", "desktop-a") for k in ("A", "DHCID")]
    dhcp1.succeed("systemctl stop bind; rm -r /var/lib/named/*")
    dhcp1.succeed("systemctl start bind")
    after = serials(dhcp1), [dig(dhcp1, f"{n}.{INTERNAL}", k) for n in ("phone", "late", "desktop-a") for k in ("A", "DHCID")]
    assert after == before, (before, after)
    dhcp2.succeed("systemctl stop bind")
    dhcp1.succeed("systemctl stop bind; rm -r /var/lib/named/*")
    dhcp1.fail("systemctl start bind")
    dhcp1.fail("pgrep -x named")
    dhcp2.succeed("systemctl start bind")
    wait_for("BIND starts by itself", lambda: dhcp1.execute("pgrep -x named")[0] == 0, 60)
    dhcp1.wait_for_unit("bind")
    assert serials(dhcp1) == before[0]
    # A damaged file counts as lost.
    dhcp1.succeed(f"systemctl stop bind; truncate -s 60 /var/lib/named/{INTERNAL}.zone; systemctl start bind")
    assert serials(dhcp1) == before[0]
    # So does a damaged journal.
    dhcp1.succeed(f"systemctl stop bind; head -c 4096 /dev/urandom >/var/lib/named/{INTERNAL}.zone.jnl; systemctl start bind")
    assert serials(dhcp1) == before[0]
    # dhcp-01 does not reboot itself while its partner lacks one of the zones.
    dhcp1.succeed("/etc/reboot-check-bind-peer")
    dhcp1.succeed("systemctl stop bind")
    dhcp2.succeed(f"systemctl stop bind; rm /var/lib/named/{REVERSE}.zone*; systemctl start bind")
    assert f"for {REVERSE}" in dhcp1.fail("/etc/reboot-check-bind-peer")
    dhcp1.succeed("systemctl start bind")
    dhcp2.succeed("systemctl restart bind")
    wait_for("equal serials", lambda: equal_serials(dhcp1, dhcp2), 90)
    # A write still reaches the copy: the serials go on from where they were.
    dhcp1.succeed(
        f"printf 'server 127.0.0.1 5301\\nzone {INTERNAL}\\nupdate delete probe.{INTERNAL}\\nsend\\n' | runuser -u named -- nsupdate -k /run/named/session.key"
    )
    wait_for("the change is on dhcp2", lambda: dig(dhcp2, f"probe.{INTERNAL}") == [], 10)

with subtest("failover: dhcp-02 serves alone, and the names stay"):
    # At once after the zones were written: they have to be on the disk.
    dhcp1.crash()
    # The standby takes over only once the primary has left five clients without an answer for more than five seconds.

    def taken_over():
        services.succeed("python3 /etc/unanswered.py")
        time.sleep(3)
        return state(dhcp2)[0] == "partner-down"

    wait_for("dhcp2 takes over", taken_over)
    phone.renew(60)
    assert phone.last()[3] == "10.1.20.30", phone.last()
    assert has_name(dhcp2, "phone", phone_address)
    boot(dhcp1)
    wait_pair(dhcp1, dhcp2)
    dhcp1.wait_for_unit("bind")
    assert has_name(dhcp1, "phone", phone_address)
    same_leases(dhcp1, dhcp2)

with subtest("no-openbao: after a power cut both start from their disks, with NetBox and OpenBao away"):
    dhcp1.crash()
    dhcp2.crash()
    services.succeed("systemctl stop netbox")
    boot(dhcp1, dhcp2)
    wait_pair(dhcp1, dhcp2)
    for node in (dhcp1, dhcp2):
        node.fail("systemctl is-active kea-sync")
        assert has_name(node, "phone", phone_address)
        assert dig(node, f"unleashed.{INTERNAL}") == [STATIC["unleashed"]]
    tablet = Device("tablet", "02:00:00:00:00:06", 10, "tablet")
    wait_name("tablet", tablet.ask()[1])
    print(dhcp1.succeed("systemd-analyze blame | head -n 5; ls -la /run/kea /var/lib/dns-keys"))
