let
  f = builtins.getFlake (toString /src);
  c = f.nixosConfigurations.dns-02.config;
  t = f.nixosConfigurations.dns-02.extendModules { modules = [ { mySystem.traits.dnsSync = true; } ]; };
in builtins.toJSON {
  net = { inherit (c.systemd.network.networks."10-wan") address addresses routes gateway dns ntp matchConfig networkConfig; };
  netunit = c.systemd.network.units."10-wan.network".text;
  nm = c.networking.networkmanager.enable;
  fwtcp = c.networking.firewall.allowedTCPPorts; fwudp = c.networking.firewall.allowedUDPPorts;
  fwextra = c.networking.firewall.extraCommands;
  kea = c.environment.etc."kea/dhcp4-server.conf".source;
  keaenv = c.systemd.services.kea-dhcp4-server.environment;
  keasync = c.systemd.services.kea-sync.serviceConfig.ExecStartPost;
  keasyncenv = c.systemd.services.kea-sync.environment;
  keareq = c.systemd.services.kea-sync.requires;
  traefikStart = c.systemd.services.traefik.serviceConfig.ExecStartPre;
  secrets = builtins.attrNames c.mySystem.openbaoAgent.secrets;
  kernel = c.boot.kernelPackages.kernel.version;
  boot = c.boot.loader.systemd-boot.enable;
  hm = builtins.attrNames c.home-manager.users;
  tmp = c.systemd.tmpfiles.rules;
  warnings = c.warnings;
  dnsSyncDrv = t.config.system.build.toplevel.drvPath;
  dnsSyncRouter = t.config.services.traefik.dynamicConfigOptions.http.routers;
  dnsSyncEnv = t.config.systemd.services.dns-sync.environment;
  dnsSyncSecret = t.config.mySystem.openbaoAgent.secrets.dns-sync-env.template;
}
