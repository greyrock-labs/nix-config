# Anthropic's Claude Desktop Linux beta, repackaged from the official Debian package. nixpkgs has no package for it.
# Adapted from github:poeck/claude-desktop-nix-flake (MIT); this copy adds pipewire, which the app's native module
# needs, and only packages x86_64, the one architecture here.
#
# To update: Renovate bumps `version` (deb, Anthropic's apt repository, the regex manager in .renovaterc.json5); the Flake
# check fills in `hash` on the pull request (scripts/update-package-hashes.sh).
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  asar,
  autoPatchelfHook,
  makeWrapper,
  wrapGAppsHook3,
  alsa-lib,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  fontconfig,
  freetype,
  gdk-pixbuf,
  glib,
  gtk3,
  libayatana-appindicator,
  libcap_ng,
  libdrm,
  libgbm,
  libGL,
  libnotify,
  libpulseaudio,
  libsecret,
  libseccomp,
  libuuid,
  libva,
  libxkbcommon,
  libx11,
  libxscrnsaver,
  libxcomposite,
  libxcursor,
  libxdamage,
  libxext,
  libxfixes,
  libxi,
  libxrandr,
  libxrender,
  libxtst,
  libxcb,
  mesa,
  nspr,
  nss,
  OVMF,
  pango,
  perl,
  pipewire,
  qemu,
  systemd,
  trash-cli,
  vulkan-loader,
  wayland,
  xdg-utils,
}:

