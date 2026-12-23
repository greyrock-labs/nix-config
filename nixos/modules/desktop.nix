{ ... }:
{
  # The modules that need home-manager or lanzaboote. Only desktops import them (flake.nix, mkDesktop): both inputs follow
  # unstable, and the servers' nixpkgs is the stable release.
  imports = [
    ./home.nix
    ./secure-boot.nix
  ];
}
