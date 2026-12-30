# The NAS's configuration (nixos/hosts/nas) in a VM, on pools and OpenBao data made the way TrueNAS and Docker left them.
# Throwaway data only. CI runs it when something in it changed (scripts/flake-vm-tests.sh). To run it alone, on a machine with
# /dev/kvm: nix build -L path:.#checks.x86_64-linux.nas
#
# Not covered: the real certificate (Caddy's internal CA stands in), the BMC (a stub ipmitool), SMART, comin, the boot loader.
{
  pkgs,
  lib,
  nas, # the host, from nixosConfigurations
  modules, # its modules
  specialArgs,
}:
let
  # What the NAS does not have yet (docs/servers/nas-rustfs-plan.md): RustFS on its four disks, beside Garage, which still has
  # the name s3. `s3-rustfs` is the site RustFS's S3 port gets under that name at the switch.
  rustfs = {
    mySystem = {
      traits.rustfs = true;
      rustfs.disks = [
        "RUSTFS0"
        "RUSTFS1"
        "RUSTFS2"
        "RUSTFS3"
      ];
      internalCaddy.sites.s3-rustfs.upstream = "127.0.0.1:9000";
    };
  };
  host = (nas.extendModules { modules = [ rustfs ]; }).config;
  # RustFS's unit without disks, for the trial.
  trialUnit =
    (nas.extendModules {
      modules = [
        {
          mySystem.traits.rustfs = true;
          mySystem.rustfs.disks = lib.mkForce [ ];
        }
      ];
    }).config.systemd.units."rustfs.service".unit;

  # The release of OpenBao that wrote the NAS's data (in Docker on TrueNAS).
  oldBao = pkgs.fetchzip {
    url = "https://github.com/openbao/openbao/releases/download/v2.7.4/openbao_2.7.4_linux_amd64.tar.gz";
    hash = "sha256-Kcs6kl2vB/xFySTtCYlmdpQIQyI+5hwlfn/GK5xgKAw=";
    stripRoot = false;
  };
  # Its configuration there: paths as in the container.
  oldConfig = pkgs.writeText "config.hcl" ''
    api_addr     = "https://bao.greyrock.io"
    cluster_addr = "https://127.0.0.1:8201"
    storage "raft" {
      node_id = "nas"
      path    = "/openbao/file"
    }
    seal "transit" {
      address     = "https://10.1.20.23:8200"
      token       = "file:///openbao/secrets/seal-token"
      key_name    = "nas-unseal"
      mount_path  = "transit/"
      tls_ca_cert = "/openbao/secrets/unseal-ca.crt"
    }
    listener "tcp" {
      address     = "127.0.0.1:8200"
      tls_disable = true
    }
    audit "file" "file" {
      description = "Every request and response, on the tank/apps dataset."
      options {
        file_path = "/openbao/audit/audit.log"
      }
    }
  '';

  certs =
    pkgs.runCommand "nas-test-certs"
      {
        nativeBuildInputs = [ pkgs.openssl ];
      }
      ''
        mkdir $out; cd $out
        openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=test-ca -keyout ca.key -out ca.crt
        openssl req -newkey rsa:2048 -nodes -subj /CN=peer -keyout tls.key -out tls.csr
        printf 'subjectAltName=DNS:auth.greyrock.io,IP:10.1.20.23' >ext
        openssl x509 -req -in tls.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 3650 -extfile ext -out tls.crt
      '';

  ipmitoolStub = pkgs.writeShellScriptBin "ipmitool" ''
    state=/var/lib/ipmi-stub
    [ -e $state ] || echo "20 20 20 20 20 20 00 00 00 00 00 00 00 00 00 00" >$state
    case "$*" in
      "sdr type fan") for i in 1 2 3 4 5 6; do echo "FAN$i | 6$((i - 1))h | ok | 29.$i | 1''${i}00 RPM"; done ;;
      "raw 0x3a 0xda") cat $state ;;
      "raw 0x3a 0xd6 "*) shift 3; echo "$*" | sed 's/0x//g' >$state ;;
      *) exit 1 ;;
    esac
  '';

  rustfsSetup = pkgs.writeShellApplication {
    name = "rustfs-setup";
    runtimeInputs = [ pkgs.jq ];
    text = builtins.readFile ../../scripts/rustfs-setup.sh;
  };
