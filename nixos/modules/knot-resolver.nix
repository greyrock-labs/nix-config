{ config, lib, ... }:
let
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
  };

  config = lib.mkIf cfg.enable {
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

    # The unit has no Restart=. Its supervisord restarts the manager and the workers, but nothing restarts supervisord.
    systemd.services.knot-resolver.serviceConfig = {
      Restart = "always";
      RestartSec = "2s";
    };

    # nixpkgs' module would make Knot the host's own resolver.
    networking.resolvconf.useLocalResolver = false;
  };
}
