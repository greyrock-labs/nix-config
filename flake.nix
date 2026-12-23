{
  description = "NixOS configuration for a desktop, a workstation and the home servers";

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

    # Claude Code (nixos/home/packages.nix), from sadjow/claude-code-nix: it follows Anthropic's releases within hours,
    # nixpkgs days later. The commit is pinned here, not only in flake.lock, so Renovate updates this input on its own
    # and automerges it (.renovate/autoMerge.json5); without a pinned rev only the weekly lock file maintenance moves it.
    claude-code = {
      url = "github:sadjow/claude-code-nix/d6b67cc7cf8899ff0a5ef344b2973f84d621cf40";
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
      mkSystem =
        modules:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            ./nixos/global.nix
            ./nixos/modules
            home-manager.nixosModules.home-manager
            inputs.disko.nixosModules.disko
            inputs.lanzaboote.nixosModules.lanzaboote
            inputs.comin.nixosModules.default
          ]
          ++ modules;
        };
      mkHost =
        { hostname }:
        mkSystem [
          ./nixos/hosts/${hostname}
          { networking.hostName = hostname; }
        ];

      # A server with the BIOS disk layout (nixos/modules/disk-bios.nix), as resolver-02 uses it. `nix flake check
      # --no-build` (scripts/flake-check.sh, CI) evaluates its system and disko script; nothing builds them.
      diskBiosCheck = mkSystem [
        {
          networking.hostName = "disk-bios-check";
          mySystem.traits.server = true;
          mySystem.disk.bios.enable = true;
          system.stateVersion = "26.11";
        }
      ];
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
          caddy-cloudflare = pkgs.callPackage ./pkgs/caddy-cloudflare/package.nix { };
          caddy-l4 = pkgs.callPackage ./pkgs/caddy-l4/package.nix { };
          dexd-technitium = pkgs.callPackage ./pkgs/dexd-technitium/package.nix { };
          netbootxyz-snponly = pkgs.callPackage ./pkgs/netbootxyz-snponly/package.nix { };
          xivlauncher-rb = pkgs.callPackage ./pkgs/xivlauncher-rb/package.nix { };
        };

      checks.${system} = {
        disk-bios-system = diskBiosCheck.config.system.build.toplevel;
        disk-bios-disko = diskBiosCheck.config.system.build.diskoScript;
      };

      nixosConfigurations = {
        todds-desktop = mkHost { hostname = "todds-desktop"; };
        todds-workstation = mkHost { hostname = "todds-workstation"; };
        tailscale-exit-01 = mkHost { hostname = "tailscale-exit-01"; };
        resolver-01 = mkHost { hostname = "resolver-01"; };
        resolver-02 = mkHost { hostname = "resolver-02"; };
        public-edge = mkHost { hostname = "public-edge"; };
        dns-01 = mkHost { hostname = "dns-01"; };
        dns-02 = mkHost { hostname = "dns-02"; };
        fluxer = mkHost { hostname = "fluxer"; };
      };
    };
}
