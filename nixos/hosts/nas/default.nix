{ ... }:
let
  addresses = import ../../addresses.nix;
in
{
  # The NAS on the Servers VLAN (20): the ZFS pool tank, NFS for the cluster, Garage (s3.greyrock.io), OpenBao
  # (bao.greyrock.io) and the container registry (registry.greyrock.io), which replaced TrueNAS and its Docker stacks
  # on 2026-12-24. docs/servers/nas.md has the reasons, the decisions and the install; home-ops docs/nas/README.md
  # how it is operated.
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  mySystem = {
    boot.enable = true;

    # The interface is enp36s0f0, one port of the Intel X550 (10 GbE). The second address is the services', which FRR
    # announces to the router and the cluster. DNS from both dns hosts; NTP from the four servers.
    network.static = {
      macAddress = "9c:6b:00:d2:9d:7d";
      address = "${addresses.nas}/24";
      extraAddresses = [ "${addresses.nasServices}/32" ];
      gateway = "10.1.20.1";
      dns = [
        addresses.dns-01.address
        addresses.dns-02.address
      ];
      inherit (addresses) ntp;
      mtu = 9000;
    };

    # How long snapshots are kept is the owner's decision (docs/servers/nas.md, "Decisions"). Garage's metadata has its own
    # snapshots too (metadata_auto_snapshot_interval).
    zfs.datasets = {
      "tank/media" = {
        daily = 14;
        monthly = 2;
      };
      "tank/apps" = {
        hourly = 24;
        daily = 30;
        monthly = 3;
      };
      # Until RustFS replaces Garage (docs/servers/nas-rustfs-plan.md).
      "tank/garage/data".daily = 7;
      "tank/garage/meta".daily = 7;
    };

    # Four Intel SSDs, formatted once by hand (docs/servers/nas-rustfs-plan.md, task 5).
    rustfs.disks = [
      "RUSTFS0"
      "RUSTFS1"
      "RUSTFS2"
      "RUSTFS3"
    ];

    nfs.exports = {
      "/mnt/tank/media" = {
        mountPoint = "/mnt/tank/media";
        uid = 2000;
        gid = 2000;
      };
      "/mnt/tank/apps/paperless" = {
        mountPoint = "/mnt/tank/apps";
        uid = 2001;
        gid = 2001;
      };
    };

    bgp = {
      asn = 64515;
      routerId = addresses.nas;
      networks = [ "${addresses.nasServices}/32" ];
      neighbors = {
        "10.1.20.1".asn = 64516;
        "10.255.0.1" = {
          asn = 64513;
          multihop = 2;
        };
      };
    };

    # The other services add their own sites. CoolerControl has its own login.
    internalCaddy = {
      enable = true;
      address = addresses.nasServices;
      sites.coolercontrol.upstream = "127.0.0.1:11987";
    };

    coolercontrol.settingsDir = ./coolercontrol;
    # FAN2 is not connected.
    bmcFans.fans = {
      "1" = "Chassis FAN1";
      "3" = "CPU (FAN3)";
      "4" = "Chassis FAN4";
      "5" = "Chassis FAN5";
      "6" = "Chassis FAN6";
    };

    # An hour after the first hosts (docs/servers/README.md, "Deployment: comin").
    comin.deployDelay = 3600;

    traits = {
      server = true;
      sshServer = true;
      comin = true;
      nodeExporter = true;
      smartctlExporter = true;
      zfsExporter = true;
      # AppRole nas, policy host-nas, bound to 10.1.25.21/32.
      openbaoAgent = true;
      zfsPools = true;
      nfsServer = true;
      bgp = true;
      openbaoServer = true;
      garage = true;
      garageUi = true;
      rustfs = true;
      zot = true;
      coolercontrol = true;
      bmcFans = true;
    };
  };

  # Caddy.
  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  # The owners of the exported files.
  users.users.media = {
    isSystemUser = true;
    uid = 2000;
    group = "media";
  };
  users.groups.media.gid = 2000;
  users.users.paperless = {
    isSystemUser = true;
    uid = 2001;
    group = "paperless";
  };
  users.groups.paperless.gid = 2001;

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
