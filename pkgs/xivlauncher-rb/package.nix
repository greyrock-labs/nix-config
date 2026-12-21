# XIVLauncher.Core with the RB patches (https://github.com/rankynbass/XIVLauncher.Core, branch RB-patched), the
# launcher the desktop used on CachyOS (AUR xivlauncher-rb). It is nixpkgs' `xivlauncher` derivation with the fork's
# source: the fork is ~270 commits ahead of upstream, so the stock package is not a substitute.
#
# To update: set `rev` (a commit of the fork, usually a release tag like rb-v1.4.0.13) and `version`, get the new
# source hash with `nix-prefetch-github rankynbass XIVLauncher.Core --rev <rev> --fetch-submodules`, then regenerate
# deps.json (docs/migration/ffxiv.md). Renovate cannot do this: the hash and deps.json are derived.
{
  lib,
  buildDotnetModule,
  fetchFromGitHub,
  dotnetCorePackages,
  sdl3,
  libdecor,
  libsecret,
  glib,
  gnutls,
  aria2,
  steam,
  gst_all_1,
  copyDesktopItems,
  makeDesktopItem,
  makeWrapper,
  # Off, unlike nixpkgs' xivlauncher: inside steam-run's sandbox every program the game starts (JustBackup's 7zr.exe,
  # Browsingway's renderer, dllhost) hangs at startup, and the game gets a Wine server apart from ACT's on the same
  # prefix. Outside it the launcher finds the libraries it loads at run time through nix-ld (docs/migration/ffxiv.md).
  useSteamRun ? false,
}:

let
  rev = "da3435f7080adc28fc8bc8eb12a94a6776f868c7";
in
buildDotnetModule rec {
  pname = "XIVLauncher-RB";
  version = "1.4.0.13";

  src = fetchFromGitHub {
    owner = "rankynbass";
    repo = "XIVLauncher.Core";
    inherit rev;
    hash = "sha256-G7rvh4ZHzJjN4KA2MYbWSNqeFfR4fMpA65kC1VchE6k=";
    fetchSubmodules = true;
  };

  nativeBuildInputs = [
    copyDesktopItems
    makeWrapper
  ];

  buildInputs = with gst_all_1; [
    gstreamer
    gst-plugins-base
    gst-plugins-good
    gst-plugins-bad
    gst-plugins-ugly
    gst-libav
  ];

  projectFile = "src/XIVLauncher.Core/XIVLauncher.Core.csproj";
  nugetDeps = ./deps.json; # generated with the package's passthru.fetch-deps (docs/migration/ffxiv.md)

  # xivlauncher is sensitive to .NET versions; these are the pins nixpkgs' xivlauncher uses
  dotnet-sdk =
    with dotnetCorePackages;
    sdk_10_0
    // {
      inherit (sdk_9_0)
        packages
        targetPackages
        ;
    };

  dotnetFlags = [
    "-p:BuildHash=${rev}"
    "-p:PublishSingleFile=false"
  ];

  postPatch = ''
    substituteInPlace lib/FFXIVQuickLauncher/src/XIVLauncher.Common/Game/Patch/Acquisition/Aria/AriaPatchAcquisition.cs \
      --replace-fail 'ariaPath = "aria2c"' 'ariaPath = "${aria2}/bin/aria2c"'
  '';

  postInstall = ''
    mkdir -p $out/share/pixmaps
    cp src/XIVLauncher.Core/Resources/logo.png $out/share/pixmaps/xivlauncher.png
  '';

  postFixup =
    lib.optionalString useSteamRun (
      let
        steam-run =
          (steam.override {
            extraPkgs = pkgs: [ pkgs.libunwind ];
            extraProfile = ''
              unset TZ
            '';
          }).run;
      in
      ''
        substituteInPlace $out/bin/XIVLauncher.Core \
          --replace-fail 'exec' 'exec ${steam-run}/bin/steam-run'
      ''
    )
    + ''
      # Without steam-run SDL fails with "No available video device"; nix-ld's library directory (the gaming
      # module's programs.nix-ld.libraries) has the graphics libraries it loads at run time.
      wrapProgram $out/bin/XIVLauncher.Core --prefix GST_PLUGIN_SYSTEM_PATH_1_0 ":" "$GST_PLUGIN_SYSTEM_PATH_1_0" ${
        lib.optionalString (
          !useSteamRun
        ) ''--suffix LD_LIBRARY_PATH ":" "/run/current-system/sw/share/nix-ld/lib"''
      }
      # the reference to aria2 gets mangled as UTF-16LE and isn't detectable by nix: https://github.com/NixOS/nixpkgs/issues/220065
      mkdir -p $out/nix-support
      echo ${aria2} >> $out/nix-support/depends
    '';

  executables = [ "XIVLauncher.Core" ];

  runtimeDeps = [
    sdl3
    libdecor
    libsecret
    glib
    gnutls
  ];

  desktopItems = [
    (makeDesktopItem {
      name = "xivlauncher-rb";
      exec = "XIVLauncher.Core";
      icon = "xivlauncher";
      desktopName = "XIVLauncher (RB)";
      comment = meta.description;
      categories = [ "Game" ];
      startupWMClass = "XIVLauncher.Core";
    })
  ];

  meta = {
    description = "Custom launcher for FFXIV with the RB patches";
    homepage = "https://github.com/rankynbass/XIVLauncher.Core";
    license = lib.licenses.gpl3;
    platforms = [ "x86_64-linux" ];
    mainProgram = "XIVLauncher.Core";
  };
}
