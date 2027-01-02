# What keeps the router going by itself: docs/servers/gateway.md, "Safe by itself".
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.gateway;
  networks = import ./networks.nix;
  # What the router needs to route and to be repaired.
  critical = [
    "systemd-networkd"
    "frr"
    "sshd"
    "nftables"
    "gateway-provider-watch"
    "gateway-prefix"
    "gateway-prefix-server"
  ]
  ++ map (name: "gateway-tunnel-${name}") (lib.attrNames networks.tunnels)
  ++ lib.optional cfg.undo.enable "gateway-undo"
  ++ lib.optional cfg.dhcpRelay "gateway-dhcp-relay"
  ++ lib.optionals (config.mySystem.traits.dhcpNode or false) [
    "kea-dhcp4-server"
    "bind"
  ]
  ++ lib.optional (
    (config.mySystem.traits.dhcpNode or false) && config.mySystem.dhcpNode.ddns
  ) "kea-dhcp-ddns-server";

  # Before a switch: not to a system that was taken back, and not while the house is cut off already, because then nobody could
  # tell whether the new one works. NIXOS_NO_CHECK=1 passes, for the owner.
  maySwitch = pkgs.writeShellScript "gateway-may-switch" ''
    case "''${2:-}" in switch | test) ;; *) exit 0 ;; esac
    new=$(readlink -f "$1")
    if grep -qxF "$new" /var/lib/gateway-undo/bad 2>/dev/null; then
      echo "this system cut the house off before and was taken back: $new" >&2
      exit 1
    fi
    if [ -e /var/lib/gateway-undo/good ] && [ "$(cat /var/lib/gateway-undo/good)" != "$(readlink -f /run/current-system)" ]; then
      echo "the last change is still being tried; nothing is switched until it is kept or taken back" >&2
      exit 1
    fi
    if [ -e /var/lib/gateway-undo/good ] && [ ! -e /run/gateway-undo/healthy ]; then
      echo "the firewall's real rules, the provider, office-crs309, a BGP session or every VPS is away, or the first boot of this system is still being tried; nothing is switched until they are back" >&2
      exit 1
    fi
  '';
in
{
  options.mySystem.gateway.undo = {
    enable = lib.mkEnableOption "taking back a change that cuts the house off";
    deadline = lib.mkOption {
      type = lib.types.ints.positive;
      default = 300;
      description = "Seconds a new system has to show that it works.";
    };
    settle = lib.mkOption {
      type = lib.types.ints.positive;
      default = 90;
      description = ''
        Seconds before which no system is found good. Longer than BGP's hold time (bgp.nix) and than the watch of the
        provider's router takes to notice a fault.
      '';
    };
  };

  config = lib.mkIf config.mySystem.traits.gateway (
    lib.mkMerge [
      {
        # The last to go when memory runs out, and never given up on.
        systemd.slices.critical.sliceConfig = {
          MemoryLow = "1G";
          CPUWeight = 1000;
          IOWeight = 1000;
          ManagedOOMPreference = "omit";
        };
        systemd.services =
          lib.genAttrs critical (_: {
            startLimitIntervalSec = lib.mkOverride 40 0;
            serviceConfig = {
              Slice = "critical.slice";
              OOMScoreAdjust = -900;
            };
          })
          # A build leaves room for the router. comin evaluates and builds in its own unit, without the daemon.
          // lib.genAttrs [ "nix-daemon" "comin" ] (_: {
            serviceConfig = {
              CPUWeight = 10;
              IOWeight = 10;
              MemoryHigh = "4G";
              MemoryMax = "6G";
            };
          });
        assertions = map (name: {
          # The settings above make an entry for each, so the entry alone says nothing.
          assertion =
            if name == "systemd-networkd" then
              config.systemd.network.enable
            else
              (config.systemd.services.${name}.serviceConfig.ExecStart or null) != null;
          message = "The router needs the unit ${name}, which does not exist (nixos/modules/gateway/safeguards.nix).";
        }) critical;

        mySystem.consolePasswordFile = lib.mkDefault "/var/lib/console-password";

        # A hang ends in a restart, and a system that does not start in the one before it. BIND does not count: after a reinstall
        # it waits for a DNS node that has its zones, and the router routes meanwhile.
        mySystem.boot.fallback = {
          enable = true;
          units = map (name: "${name}.service") (lib.remove "bind" critical);
        };

        nix.settings = {
          max-jobs = 1;
          cores = 1;
        };
      }

      (lib.mkIf cfg.undo.enable {
        # Asked before the night's update, because comin does not try a refused one again.
        mySystem.comin.acceptCondition = "${pkgs.coreutils}/bin/test -e /run/gateway-undo/healthy";
        environment.etc."gateway/bgp-peers".text = lib.concatLines (lib.attrNames cfg.bgpPeers);
        system.preSwitchChecks.gateway-may-switch = ''${maySwitch} "$@"'';
        systemd.services.gateway-undo = {
          description = "Take back a change that cuts the house off";
          wantedBy = [ "multi-user.target" ];
          after = [
            "systemd-networkd.service"
            "frr.service"
          ];
          # The one that watches a switch is not replaced by it.
          restartIfChanged = false;
          stopIfChanged = false;
          path = [
            config.systemd.package
            config.nix.package
            pkgs.frr
            pkgs.iproute2
            pkgs.iputils
            pkgs.nftables
          ];
          environment = {
            SWITCH_ADDRESS = networks.transit.switch;
            DEADLINE = toString cfg.undo.deadline;
            SETTLE = toString cfg.undo.settle;
            VPSS = toString (map (t: t.peer) (lib.attrValues networks.tunnels));
          };
          serviceConfig = {
            ExecStart = "${pkgs.python3}/bin/python3 ${./undo.py}";
            Restart = "always";
            RestartSec = "5s";
            StateDirectory = "gateway-undo";
            RuntimeDirectory = "gateway-undo";
            RuntimeDirectoryPreserve = true;
          };
        };
        services.prometheus.exporters.node.extraFlags = lib.mkIf config.mySystem.traits.nodeExporter [
          "--collector.textfile.directory=/run/gateway-undo"
        ];
      })
    ]
  );
}
