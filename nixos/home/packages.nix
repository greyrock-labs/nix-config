{ pkgs, inputs, ... }:
{
  # Todd's own applications, development tools and theme (users/todd.nix). What every desktop user has is in apps.nix, system
  # utilities in nixos/modules/packages.nix, the shell and terminal tools in shell.nix, VS Code in vscode.nix, the gaming
  # stack in the gaming trait.
  # docs/migration/packages.md says where every package on the old install went.
  home.packages = with pkgs; [
    # Desktop applications
    alacritty
    bambu-studio
    bcompare
    lmstudio
    meld
    fluxer-bin
    winbox
    xsettingsd

    # Development and operations
    ansible
    cilium-cli
    # From sadjow/claude-code-nix (flake input claude-code), which ships Anthropic's releases sooner than nixpkgs
    inputs.claude-code.packages.${pkgs.stdenv.hostPlatform.system}.claude-code
    crun
    docker-compose
    doctl
    doggo
    fzf
    garage_2
    git
    google-cloud-sdk
    gum
    helm
    just
    lazygit
    libsecret
    kustomize
    kubectl
    mise
    openbao
    shellcheck
    stern
    yq-go

    # Theme: Catppuccin Mocha with the Mauve accent
    catppuccin-cursors.mochaRosewater
    catppuccin-gtk
    (catppuccin-kde.override {
      flavour = [ "mocha" ];
      accents = [ "mauve" ];
    })
    catppuccin-kvantum
    papirus-folders
  ];
}
