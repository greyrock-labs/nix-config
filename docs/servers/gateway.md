# The router: a NixOS machine called gateway

How the router works once [the plan](dns-redesign-plan.md#the-steps) is done; the router itself comes in steps 3 and 4. The owner approved the direction on 2027-01-01. It follows
[zariel's gateway](https://github.com/zariel/nix-ops/tree/main/infra/systems/gateway) ([their document](https://github.com/zariel/nix-ops/blob/main/docs/gateway.md)), with this house's networks. What exists of it, and how to get there, is in the plan.

## At a glance

- One machine routes, is the firewall, gives out addresses (Kea) and holds the names of the house (BIND). It is configured in this repository and tested in a VM.
- It has every address the RB5009 has now, and each network reaches what it reaches now, with [few exceptions](gateway-rules.md#what-is-different-on-purpose).
- `office-crs309` stays the router between VLANs 10 and 20. Those two, the cluster and the NAS keep each other when the gateway is off. What stops then: the internet, guest, Work, cameras, management, and new leases.
- It updates itself at 04:00 and takes back a change that cuts the house off.

```
modem ─ 2.5G ─ small switch ─ SFP+ ─ gateway ─ SFP+, one trunk ─ office-crs309 ─ everything else
```

## The machine

Supermicro A2SDV-16C-TLN5F, Atom C3958, 16 slow cores.

| Part | Use |
|---|---|
| Dual SFP+ card in the one slot | Port 1: the trunk to `office-crs309`. Port 2: the small switch |
| Small switch (Sodola, unmanaged, 2.5G, one SFP+) | Between the modem, which has 2.5G, and the gateway, whose own ports do 1G and 10G and, as [people report](https://forum.netgate.com/post/1116896), nothing between |
| One of the four built-in 10G ports | `rescue0`, the way in when all else is broken |
| The 1G port, shared with the BMC | The console, `kvm-office-gateway`, `10.1.20.14`. It works without the router |
| TPM 2.0 module on `JTPM1` | Unlocks the encrypted disk |

- **Only the modem and the gateway are ever on the small switch.** Any other device there would be on the open internet.
- The switch keeps the gateway's link up when the modem is gone. So whether the internet is there is read from the lease and the provider's gateway, never from the link.
- It needs power as long as the gateway has it.

## What it does

| Part | With | Notes |
|---|---|---|
| Links, VLANs, address from the provider, router advertisements; the tunnels' addresses | systemd-networkd. The tunnels themselves are services of their own, because a restart of networkd would cut them for up to two minutes | VLANs 1, 30, 50, 60, 99, 4000, 4001 and the transit 4090, all on the trunk. Every network is set up without a link too, because all of them lose it when `office-crs309` restarts. A restart of networkd keeps the lease |
| Firewall, NAT | nftables | [Below](#the-firewall) |
| Line speed | CAKE, both ways, fair between devices | Each limit just below what the line measures, because the gateway sends at 10G into a 2.5G port |
| Routes | FRR, AS 64513 | [Below](#bgp) |
| DHCP and the names of the house | Kea, `kea-dhcp-ddns`, BIND | [DNS design](dns-redesign.md#the-gateway) |
| Network boot for VLANs 10 and 20 | Matchbox, and iPXE over TFTP | It offers the NixOS installer and never installs or wipes by itself |
| The house's public name | `ddclient` | [Below](#the-wans-name) |
| Blocked addresses | Spamhaus DROP for every network; China's and Russia's IPv4 ranges between the internet and the cluster | The list is updated daily; the last good one stays on disk |
| Its own DNS | `1.1.1.1` | It never needs the DNS nodes, which need it. The log store and the binary cache `niks3.greyrock.io` are in `/etc/hosts` |
| Time | chrony | For itself; clients keep `time1` to `time4` |
| Logs and metrics | Vector to VictoriaLogs; the metrics every host has | The prefixes `cam-block`, `guest-lan` and `guest-cam` stay, because searches use them. The kernel's last words go over the network to a receiver in the cluster (netconsole) |

### The firewall

- **Input, forward and output drop what no rule names.** A new network reaches nothing until it has a rule.
- **Who may reach what stays as it is now**, except that the trusted networks no longer reach Work, as [the table](gateway-rules.md) lists it. The trusted networks reach each other; guests, Work and cameras keep their limits.
- **Guests** get the internet, DNS, DHCP and the voucher page (TCP 443 to `10.1.25.42`), nothing else at home. Every other name on that ingress answers them 403.
- **VLAN 50** has one device, the SolarEdge inverter, because its mDNS announcements break things. mDNS is never passed on from there. All other IoT is trusted and on VLAN 10.
- VLANs 10 and 20 and the cluster all come in over the transit, because `office-crs309` routes them. So rules for them go by address, each interface accepts only the addresses that belong behind it, and nothing is accepted for being "within one network".
- Clients with a DNS server of their own are redirected to the shared address, but for the four the [DNS design](dns-redesign.md#router-and-cluster) names. Guests keep their source address in it, so that the DNS nodes still know them as guests.
- **A guard stands in for the real rules** before they load and when they fail to. It lets through only what is needed to repair the router: SSH from inside, BGP, DHCP. The internet port never comes up without one of the two.
- Rules and Kea's configuration are checked before a new system is switched to.
- A packet from the internet with a source address that does not belong there is dropped; TCP's segment size follows the path's; TFTP needs no helper, because the server answers from port 69; the gateway may ping into its networks, which Kea needs.
- The modules of this repository say "this port, from these addresses" in one way, which works here with nftables and on the other hosts with iptables.

### BGP

Every peer has a filter for what is taken and what is sent.

| Peer | The gateway takes | The gateway sends |
|---|---|---|
| `office-crs309` | VLANs 10 and 20, the switch's own address, `10.1.25.22` (DNS nodes) and `10.1.25.45` (the cluster's BIND) | The default route, and its own networks |
| k8s-01 | The cluster's other load balancer addresses | |
| The NAS | `10.1.25.21` | |

- For the two DNS addresses only the switch has the sessions: it is next to those machines and spreads the questions.
- The default route is taken back when the provider's gateway stops answering, and comes back with it.
- An unknown address in `10.0.0.0/8` is rejected here and never leaves for the internet.
- FRR needs `LogsDirectory=frr`, or no reload takes effect (zariel's `hardening.nix`).
- `nixos/modules/bgp.nix` is for a host that only announces an address: it turns IPv6 forwarding off and takes no route from a neighbor. The gateway has a configuration of its own.

### IPv6

- The provider's /56 stays, because the gateway uses the same MAC on its internet port, the same DUID (type 3), and the same DHCP client id and IAID as the RB5009. The two are never connected to the modem together.
- `office-crs309` gets a /59 of it for VLANs 10 and 20. This is ours: zariel's IPv6 is off. The switch asks for it over DHCPv6 on the transit, as it does now, so nothing changes there.
  - Kea's DHCPv6 server answers it, for this alone: one prefix, for the switch's DUID, with a lifetime of five minutes. systemd-networkd can take a prefix from the provider, but not hand one on.
  - Kea does not know the provider's prefix, which can change. A small service reads it from networkd's lease, gives Kea its configuration and sets the route to the /59 by way of the switch. It looks every 30 seconds. Without a prefix that is good for two minutes more, it hands out none.
  - After a change the switch has the new /59 at its next renewal once Kea has it. It renews every two and a half minutes, so a renewal just before the 30 seconds are over still gets the old one, and the next brings the new one. The old one runs out within five minutes of its last renewal.
  - Proven in the VM test `gateway`, with systemd-networkd in the switch's place.
- Router advertisements name no DNS server, or clients would go around the blocking.

### The WAN's name

All four VPSs dial `home-wan.greyrock.io`, and CrowdSec looks it up so that it never bans the house. The gateway writes that name's address itself, with `ddclient`, at deSEC. It is the name's only writer, its token can write the A and AAAA records of that one name and nothing else, and it writes only when the address changed. Only the A record exists: an update without an IPv6 address deletes the AAAA, and deSEC wants the right to do that even when there is none.

[deSEC's documentation](https://desec.readthedocs.io/en/latest/dyndns/update-api.html) allows this for a name under a domain of one's own, with a TTL of 60 seconds and two updates in two minutes.

### Safe by itself

- **A way in that needs nothing else:** a laptop on `rescue0` gets SSH, with its own fixed address, while the trunk, the switch or the firewall is broken. And the console over the BMC, with a password for `root` that works when sops does not.
- **Updates at 04:00** (owner), or at once when the owner confirms one on the gateway. It reboots then if the update needs it, before the other hosts' reboots, and not on a night when another of them is down. A build that fails never arrives.
- **A bad change undoes itself.** After every switch and reboot a check wants the firewall's real rules, the provider's gateway, `office-crs309`, every BGP session that was up before, and a VPS that answers through its tunnel. It counts from the end of the switch, and nothing is found good in the first 90 seconds, because a dead session takes a while to show. If they are missing after five minutes, the previous system comes back; if that does not help, the gateway reboots into it. The first boot of a system is tried in the same way, since only then its kernel runs; until it has passed, the last system that did is kept to go back to. When only the internet is missing then, the gateway waits, because that can be the provider. An alert says so, and that change is not tried again. A change that only breaks forwarding for a network fails the VM test in CI, which asks from a client in each.
  If the internet was away before, nothing is switched. A system that fails to boot three times falls back to the one before it, and that one likewise (the last ten are there): a panic, the emergency shell, a disk that is not unlocked, or something the router needs that does not run within ten minutes each end in a restart, and systemd-boot counts them. One that has started once is no longer counted and stays up when something it needs is missing, so that it can be repaired; only from the emergency shell it still restarts after ten minutes. The system that did not start is not tried again, and the same alert says so. BIND does not count, because after a reinstall it may wait for a DNS node.
- **It starts with nothing else running.** Its secrets and Kea's last good configuration are on its own encrypted disk. Firewall, links and FRR wait for no secret, name or service.
- **A hang ends in a reboot:** the watchdog after 30 seconds, a kernel panic after 10. Proven with the counting in the VM test `boot-fallback`, in which nobody touches the machine. The box's own watchdog is not tried yet.
- **What the router needs never gives up and is the last to go:** no start limit, protected memory, limits for comin and Nix builds, everything else sandboxed. A check in CI covers every unit it needs.

### What differs from zariel's

- **No second router.** Theirs is a small VM that only keeps two networks talking to each other; `office-crs309` does that here. A broken gateway is repaired, or installed again with an installer that needs no network.
- **Ours:** encrypted disks; updates by themselves with a way back, where theirs are started by hand; one trunk cable, where theirs are two, because there are not enough ports; `time1` to `time4`; age keys that are safe against quantum computers; a filter for the switch too.
- **Theirs, not needed here:** multicast between networks, the VXLAN access link, the looking glass.
- Their document describes a router that was still to be installed, so it is no proof that this works.

## Settled, not to be reopened

The owner decided these:

- No way back to the RB5009 once the gateway has taken over.
- The gateway keeps the RB5009's four WireGuard private keys for good, so no VPS changes. It is an accepted exception to "one credential, one consumer".
- Home Assistant moved to the spare NUC first, by the owner (2027-01-02).
- Not in scope: reinstalling the switches, a second cable, separating devices that are on one network now.
