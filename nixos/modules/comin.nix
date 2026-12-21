{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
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

  # comin records a switch in its own profile, /nix/var/nix/profiles/system-profiles/comin (hard-coded in comin),
  # while lanzaboote makes boot entries only from /nix/var/nix/profiles/system-*-link, so with Secure Boot a reboot
  # went back to the last generation built by hand. After a deployment from main that switched the running system to
  # what comin's profile points at, this sets the system profile to it too and installs the boot entries again, so the
  # deployed system is the default at the next boot. A testing-branch deployment (`test`, profile untouched), a failed
  # one, or one already in the system profile does nothing. comin passes no out path to the hook, hence the links.
  bootEntry = pkgs.writeShellScript "comin-boot-entry" ''
    set -eu
    [ "''${COMIN_STATUS:-}" != failed ] || exit 0
    [ "''${COMIN_GIT_REF:-}" = origin/main ] || exit 0
    out=$(${pkgs.coreutils}/bin/readlink -f /nix/var/nix/profiles/system-profiles/comin)
    [ "$out" = "$(${pkgs.coreutils}/bin/readlink -f /run/current-system)" ] || exit 0
    [ "$out" != "$(${pkgs.coreutils}/bin/readlink -f /nix/var/nix/profiles/system)" ] || exit 0
    ${config.nix.package}/bin/nix-env --profile /nix/var/nix/profiles/system --set "$out"
    "$out/bin/switch-to-configuration" boot
  '';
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
      postDeploymentCommand = bootEntry;
      # Plasma keeps a notification in its history (the bell in the system tray) only when it names an installed
      # desktop entry; comin's notifications named none, so they were gone once the popup closed (tested on Plasma
      # 6.8.4: a test notification without the hint never reached the history, the same with a hidden desktop entry
      # did). The patch makes `comin desktop` send them with notify-send and the hint `desktop-entry: comin`, and the
      # hidden entry below is what it names.
      package = inputs.comin.packages.${pkgs.stdenv.hostPlatform.system}.comin.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ../../pkgs/comin/notification-history.patch ];
      });
      # Desktop notifications of each deployment, on machines with a graphical session.
      desktop.enable = config.mySystem.desktop.plasma.enable;
      # The exporter listens on every interface on port 4243 (comin's defaults); `exporter.openFirewall` stays
      # false because it would open the port to everyone, and the rules below admit only the scrapers.
    };
    environment.systemPackages = lib.mkIf config.services.comin.desktop.enable [
      (pkgs.makeDesktopItem {
        name = "comin";
        desktopName = "comin";
        comment = "Deployment notifications from comin";
        exec = "comin status";
        icon = "system-software-update";
        noDisplay = true;
      })
    ];
    # Run by the NixOS iptables firewall before its final refuse rule; the chain is rebuilt on every reload.
    networking.firewall.extraCommands = lib.concatMapStrings (addr: ''
      iptables -A nixos-fw -p tcp -s ${addr} --dport ${toString exporterPort} -j nixos-fw-accept
    '') scrapers;
  };
}
