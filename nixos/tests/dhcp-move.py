# Kea moves from dns1 and dns2 to dhcp1 and dhcp2, a move that the plan no longer has (docs/servers/dns-redesign-plan/built.md).
# "Task 6" below is that earlier plan's.


def switch(node, config=None):
    """Deploy one of the node's configurations, as comin does."""
    path = f"/specialisation/{config}" if config else ""
    node.succeed(f"/run/booted-system{path}/bin/switch-to-configuration test >&2")


def has_address(node, address):
    return bool(node.succeed(f"ip -4 -o addr show dev eth1 to {address}/32"))


def gone(node, address):
    """Task 6's two checks: not on the interface, and nobody answers for it."""
    assert not has_address(node, address)
    services.fail(f"arping -c 3 -I eth1 {address}")


def renews(server=None):
    for device in devices:
        last = device.renew()
        assert server in (None, last[3]), last


def maintenance(stays, leaves):
    kea(stays, "ha-maintenance-start")
    assert state(stays)[0] == "partner-in-maintenance", state(stays)
    assert state(leaves)[0] == "in-maintenance", state(leaves)


with subtest("the pair as it is today, and the new nodes without Kea"):
    boot(services, client)
    boot(dhcp1, dhcp2)
    for node in (dhcp1, dhcp2):
        write_keys(node)
        switch(node, "idle")
        write_token(node)
    boot(dns1, dns2)
    for node in (dns1, dns2):
        write_token(node)
    wait_pair(dns1, dns2)
    for node, address in ((dhcp1, "10.1.20.29"), (dhcp2, "10.1.20.30")):
        node.wait_for_unit("kea-sync")
        node.wait_until_succeeds("test -s /var/lib/kea/kea-dhcp4.conf")
        node.fail("systemctl cat kea-dhcp4-server")
        assert not has_address(node, address)
    devices = [
        Device("server-a", "02:00:00:00:20:50", 20),
        Device("desktop-a", "02:00:00:00:10:50", 10),
        Device("phone", "02:00:00:00:00:01", 10, "phone"),
    ]
    for device in devices:
        device.ask()
    same_leases(dns1, dns2)

with subtest("both machines of a place have the same configuration, but for the interface's name"):
    for old, new in ((dns1, dhcp1), (dns2, dhcp2)):
        one, other = (json.loads(node.succeed("cat /var/lib/kea/kea-dhcp4.conf")) for node in (old, new))
        assert one == other

with subtest("conflict: dhcp2 does not use an address that dns2 has"):
    dns2.succeed("ip -s neigh flush all >/dev/null")
    dhcp2.execute("timeout 60 /run/booted-system/specialisation/moved/bin/switch-to-configuration test >&2")
    dhcp2.wait_until_succeeds("journalctl -u kea-dhcp4-server | grep 'waiting for 10.1.20.30 on eth1'")
    print(dhcp2.succeed("journalctl -u systemd-networkd -o cat | tail -n 15; ip -4 addr show dev eth1"))
    assert not has_address(dhcp2, "10.1.20.30")
    dhcp2.fail("pgrep -x kea-dhcp4")
    assert state(dns2) == ("hot-standby", "hot-standby", True)
    renews()
    kea(dns1, "ha-maintenance-start")
    switch(dns2, "idle")
    assert not has_address(dns2, "10.1.20.30")
    # systemd-networkd goes on probing and takes the address by itself.
    wait_for("dhcp2 has the address", lambda: has_address(dhcp2, "10.1.20.30"), 30)
    # Faster than dns1 could notice that dns2 was gone, so both stay in maintenance. That is why task 6 waits for
    # `partner-down` before the new server gets the address; this is the way out.
    wait_state(dhcp2, "in-maintenance", 60)
    assert state(dns1)[0] == "partner-in-maintenance", state(dns1)
    kea(dns1, "ha-maintenance-cancel")
    wait_pair(dns1, dhcp2)
    kea(dns1, "ha-maintenance-start")
    switch(dhcp2, "idle")
    gone(dhcp2, "10.1.20.30")
    wait_state(dns1, "partner-down", 60)
    switch(dns2)
    wait_pair(dns1, dns2)

with subtest("move-back, after the maintenance has begun"):
    maintenance(dns1, dns2)
    renews("10.1.20.29")
    kea(dns1, "ha-maintenance-cancel")
    wait_pair(dns1, dns2)