let
  # The app's VM feature looks for UEFI firmware and virtiofsd at Debian paths; installPhase points it at these.
  firmwareCodePath = "${OVMF.fd}/FV/OVMF_CODE.fd";

  runtimeLibs = [
    alsa-lib
    at-spi2-core
    cairo
    cups
    dbus
    expat
    fontconfig
    freetype
    gdk-pixbuf
    glib
    gtk3
    libayatana-appindicator
    libcap_ng
    libdrm
    libgbm
    libGL
    libnotify
    libpulseaudio
    libsecret
    libseccomp
    libuuid
    libva
    libxkbcommon
    mesa
    nspr
    nss
    pango
    pipewire
    stdenv.cc.cc.lib
    systemd
    vulkan-loader
    wayland
    libx11
    libxscrnsaver
    libxcomposite
    libxcursor
    libxdamage
    libxext
    libxfixes
    libxi
    libxrandr
    libxrender
    libxtst
    libxcb
  ];

  runtimeBins = [
    glib
    qemu
    trash-cli
    xdg-utils
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "claude-desktop";
  # renovate: datasource=deb depName=claude-desktop registryUrl=https://downloads.claude.ai/claude-desktop/apt/stable?suite=stable&components=main&binaryArch=amd64
  version = "20.12914.0";

  src = fetchurl {
    url = "https://downloads.claude.ai/claude-desktop/apt/stable/pool/main/c/claude-desktop/claude-desktop_${finalAttrs.version}_amd64.deb";
    hash = "sha256-DJz/qqGj0PjlK5UDUe65M48RCmfr8qLf7bAXrtBaK2E=";
  };

  nativeBuildInputs = [
    dpkg
    asar
    autoPatchelfHook
    makeWrapper
    perl
    wrapGAppsHook3
  ];

  buildInputs = runtimeLibs;

  # For the libraries the app opens at run time. Not LD_LIBRARY_PATH in the wrapper: every program the app starts inherits that, and
  # Firefox then loads this package's older NSS and exits ("version `NSS_3.126' not found").
  appendRunpaths = [ (lib.makeLibraryPath runtimeLibs) ];

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontWrapGApps = true;

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb --fsys-tarfile "$src" | tar --extract --file - --no-same-permissions
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib" "$out/share"
    cp -a usr/lib/claude-desktop "$out/lib/"
    cp -a usr/share/applications usr/share/icons usr/share/doc "$out/share/"
    # The bundled Vulkan loader does not look for drivers in /run/opengl-driver; nixpkgs' does.
    test -f "$out/lib/claude-desktop/libvulkan.so.1"
    ln -sf "${lib.getLib vulkan-loader}/lib/libvulkan.so.1" "$out/lib/claude-desktop/libvulkan.so.1"

    for desktopFile in "$out/share/applications/"*.desktop; do
      substituteInPlace "$desktopFile" \
        --replace-fail "Exec=claude-desktop" "Exec=$out/bin/claude-desktop"
    done

    asarRoot="$(mktemp -d)"
    asar extract "$out/lib/claude-desktop/resources/app.asar" "$asarRoot"
    vmChunk="$(grep -l -F '/usr/share/OVMF/OVMF_CODE_4M.fd' "$asarRoot"/.vite/build/*.js || true)"
    if [[ ! -f "$vmChunk" ]]; then
      echo "Could not identify Claude Desktop VM code chunk" >&2
      exit 1
    fi

    # Each substitution fails the build when its pattern is gone, so an upstream change shows up in CI.
    FIRMWARE_CODE_PATH="${firmwareCodePath}" \
    VIRTIOFSD_PATH="$out/lib/claude-desktop/resources/virtiofsd" \
    perl -0pi -e '
      s{([A-Za-z0-9_\$]+)=process\.arch==="arm64"\?\["/usr/share/AAVMF/AAVMF_CODE\.fd"\]:\["/usr/share/OVMF/OVMF_CODE_4M\.fd","/usr/share/OVMF/OVMF_CODE\.fd"\]}{$1=["$ENV{FIRMWARE_CODE_PATH}"]} or die "failed to patch firmware path\n";
      s{([A-Za-z0-9_\$]+)=\["/usr/libexec/virtiofsd","/usr/bin/virtiofsd"\]}{$1=["$ENV{VIRTIOFSD_PATH}"]} or die "failed to patch virtiofsd path\n";
      s{return ([A-Za-z0-9_\$]+)\.replace\("OVMF_CODE","OVMF_VARS"\)\.replace\("AAVMF_CODE","AAVMF_VARS"\)}{return $1.replace("OVMF_CODE","OVMF_VARS").replace("AAVMF_CODE","AAVMF_VARS").replace("edk2-aarch64-code.fd","edk2-arm-vars.fd")} or die "failed to patch firmware vars path\n";
    ' "$vmChunk"

    # The app replaces its own PATH with a fixed list of root-owned system directories, and xdg-open inherits it. Home Manager
    # installs the browser in /etc/profiles/per-user/<user>/bin, which is root-owned too but not on that list, so links fail
    # with "Could not find the program 'firefox'".
    mapfile -t pathChunks < <(grep -l -F 'CLAUDE_DESKTOP_NARROWED_PATH' "$asarRoot"/.vite/build/*.js)
    if [[ ''${#pathChunks[@]} -eq 0 ]]; then
      echo "Could not identify Claude Desktop PATH code" >&2
      exit 1
    fi
    for pathChunk in "''${pathChunks[@]}"; do
      perl -0pi -e '
        s{("/snap/bin","/run/current-system/sw/bin","/run/current-system/profile/bin")(\],[A-Za-z0-9_\$]+=\["/usr/local/bin","/usr/local/sbin"\])}{$1,"/etc/profiles/per-user/"+require("node:os").userInfo().username+"/bin"$2} or die "failed to patch PATH list\n";
      ' "$pathChunk"
    done

    rm "$out/lib/claude-desktop/resources/app.asar"
    asar pack --unpack "*.node" "$asarRoot" "$out/lib/claude-desktop/resources/app.asar"

    runHook postInstall
  '';

  preFixup = ''
    gappsWrapperArgs+=(
      --prefix PATH : ${lib.makeBinPath runtimeBins}
      --set-default ELECTRON_OZONE_PLATFORM_HINT auto
    )
  '';

  postFixup = ''
    makeWrapper "$out/lib/claude-desktop/claude-desktop" "$out/bin/claude-desktop" \
      "''${gappsWrapperArgs[@]}"
  '';

  meta = {
    description = "Official Claude Desktop Linux beta";
    homepage = "https://claude.ai";
    license = lib.licenses.unfree;
    mainProgram = "claude-desktop";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
