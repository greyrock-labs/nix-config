{ ... }:
{
  imports = [
    ./options.nix
    ./boot.nix
    ./users.nix
    ./plasma.nix
    ./nvidia.nix
    ./intel.nix
    ./home.nix
    ./security.nix
    ./time.nix
    ./coolercontrol.nix
    ./openrgb.nix
    ./gaming.nix
    ./tuning.nix
    ./onepassword.nix
    ./packages.nix
    ./services.nix
    ./comin.nix
    ./openbao-agent.nix
    ./backup.nix
    ./ssh.nix
    ./wakeonlan.nix
  ];
}
