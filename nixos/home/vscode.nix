{ lib, pkgs, ... }:
let
  # The extensions the dotfiles installed (.chezmoidata/packages.yaml, vscode.common) plus the ones VS Code pulled in as
  # dependencies. Those nixpkgs has are taken from it (pinned by flake.lock); the rest are pinned marketplace
  # packages below.
  fromNixpkgs = [
    "catppuccin.catppuccin-vsc"
    "catppuccin.catppuccin-vsc-icons"
    "editorconfig.editorconfig"
    "golang.go"
    "ms-azuretools.vscode-docker"
    "ms-azuretools.vscode-containers"
    "ms-kubernetes-tools.vscode-kubernetes-tools"
    "ms-python.debugpy"
    "ms-python.python"
    "ms-python.vscode-pylance"
    "ms-python.vscode-python-envs"
    "ms-vscode-remote.remote-containers"
    "ms-vscode-remote.remote-ssh"
    "ms-vscode-remote.remote-ssh-edit"
    "ms-vscode.remote-explorer"
    "ndonfris.fish-lsp"
    "nefrob.vscode-just-syntax"
    "oxc.oxc-vscode"
    "redhat.vscode-yaml"
    "samuelcolvin.jinjahtml"
    "tamasfe.even-better-toml"
  ];

  # Not in nixpkgs: fetched from the marketplace at the version that was installed, pinned by hash. A new version means
  # a new version and hash here (docs/migration/home.md#vscode-extensions); Renovate does not track these.
  fromMarketplace = pkgs.vscode-utils.extensionsFromVscodeMarketplace [
    {
      publisher = "fanaticpythoner";
      name = "better-todo-tree";
      version = "1.3.4";
      sha256 = "sha256-TWmH07GAnCTeyBfpmUKJY/Q+5GI5sZsdHsmQ58u7HR4=";
    }
    {
      publisher = "fnando";
      name = "linter";
      version = "0.0.19";
      sha256 = "sha256-j+xSiKy2XqSEY1PbEKgaYYcr7d74DEgZxcTr0/qidI0=";
    }
    {
      publisher = "helm-ls";
      name = "helm-ls";
      version = "1.5.1";
      sha256 = "sha256-jSpz+BQrDsknL2D2jsdost2HmopUDJVSmZARZgTn1sM=";
    }
    {
      publisher = "hverlin";
      name = "mise-vscode";
      version = "1.32.0";
      sha256 = "sha256-/n8wgyNIF3fxV54FMYayMIZn0VzCdf9BWvK22gI/Og8=";
    }
    {
      publisher = "ionutvmi";
      name = "path-autocomplete";
      version = "1.26.0";
      sha256 = "sha256-DVHAhQnc78yf1dwjmRxhWNYCsSiYlvJlmqhtO4jKofE=";
    }
    {
      publisher = "jinliming2";
      name = "vscode-go-template";
      version = "0.2.1";
      sha256 = "sha256-kvWaSuE4O98fXU+EKkplFI0Cfy2I7IiJ0/hXrVsk+6g=";
    }
    {
      publisher = "luisfontes19";
      name = "vscode-swissknife";
      version = "1.8.9";
      sha256 = "sha256-I6q4k9K9C2k6GLqvI9HSiDwKjRK5ZjT/MP9dA8yZ060=";
    }
    {
      publisher = "orta";
      name = "vscode-jest";
      version = "6.4.4";
      sha256 = "sha256-aAS52nwAtoMxrFoWD2Ow4LSKgCiBEZvAP6H2xYXMUzY=";
    }
    {
      publisher = "savh";
      name = "json5-kit";
      version = "0.5.0";
      sha256 = "sha256-wn5+jOmBHyVhBMVpzYWGxOIwvch0FrmeYgRPOUr5zl8=";
    }
  ];
in
{
  programs.vscode = {
    enable = true;
    # Microsoft's build (unfree), as on the old install, because Remote SSH and Dev Containers need it.
    package = pkgs.vscode;
    profiles.default = {
      # The dotfiles' settings.json, as it is (JSON with comments).
      userSettings = ./files/vscode/settings.json;
      extensions =
        map (id: lib.getAttrFromPath (lib.splitString "." id) pkgs.vscode-extensions) fromNixpkgs
        ++ fromMarketplace;
    };
  };
}
