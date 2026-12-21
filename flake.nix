{
  description = "NixOS configuration for a desktop and a workstation";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    # Secure Boot (nixos/modules/boot.nix)
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pull deployment of main (nixos/modules/comin.nix); not in nixpkgs.
    comin = {
      url = "github:nlewo/comin/v0.15.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      home-manager,
      ...
    }@inputs:
    let
      system = "x86_64-linux";

      # One helper builds every machine from the same base modules; a host directory only adds
      # hardware and the list of features it enables.
      mkHost =
        { hostname }:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            ./nixos/global.nix
            ./nixos/modules
            ./nixos/hosts/${hostname}
            home-manager.nixosModules.home-manager
            inputs.disko.nixosModules.disko
            inputs.lanzaboote.nixosModules.lanzaboote
            inputs.comin.nixosModules.default
            { networking.hostName = hostname; }
          ];
        };
    in
    {
      formatter.${system} = nixpkgs.legacyPackages.${system}.nixfmt-tree;

      # Packages built in this repository (the unfree ones need allowUnfree, as on the hosts).
      packages.${system} =
        let
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };
        in
        {
          claude-desktop = pkgs.callPackage ./pkgs/claude-desktop/package.nix { };
          caddy-l4 = pkgs.callPackage ./pkgs/caddy-l4/package.nix { };
          dexd-technitium = pkgs.callPackage ./pkgs/dexd-technitium/package.nix { };
          xivlauncher-rb = pkgs.callPackage ./pkgs/xivlauncher-rb/package.nix { };
        };

      nixosConfigurations = {
        todds-desktop = mkHost { hostname = "todds-desktop"; };
        todds-workstation = mkHost { hostname = "todds-workstation"; };
      };
    };
}
