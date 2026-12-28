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
    # Discord's Rust client, next to the Electron one (apps.nix); early access needs Nitro. Kept current by Renovate, because
    # its builds expire (pkgs/discord-phoenix)
    inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.discord-phoenix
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
    kubernetes-helm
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
  ];
}
