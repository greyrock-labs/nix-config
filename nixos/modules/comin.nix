{ config, lib, ... }:
let
  # The cluster Prometheus scrapes comin's exporter (home-ops
  # kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/comin.yaml). Its scrapes leave from the
  # address of the Talos node it runs on, so the port is open to the cluster nodes only (kerfuffle, k8s-02, k8s-03).
  scrapers = [
    "10.1.20.10"
    "10.1.20.31"
    "10.1.20.33"
  ];
  exporterPort = config.services.comin.exporter.port;
in
{
  # The comin NixOS module itself comes from the comin flake input (flake.nix, mkHost).
  config = lib.mkIf config.mySystem.traits.comin {
    # Pulls main of the repository on Forgejo (public, so no token) every minute and switches to it: a merged pull
    # request reaches the machine at its next poll, mostly as downloads, because CI builds the configuration and
    # pushes it to the cache (nixos/global.nix). It builds what flake.lock on main pins and never updates inputs
    # itself; those arrive through Renovate's pull requests. comin also polls `testing-<hostname>` (its default
    # testing branch) and applies that with `switch-to-configuration test`, so a staged change survives no reboot.
    # It never reboots: a new kernel or initrd waits for the owner's next reboot, and `comin status` says
    # "Need to reboot". `comin status` shows the deployed commit; `journalctl -u comin` shows the runs.
    services.comin = {
      enable = true;
      # comin evaluates nixosConfigurations.<hostname>; the flake names each configuration after its host
      # (flake.nix, mkHost), which is comin's default.
      remotes = [
        {
          name = "origin";
          url = "https://git.greyrock.io/greyrock-labs/nix-config.git";
          branches.main.name = "main";
        }
      ];
      # Desktop notifications of each deployment, on machines with a graphical session.
      desktop.enable = config.mySystem.desktop.plasma.enable;
      # The exporter listens on every interface on port 4243 (comin's defaults); `exporter.openFirewall` stays
      # false because it would open the port to everyone, and the rules below admit only the scrapers.
    };
    # Run by the NixOS iptables firewall before its final refuse rule; the chain is rebuilt on every reload.
    networking.firewall.extraCommands = lib.concatMapStrings (addr: ''
      iptables -A nixos-fw -p tcp -s ${addr} --dport ${toString exporterPort} -j nixos-fw-accept
    '') scrapers;
  };
}