with subtest("release, and move-back after the address was given up"):
    maintenance(dns1, dns2)
    switch(dns2, "idle")
    wait_state(dns1, "partner-down", 30)
    gone(dns2, "10.1.20.30")
    dns2.fail("systemctl cat kea-dhcp4-server")
    renews("10.1.20.29")
    switch(dns2)
    wait_pair(dns1, dns2)
    same_leases(dns1, dns2)

with subtest("the one that stays fails while it is alone: it comes back by itself, with its leases"):
    maintenance(dns1, dns2)
    switch(dns2, "idle")
    wait_state(dns1, "partner-down", 30)
    before = leases(dns1)
    dns1.crash()
    boot(dns1)
    wait_state(dns1, "partner-down")
    assert leases(dns1).keys() == before.keys()
    renews("10.1.20.29")
    # Only now, so that all of it came from its own disk.
    write_token(dns1)
    switch(dns2)
    wait_pair(dns1, dns2)

with subtest("move-back, while the new server copies"):
    maintenance(dns1, dns2)
    switch(dns2, "idle")
    wait_state(dns1, "partner-down", 30)
    gone(dns2, "10.1.20.30")
    switch(dhcp2, "moved")
    wait_for("dhcp2's Kea runs", lambda: state(dhcp2), 30)
    assert has_address(dhcp2, "10.1.20.30") and state(dhcp2)[0] in ("waiting", "syncing", "ready"), state(dhcp2)
    switch(dhcp2, "idle")
    gone(dhcp2, "10.1.20.30")
    switch(dns2)
    wait_pair(dns1, dns2)
    same_leases(dns1, dns2)

with subtest("move: 10.1.20.30 from dns2 to dhcp2"):
    maintenance(dns1, dns2)
    renews("10.1.20.29")
    switch(dns2, "idle")
    wait_state(dns1, "partner-down", 30)
    gone(dns2, "10.1.20.30")
    renews("10.1.20.29")
    switch(dhcp2, "moved")
    wait_for("dhcp2 has the address", lambda: has_address(dhcp2, "10.1.20.30"), 30)
    wait_pair(dns1, dhcp2)
    renews("10.1.20.29")
    same_leases(dns1, dhcp2)

with subtest("move-back in the second move, after the address was given up"):
    maintenance(dhcp2, dns1)
    switch(dns1, "idle")
    wait_state(dhcp2, "partner-down", 30)
    gone(dns1, "10.1.20.29")
    switch(dns1)
    wait_pair(dns1, dhcp2)
    same_leases(dhcp2, dns1)

with subtest("move-back in the second move, while the new server copies"):
    maintenance(dhcp2, dns1)
    switch(dns1, "idle")
    wait_state(dhcp2, "partner-down", 30)
    gone(dns1, "10.1.20.29")
    switch(dhcp1, "moved")
    wait_for("dhcp1's Kea runs", lambda: state(dhcp1), 30)
    assert has_address(dhcp1, "10.1.20.29") and state(dhcp1)[0] in ("waiting", "syncing", "ready"), state(dhcp1)
    switch(dhcp1, "idle")
    gone(dhcp1, "10.1.20.29")
    wait_state(dhcp2, "partner-down", 60)
    switch(dns1)
    wait_pair(dns1, dhcp2)
    same_leases(dhcp2, dns1)

with subtest("move: 10.1.20.29 from dns1 to dhcp1"):
    maintenance(dhcp2, dns1)
    new = Device("tablet", "02:00:00:00:00:06", 10, "tablet")
    assert new.ask()[3] == "10.1.20.30", new.last()
    devices.append(new)
    switch(dns1, "idle")
    wait_state(dhcp2, "partner-down", 30)
    gone(dns1, "10.1.20.29")
    # A renewal goes to the server that gave the lease, which is gone; then the client asks everyone.
    for device in devices:
        assert device.renew(60)[3] == "10.1.20.30", device.last()
    switch(dhcp1, "moved")
    wait_pair(dhcp1, dhcp2)
    same_leases(dhcp2, dhcp1)
    assert len(leases(dhcp1)) == len(devices)
    renews()

with subtest("names: switched on after the move, one server at a time"):
    for node in (dhcp2, dhcp1):
        switch(node)
        wait_pair(dhcp1, dhcp2)
    for device in devices:
        # .6 is out of the pool from here on, because it is bambuddy's: whoever has it gets another address.
        device.renew(60, moves=device.last()[1] == "10.1.10.6")
    for device, name in zip(devices, ("server-a", "desktop-a", "phone", "tablet")):
        wait_name(name, device.last()[1])
    same_leases(dhcp1, dhcp2)
