{ config, lib, ... }:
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
    };
  };
}
