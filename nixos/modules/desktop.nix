{ ... }:
{
  # The modules that need home-manager, lanzaboote or gaze. Only desktops import them (flake.nix, mkDesktop): these inputs
  # follow unstable, and the servers' nixpkgs is the stable release.
  imports = [
    ./face-unlock.nix
    ./home.nix
    ./secure-boot.nix
  ];
}
