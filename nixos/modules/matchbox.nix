{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../addresses.nix;
  cfg = config.mySystem.matchbox;
  # VLANs 10 and 20, whose clients Kea sends here (dhcp-node/kea-config.nix).
  clients = [
    addresses.internalNetwork
    "10.1.20.0/24"
  ];

  installer = import (pkgs.path + "/nixos/lib/eval-config.nix") {
    inherit (pkgs.stdenv.hostPlatform) system;
    modules = [
      (pkgs.path + "/nixos/modules/installer/netboot/netboot-minimal.nix")
      {
        # Whoever boots it needs one of these keys, and runs nixos-anywhere against it. It does nothing by itself.
        users.users.root.openssh.authorizedKeys.keyFiles = [
          ../keys/todd.pub
          ../keys/tank.pub
        ];
        networking.hostName = "installer";
        documentation.enable = lib.mkForce false;
        system.stateVersion = config.system.nixos.release;
      }
    ]
    ++ cfg.installerModules;
  };
  build = installer.config.system.build;
  kernelFile = installer.config.system.boot.loader.kernelFile;

  # Matchbox's whole data. Its group matches every machine.
  data = pkgs.linkFarm "matchbox" {
    "groups/default.json" = pkgs.writeText "default.json" (
      builtins.toJSON {
        id = "default";
        name = "The NixOS installer, for every machine";
        profile = "installer";
      }
    );
    "profiles/installer.json" = pkgs.writeText "installer.json" (
      builtins.toJSON {
        id = "installer";
        name = "NixOS installer";
        boot = {
          kernel = "/assets/installer/${kernelFile}";
          initrd = [ "/assets/installer/initrd" ];
          args = [
            "initrd=initrd"
            "init=${build.toplevel}/init"
          ]
          ++ installer.config.boot.kernelParams;
        };
      }
    );
    "assets/installer/${kernelFile}" = "${build.kernel}/${kernelFile}";
    "assets/installer/initrd" = "${build.netbootRamdisk}/initrd";
    "assets/ipxe.efi" = "${pkgs.ipxe}/ipxe.efi";
  };
  tftpRoot = pkgs.linkFarm "tftp" { "ipxe.efi" = "${pkgs.ipxe}/ipxe.efi"; };

  hardened = {
    DynamicUser = true;
    AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
    CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
    Restart = "always";
    RestartSec = 5;
    NoNewPrivileges = true;
    PrivateTmp = true;
    ProtectSystem = "strict";
    ProtectHome = true;
  };
in
{
  # Network boot for VLANs 10 and 20, on the router (docs/servers/gateway.md): a machine without a system gets iPXE over TFTP,
  # or over HTTP when its firmware can, and iPXE gets the NixOS installer from Matchbox. No profile installs or wipes
  # anything: a machine that boots from the network by mistake shows an installer. With Secure Boot on, the firmware refuses
  # iPXE, which is not signed.
  options.mySystem.traits.matchbox = lib.mkEnableOption "network boot with Matchbox: the NixOS installer";

  options.mySystem.matchbox = {
    address = lib.mkOption {
      type = lib.types.str;
      default = addresses.gateway.address;
      defaultText = lib.literalMD "`gateway` in `nixos/addresses.nix`";
      description = "The address that serves TFTP and HTTP.";
    };
    installerModules = lib.mkOption {
      type = lib.types.listOf lib.types.deferredModule;
      default = [ ];
      description = "More modules for the installer.";
    };
  };

  config = lib.mkIf config.mySystem.traits.matchbox {
    mySystem.firewall.allow = [
      {
        protocols = [ "udp" ];
        port = 69;
        addresses = clients;
      }
      {
        protocols = [ "tcp" ];
        port = 80;
        addresses = clients;
      }
    ];

    systemd.services.matchbox = {
      description = "Matchbox, network boot over HTTP";
      wantedBy = [ "multi-user.target" ];
      startLimitIntervalSec = 0;
      serviceConfig = hardened // {
        ExecStart = lib.escapeShellArgs [
          (lib.getExe' pkgs.matchbox-server "matchbox")
          "-address=${cfg.address}:80"
          "-data-path=${data}"
          "-assets-path=${data}/assets"
        ];
      };
    };
    # dnsmasq as a TFTP server only. It answers from port 69 (`tftp-single-port`), so a firewall needs no helper for it.
    systemd.services.matchbox-tftp = {
      description = "iPXE over TFTP";
      wantedBy = [ "multi-user.target" ];
      startLimitIntervalSec = 0;
      serviceConfig = hardened // {
        ExecStart = lib.escapeShellArgs [
          (lib.getExe pkgs.dnsmasq)
          "--keep-in-foreground"
          "--conf-file=/dev/null"
          "--port=0"
          "--pid-file"
          "--listen-address=${cfg.address}"
          "--bind-interfaces"
          "--enable-tftp"
          "--tftp-root=${tftpRoot}"
          "--tftp-single-port"
          "--log-facility=-"
        ];
      };
    };
  };
}
