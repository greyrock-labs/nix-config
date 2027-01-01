{
  config,
  lib,
  pkgs,
  ...
}:
let
  private = [
    "10.0.0.0/8"
    "100.64.0.0/10"
    "169.254.0.0/16"
    "172.16.0.0/12"
    "192.168.0.0/16"
  ];
  iptables = "${lib.getExe' pkgs.iptables "iptables"} -w";
  cfg = config.mySystem.knot;
in
{
  # Knot Resolver 6 as this repository runs it: what every host with it has in common. The module that enables it sets
  # the rest (listeners, clients, upstreams) in `settings` (nixos/modules/resolver.nix). DNSSEC validation, QNAME
  # minimization, no EDNS Client Subnet and no query log are Knot's defaults. The build validates the settings.
  options.mySystem.knot = {
    enable = lib.mkEnableOption "Knot Resolver";
    settings = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Knot Resolver's settings, over the ones every host has (services.knot-resolver.settings).";
    };
    publicOnly = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether Knot may open nothing to a private address, only answer from there. A name on the internet can then not send
        its questions into the house by naming one as its server. For IPv4 only, so Knot must not use IPv6.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.publicOnly -> !(cfg.settings.network.do-ipv6 or true);
        message = "mySystem.knot.publicOnly has rules for IPv4 only: set mySystem.knot.settings.network.do-ipv6 = false.";
      }
    ];

    services.knot-resolver = {
      enable = true;
      settings = lib.recursiveUpdate {
        # The management API can also change the configuration and asks for no login, so it stays on loopback, which keeps
        # out the network but not the host's own processes. It serves the metrics too (/metrics/prometheus).
        management.interface = "127.0.0.1@8453";
        monitoring.metrics = "always";
        logging.level = "notice";
      } cfg.settings;
    };

    # Not in the host's firewall, so that Knot does not start without it.
    systemd.services.knot-egress = lib.mkIf cfg.publicOnly {
      description = "Keep Knot Resolver from asking private addresses";
      # Also by itself: a deployment does not start what a service that already runs begins to need.
      wantedBy = [ "multi-user.target" ];
      requiredBy = [ "knot-resolver.service" ];
      before = [ "knot-resolver.service" ];
      startLimitIntervalSec = 0;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        # `direct`: Knot keeps waiting for the next try. Otherwise one failure would cancel its start for good.
        Restart = "on-failure";
        RestartMode = "direct";
        RestartSec = 2;
        ExecStart = pkgs.writeShellScript "knot-egress" ''
          set -eu
          ${iptables} -N knot-egress 2>/dev/null || ${iptables} -F knot-egress
          # An answer goes the other way in its connection, and so passes.
          ${lib.concatMapStrings (network: ''
            ${iptables} -A knot-egress -d ${network} -m conntrack --ctdir ORIGINAL -j REJECT
          '') private}
          ${iptables} -C OUTPUT -m owner --uid-owner knot-resolver -j knot-egress 2>/dev/null ||
            ${iptables} -I OUTPUT -m owner --uid-owner knot-resolver -j knot-egress
        '';
        ExecStop = pkgs.writeShellScript "knot-egress-stop" ''
          ${iptables} -D OUTPUT -m owner --uid-owner knot-resolver -j knot-egress
          ${iptables} -F knot-egress
          ${iptables} -X knot-egress
        '';
      };
    };

    # The unit has no Restart=. Its supervisord restarts the manager and the workers, but nothing restarts supervisord.
    systemd.services.knot-resolver.serviceConfig = {
      Restart = "always";
      RestartSec = "2s";
    };

    # nixpkgs' module would make Knot the host's own resolver.
    networking.resolvconf.useLocalResolver = false;
  };
}