in
pkgs.testers.runNixOSTest {
  name = "nas";
  node = {
    inherit specialArgs;
    pkgsReadOnly = false;
  };

  nodes.nas =
    { ... }:
    {
      imports = modules ++ [ rustfs ];
      nixpkgs.overlays = [ (_: _: { ipmitool = ipmitoolStub; }) ];
      networking.hostName = "nas";
      environment.etc."old-bao/bao".source = "${oldBao}/bao";
      environment.etc."old-bao/config.hcl".source = oldConfig;
      environment.etc."rustfs-trial.service".source = "${trialUnit}/rustfs.service";
      environment.systemPackages = [
        pkgs.openbao
        rustfsSetup
      ];

      mySystem = {
        traits.comin = lib.mkForce false;
        network.static = {
          macAddress = lib.mkForce "52:54:00:12:01:01";
          mtu = lib.mkForce null;
        };
      };
      networking.hosts."10.1.20.23" = [ "auth.greyrock.io" ];
      networking.hosts."10.1.25.21" = [
        "bao.greyrock.io"
        "registry.greyrock.io"
        "garage.greyrock.io"
        "s3.greyrock.io"
        "rustfs.greyrock.io"
        "s3-rustfs.greyrock.io"
      ];
      # The VM's disks have no name in /dev/disk/by-id.
      boot.zfs.devNodes = "/dev";
      security.pki.certificateFiles = [ "${certs}/ca.crt" ];

      # The host's real configuration, only read by the test: the VM's Caddy issues its certificates itself.
      environment.etc."caddy-as-deployed".source = host.environment.etc."caddy/caddy_config".source;
      services.caddy.extraConfig = lib.mkForce (
        lib.replaceStrings
          [
            "propagation_delay 5m"
            "propagation_timeout -1"
          ]
          [
            "issuer internal"
            ""
          ]
          host.services.caddy.extraConfig
      );

      virtualisation = {
        cores = 4;
        memorySize = 6144;
        diskSize = 8192;
        emptyDiskImages = [
          2048
          # RustFS's
          1024
          1024
          1024
          1024
          # drone, which nothing uses any more
          1024
        ];
        # The VM replaces every filesystem; these are the host's own mounts of its data disks.
        fileSystems = lib.mapAttrs (_: f: { inherit (f) device fsType options; }) (
          lib.filterAttrs (_: f: f.fsType == "zfs" || f.fsType == "xfs") host.fileSystems
        );
      };
    };

  # Everything around the NAS: the unlocker (10.1.20.23), a cluster node (10.1.20.10), the router (10.1.20.1, BGP), a
  # stand-in for Pocket ID (oidc.py) and B2.
  nodes.peer =
    { ... }:
    {
      virtualisation.memorySize = 2048;
      networking = {
        firewall.enable = false;
        interfaces.eth1.ipv4.addresses = lib.mkForce (
          map
            (address: {
              inherit address;
              prefixLength = 24;
            })
            [
              # First, so that its connections leave from it.
              "10.1.20.10"
              "10.1.20.23"
              "10.1.20.1"
              "10.1.20.99"
            ]
        );
      };
      boot.supportedFilesystems.nfs = true;
      environment.systemPackages = with pkgs; [
        openbao
        age
        jq
        curl
      ];
      services.openbao = {
        enable = true;
        settings = {
          api_addr = "https://10.1.20.23:8200";
          cluster_addr = "https://10.1.20.23:8201";
          storage.raft = {
            node_id = "dns-01";
            path = "/var/lib/openbao";
          };
          seal.static = {
            current_key_id = "1";
            current_key = "file:///etc/static.key";
          };
          listener.api = {
            type = "tcp";
            address = "10.1.20.23:8200";
            tls_cert_file = "${certs}/tls.crt";
            tls_key_file = "/etc/tls.key";
          };
        };
      };
      environment.etc."static.key".text = "0123456789abcdef0123456789abcdef";
      environment.etc."tls.key".source = "${certs}/tls.key";
      services.frr = {
        bgpd.enable = true;
        config = ''
          router bgp 64516
           bgp router-id 10.1.20.1
           no bgp ebgp-requires-policy
           neighbor 10.1.20.12 remote-as 64515
        '';
      };
      services.caddy = {
        enable = true;
        extraConfig = ''
          https://auth.greyrock.io:443 {
            tls ${certs}/tls.crt /etc/tls.key
            reverse_proxy 127.0.0.1:8000
          }
        '';
      };
      systemd.services.oidc = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          ExecStart = "${pkgs.python3.withPackages (p: [ p.cryptography ])}/bin/python3 ${./oidc.py} 8000";
          Restart = "always";
        };
      };
      systemd.services.b2 = {
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          StateDirectory = "b2/home-ops-openbao-backups";
          ExecStart = "${lib.getExe pkgs.rclone} serve s3 --addr 10.1.20.23:9000 --auth-key b2key,b2secret /var/lib/b2";
          Restart = "always";
        };
      };
    };

  skipTypeCheck = true;
  testScript = builtins.readFile ./nas.py;
}
