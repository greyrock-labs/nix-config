{ ... }:
{
  imports = [
    ./options.nix
    ./boot.nix
    ./users.nix
    ./plasma.nix
    ./nvidia.nix
    ./home.nix
  ];
}
