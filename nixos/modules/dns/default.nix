{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.dns;
  host = config.networking.hostName;
in
{
  # The dns role of dns-01 and dns-02, the two NUCs on the Servers VLAN (20): Technitium (the two-node cluster, dns-01
  # primary) and Caddy in front of its console and the sync webhooks. Their DHCP is a trait of its own, `kea`
  # (nixos/modules/kea). Written from home-ops ansible/dns/ and docker/dns-01, docker/dns-02
  # (01-traefik, 02-technitium, 05-kea; README in docker/dns-01; all removed in #1875 and
  # #1880, its README now home-ops docs/network/dns-dhcp.md; Caddy replaces Traefik,
  # docs/servers/README.md, "Decisions"). dns-01 adds dns-sync
  # (./dns-sync.nix); its netboot, backup and OpenBao unseal are separate traits. dexd does not run here: a converted
  # host's names come from mySystem.dnsRecords (docs/dns-records.md).
  options.mySystem.traits.dns = lib.mkEnableOption "the dns role: Technitium and Caddy";

  options.mySystem.dns = {
    address = lib.mkOption {
      type = lib.types.str;
      example = "10.1.20.25";
      description = "The host's first address: Technitium (DNS, console, cluster API), Caddy, and every connection the host makes.";
    };
    peer = {
      address = lib.mkOption {
        type = lib.types.str;
        example = "10.1.20.23";
        description = "The other dns host's first address: its Technitium reaches the cluster API (53443).";
      };
    };
  };

  config = lib.mkIf config.mySystem.traits.dns {
    assertions = [
      {
        assertion = config.mySystem.traits.openbaoAgent;
        message = "mySystem.traits.dns needs mySystem.traits.openbaoAgent (Caddy's secrets).";
      }
    ];

    # DNS to everyone, Caddy's 80 and 443 to everyone (Docker published Traefik's on Fedora), and Technitium's cluster
    # API only to the other node. Technitium's console (5380) stays closed: Caddy on this host reaches it.
    # As home-ops ansible/dns/playbook.yaml set firewalld (tag `firewall`).
    networking.firewall = {
      allowedTCPPorts = [
        53
        80
        443
      ];
      allowedUDPPorts = [ 53 ];
      extraCommands = ''
        iptables -A nixos-fw -p tcp -s ${cfg.peer.address} --dport 53443 -j nixos-fw-accept
      '';
    };

    # Technitium; its state (/var/lib/private/technitium-dns-server: settings, users and tokens, the cluster
    # configuration and its self-signed certificate, zones, apps with the query logs) is carried over from the Fedora
    # host's `technitium_config` volume. Its own settings bind DNS and the console to the first address only and send
    # zone transfers from it (home-ops docs/network/dns-dhcp.md, "After Technitium first starts"); the cluster copies the rest
    # from dns-01. The address must exist before it starts.
    services.technitium-dns-server.enable = true;
    systemd.services.technitium-dns-server = {
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
    };

    # The Technitium console (https://<host>.greyrock.io) and the sync webhooks (https://<host>-<name>.greyrock.io/hook) on
    # the first address (nixos/modules/internal-caddy.nix), HTTP on port 80 redirected. The names point at the first
    # address in dns-01's Technitium (mySystem.dnsRecords).
    mySystem.internalCaddy = {
      enable = true;
      inherit (cfg) address;
      sites.${host}.upstream = "${cfg.address}:5380";
    };

    # This host reboots itself only while the other one can serve alone: its Technitium resolves an outside name.
    # The trait `kea` adds its own check.
    mySystem.autoReboot.checks.dns-peer = lib.getExe (
      pkgs.writeShellApplication {
        name = "reboot-check-dns-peer";
        runtimeInputs = [ pkgs.dig ];
        text = ''
          answer=$(dig +short +time=3 +tries=2 @${cfg.peer.address} cloudflare.com A)
          [ -n "$answer" ] || { echo "${cfg.peer.address} does not resolve"; exit 1; }
        '';
      }
    );

    # Caddy's secrets are in nixos/modules/internal-caddy.nix. kv/shared/technitium (the admin password) is not read:
    # Technitium used it only at its first start, and the admin login is in the carried-over state.
  };
}
