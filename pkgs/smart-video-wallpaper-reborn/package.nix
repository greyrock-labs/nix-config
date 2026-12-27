# Smart Video Wallpaper Reborn (https://github.com/luisbocanegra/plasma-smart-video-wallpaper-reborn), a Plasma wallpaper
# plugin that plays videos on the desktop and the lock screen (nixos/modules/video-wallpaper.nix). Not in nixpkgs. Built from
# source: the release archive lacks the compiled part that follows Plasma's day and night cycle.
#
# To update: Renovate bumps `version` (github-releases, the regex manager in .renovaterc.json5); the Flake check fills in
# `hash` on the pull request (scripts/update-package-hashes.sh).
{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  gettext,
  glib,
  kdePackages,
}:

stdenv.mkDerivation rec {
  pname = "smart-video-wallpaper-reborn";
  # renovate: datasource=github-releases depName=luisbocanegra/plasma-smart-video-wallpaper-reborn
  version = "2.18.0";

  src = fetchFromGitHub {
    owner = "luisbocanegra";
    repo = "plasma-smart-video-wallpaper-reborn";
    tag = "v${version}";
    hash = "sha256-X0MaX9XQVoXpI4/uKmZfIjUDNYebpd/r6CMxsh2ONgs=";
  };

  nativeBuildInputs = [
    cmake
    gettext
    kdePackages.extra-cmake-modules
  ];

  buildInputs = with kdePackages; [
    kcmutils
    ki18n
    knighttime
    libplasma
    qtdeclarative
  ];

  # A library for plasmashell to load, no programs to wrap.
  dontWrapQtApps = true;

  postPatch = ''
    substituteInPlace package/contents/ui/tools/gdbus_get_signal.sh \
      --replace-fail 'gdbus monitor' '${lib.getExe' glib "gdbus"} monitor'
  '';

  meta = {
    description = "Plasma wallpaper plugin that plays videos on the desktop and the lock screen";
    homepage = "https://github.com/luisbocanegra/plasma-smart-video-wallpaper-reborn";
    license = lib.licenses.gpl2Plus;
    platforms = lib.platforms.linux;
  };
}
