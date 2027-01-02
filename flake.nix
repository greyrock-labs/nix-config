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

    # systemd-boot with Secure Boot, for servers (nixos/modules/secure-boot.nix); not in nixpkgs. It builds with their nixpkgs.
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs-stable";
    };

    # Pull deployment of main (nixos/modules/comin.nix); not in nixpkgs.
    comin = {
      url = "github:nlewo/comin/v0.15.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The hosts' secrets from encrypted files (nixos/modules/secrets.nix); not in nixpkgs.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Claude Code (nixos/home/packages.nix), from sadjow/claude-code-nix: it follows Anthropic's releases within hours,
    # nixpkgs days later. The commit is pinned here, not only in flake.lock, so Renovate updates this input on its own
    # and automerges it (.renovate/autoMerge.json5); without a pinned rev only the weekly lock file maintenance moves it.
    claude-code = {
      url = "github:sadjow/claude-code-nix/3a36e9c40b26f3dc6a9de3c019215c0779833541";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Only for discord-phoenix's recipe (packages below), merged into nixpkgs 2026-12-27 and not in nixos-unstable yet.
    # Unused once `nixpkgs` has the package: lib.notices below then says to remove this input.
    nixpkgs-master.url = "github:nixos/nixpkgs/master";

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
      # enables. The kind decides the nixpkgs release and whether the desktop modules, which need home-manager and
      # gaze (both follow unstable), are there at all.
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
        inputs.sops-nix.nixosModules.sops
        inputs.lanzaboote.nixosModules.lanzaboote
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
          # Our nixpkgs' recipe as soon as it has one, until then nixpkgs master's
          discord-phoenix = desktop.callPackage ./pkgs/discord-phoenix/package.nix {
            recipe =
              desktop.discord-phoenix
                or (desktop.callPackage "${inputs.nixpkgs-master}/pkgs/by-name/di/discord-phoenix/package.nix" { });
          };
          smart-video-wallpaper-reborn =
            desktop.callPackage ./pkgs/smart-video-wallpaper-reborn/package.nix
              { };
          xivlauncher-rb = desktop.callPackage ./pkgs/xivlauncher-rb/package.nix { };
          caddy-desec = server.callPackage ./pkgs/caddy-desec/package.nix { };
          caddy-l4 = server.callPackage ./pkgs/caddy-l4/package.nix { };
          coolercontrol-custom-device = server.callPackage ./pkgs/coolercontrol-custom-device/package.nix { };
          netbootxyz-snponly = server.callPackage ./pkgs/netbootxyz-snponly/package.nix { };
          # From the desktops' nixpkgs, although it is for the NAS: the servers' release has an older one.
          rustfs = desktop.callPackage ./pkgs/rustfs/package.nix { };
          zot = server.callPackage ./pkgs/zot/package.nix { };
        };

      # Every host's mySystem.dnsRecords as the manifest the cluster applies; scripts/dns-records.sh writes it to
      # kubernetes/dns/dnsendpoint.yaml.
      lib.dnsEndpoint = import ./nixos/dns-endpoint.nix {
        inherit (nixpkgs) lib;
        configurations = inputs.self.nixosConfigurations;
      };

      # Clean-ups that became possible, one Markdown line each. scripts/closure-diff.sh puts them on top of the comment CI
      # posts on a pull request that changes flake.lock; they block nothing.
      lib.notices = nixpkgs.lib.optional (nixpkgs.legacyPackages.${system} ? discord-phoenix) (
        "`nixpkgs` now has `discord-phoenix` and our package uses its recipe. After this merges, remove the input "
        + "`nixpkgs-master`, the fallback in `packages` and this notice (`flake.nix`), and the row and paragraph in "
        + "`docs/dependencies.md`. `pkgs/discord-phoenix` stays while Discord's builds expire."
      );

      checks.${system} = {
        # Fails at evaluation, so `nix flake check --no-build` (CI) catches a manifest that is out of date.
        dns-records =
          if builtins.readFile ./kubernetes/dns/dnsendpoint.yaml == inputs.self.lib.dnsEndpoint then
            nixpkgs.legacyPackages.${system}.emptyFile
          else
            throw "kubernetes/dns/dnsendpoint.yaml is out of date: run scripts/dns-records.sh and commit the result.";
        disk-bios-system = diskBiosCheck.config.system.build.toplevel;
        # Formatting, scripts and workflows (scripts/flake-lint.sh).
        lint = import ./nixos/tests/lint.nix {
          pkgs = nixpkgs.legacyPackages.${system};
          src = inputs.self;
        };
        # The NAS's services on throwaway pools (scripts/flake-vm-tests.sh).
        nas = import ./nixos/tests/nas.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          inherit (nixpkgs-stable) lib;
          nas = inputs.self.nixosConfigurations.nas;
          modules = baseModules ++ [ ./nixos/hosts/nas ];
          specialArgs = { inherit inputs; };
        };
        # Knot Resolver as the VPS resolvers run it (scripts/flake-vm-tests.sh).
        knot = import ./nixos/tests/knot.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          resolver = inputs.self.nixosConfigurations.resolver-02;
        };
        # The router's DHCP, names and network boot (scripts/flake-vm-tests.sh).
        dhcp = import ./nixos/tests/dhcp.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          inherit (nixpkgs-stable) lib;
          modules = baseModules;
          specialArgs = { inherit inputs; };
        };
        # The router's links, firewall, routes and IPv6 (scripts/flake-vm-tests.sh).
        gateway = import ./nixos/tests/gateway.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          inherit (nixpkgs-stable) lib;
          modules = baseModules;
          specialArgs = { inherit inputs; };
        };
        # The DNS nodes (scripts/flake-vm-tests.sh).
        dns = import ./nixos/tests/dns.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          inherit (nixpkgs-stable) lib;
          modules = baseModules;
          specialArgs = { inherit inputs; };
          resolver = inputs.self.nixosConfigurations.resolver-02;
        };
        # Secrets from sops files (scripts/flake-vm-tests.sh).
        sops = import ./nixos/tests/sops.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          inherit (nixpkgs-stable) lib;
          modules = baseModules;
          specialArgs = { inherit inputs; };
        };
        disk-bios-disko = diskBiosCheck.config.system.build.diskoScript;
        # Limine's menu and boot in a VM (scripts/flake-vm-tests.sh).
        limine = import ./nixos/tests/limine.nix {
          pkgs = nixpkgs.legacyPackages.${system};
          inherit (nixpkgs) lib;
          modules = [
            ./nixos/modules/secure-boot.nix
            inputs.lanzaboote.nixosModules.lanzaboote
          ];
          specialArgs = { inherit inputs; };
        };
        # The same for a server with Secure Boot, from the servers' nixpkgs.
        limine-server = import ./nixos/tests/limine.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          inherit (nixpkgs-stable) lib;
          desktop = false;
          modules = [
            ./nixos/modules/secure-boot.nix
            inputs.lanzaboote.nixosModules.lanzaboote
          ];
          specialArgs = { inherit inputs; };
        };
        # The installer that needs no network, for the router.
        installer = import ./nixos/tests/installer.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          inherit (nixpkgs-stable) lib;
          modules = baseModules;
          specialArgs = { inherit inputs; };
        };
        # Systems that do not start, and a machine that hangs, as on the router.
        boot-fallback = import ./nixos/tests/boot-fallback.nix {
          pkgs = nixpkgs-stable.legacyPackages.${system};
          specialArgs = { inherit inputs; };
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
