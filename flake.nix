{
  description = "NixOS configuration for a desktop, a workstation and the home servers";

  inputs = {
    # The desktops follow unstable, for current drivers, kernels and Plasma; the servers the stable release.
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nixpkgs-stable.url = "github:nixos/nixpkgs/nixos-26.11";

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

    # Limine's colours (nixos/modules/limine.nix)
    catppuccin-limine = {
      url = "github:catppuccin/limine";
      flake = false;
    };

    # Secure Boot with systemd-boot (nixos/modules/secure-boot.nix)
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
      url = "github:sadjow/claude-code-nix/5b23ed7550e2d6bcb9eeac9d982f8a31a76b715c";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Face unlock (nixos/modules/face-unlock.nix); not in nixpkgs. It follows our nixpkgs, so CI builds it into our own cache
    # and the machines need not trust upstream's.
    gaze = {
      url = "github:GunduLabs/gaze/v0.7.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      nixpkgs-stable,
      home-manager,
      ...
    }@inputs:
    let
      system = "x86_64-linux";

      # Every machine gets the same base modules; a host directory only adds hardware and the list of features it
      # enables. The kind decides the nixpkgs release and whether the desktop modules, which need home-manager,
      # lanzaboote and gaze (all follow unstable), are there at all.
      mkSystem =
        release: modules:
        release.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = baseModules ++ modules;
        };
      baseModules = [
        ./nixos/global.nix
        ./nixos/modules
        inputs.disko.nixosModules.disko
        inputs.comin.nixosModules.default
      ];
      host = hostname: [
        ./nixos/hosts/${hostname}
        { networking.hostName = hostname; }
      ];
      mkDesktop =
        hostname:
        mkSystem nixpkgs (
          [
            ./nixos/modules/desktop.nix
            home-manager.nixosModules.home-manager
            inputs.lanzaboote.nixosModules.lanzaboote
            inputs.gaze.nixosModules.default
          ]
          ++ host hostname
        );
      mkServer = hostname: mkSystem nixpkgs-stable (host hostname);

      # A server with the BIOS disk layout (nixos/modules/disk-bios.nix), as resolver-02 uses it. `nix flake check
      # --no-build` (scripts/flake-check.sh, CI) evaluates its system and disko script; nothing builds them.
      diskBiosCheck = mkSystem nixpkgs-stable [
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

      # Packages built in this repository, each from the nixpkgs of the machines that use it, so CI caches what they install
      # (the unfree ones need allowUnfree, as on the hosts).
      packages.${system} =
        let
          pkgsOf =
            release:
            import release {
              inherit system;
              config.allowUnfree = true;
            };
          desktop = pkgsOf nixpkgs;
          server = pkgsOf nixpkgs-stable;
        in
        {
          claude-desktop = desktop.callPackage ./pkgs/claude-desktop/package.nix { };
          smart-video-wallpaper-reborn =
            desktop.callPackage ./pkgs/smart-video-wallpaper-reborn/package.nix
              { };
          xivlauncher-rb = desktop.callPackage ./pkgs/xivlauncher-rb/package.nix { };
          caddy-cloudflare = server.callPackage ./pkgs/caddy-cloudflare/package.nix { };
          caddy-l4 = server.callPackage ./pkgs/caddy-l4/package.nix { };
          coolercontrol-custom-device = server.callPackage ./pkgs/coolercontrol-custom-device/package.nix { };
          garage-ui = server.callPackage ./pkgs/garage-ui/package.nix { };
          netbootxyz-snponly = server.callPackage ./pkgs/netbootxyz-snponly/package.nix { };
          zot = server.callPackage ./pkgs/zot/package.nix { };
        };

      # Every host's mySystem.dnsRecords as the manifest the cluster applies; scripts/dns-records.sh writes it to
      # kubernetes/dns/dnsendpoint.yaml.
      lib.dnsEndpoint = import ./nixos/dns-endpoint.nix {
        inherit (nixpkgs) lib;
        configurations = inputs.self.nixosConfigurations;
      };

      checks.${system} = {
        # Fails at evaluation, so `nix flake check --no-build` (CI) catches a manifest that is out of date.
        dns-records =
          if builtins.readFile ./kubernetes/dns/dnsendpoint.yaml == inputs.self.lib.dnsEndpoint then
            nixpkgs.legacyPackages.${system}.emptyFile
          else
            throw "kubernetes/dns/dnsendpoint.yaml is out of date: run scripts/dns-records.sh and commit the result.";
        disk-bios-system = diskBiosCheck.config.system.build.toplevel;
        # The NAS's services on throwaway pools. Evaluated in CI; run by hand (nixos/tests/nas.nix).
        nas = import ./nixos/tests/nas.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          inherit (nixpkgs-stable) lib;
          nas = inputs.self.nixosConfigurations.nas.config;
          modules = baseModules ++ [ ./nixos/hosts/nas ];
          specialArgs = { inherit inputs; };
        };
        disk-bios-disko = diskBiosCheck.config.system.build.diskoScript;
        # Limine's menu and boot in a VM, on the nixpkgs of each kind of machine. Evaluated in CI; run by hand
        # (nixos/tests/limine.nix).
        limine-desktop = import ./nixos/tests/limine.nix {
          pkgs = nixpkgs.legacyPackages.${system};
          inherit (nixpkgs) lib;
          modules = [
            ./nixos/modules/secure-boot.nix
            inputs.lanzaboote.nixosModules.lanzaboote
          ];
          specialArgs = { inherit inputs; };
          secureBoot = true;
        };
        limine-server = import ./nixos/tests/limine.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          inherit (nixpkgs-stable) lib;
          modules = [ ];
          specialArgs = { inherit inputs; };
          secureBoot = false;
        };
      };

      nixosConfigurations =
        nixpkgs.lib.genAttrs [
          "andys-desktop"
          "todds-desktop"
          "todds-workstation"
        ] mkDesktop
        // nixpkgs.lib.genAttrs [
          "tailscale-exit-01"
          "resolver-01"
          "resolver-02"
          "public-edge"
          "dns-01"
          "dns-02"
          "fluxer"
          "nas"
        ] mkServer;
    };
}
