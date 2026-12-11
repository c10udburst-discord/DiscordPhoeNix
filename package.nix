# Builds a patched Discord Phoenix package at build time.
#
# Flow:
#   1. fetchurl pulls the official `full.distro` (brotli-compressed tar) from
#      Discord's Phoenix CDN, pinned by version + sha256 in versions.json.
#   2. The upstream Vendicated/DiscordPhoenixPatcher (`scripts/patchDesktop.ts`)
#      runs inside the derivation in offline `--input` mode, using Node's
#      native TypeScript type stripping. No network access, no node_modules.
#   3. The patched tree is installed and wrapped like nixpkgs' discord package.
{
  lib,
  stdenv,
  nodejs_24,
  makeWrapper,
  fetchurl,
  autoPatchelfHook,
  makeDesktopItem,
  # Linux runtime libraries. Besides the usual Discord set, wayland/mesa/libva/
  # pipewire/libpulseaudio are dlopen()ed at runtime and must be on
  # LD_LIBRARY_PATH; gstreamer is dlopen()ed for video playback in chat.
  alsa-lib,
  atk,
  at-spi2-atk,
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
  gst_all_1,
  libcxx,
  libdrm,
  libgbm,
  libglvnd,
  libnotify,
  libpulseaudio,
  libuuid,
  libva,
  libx11,
  libxcomposite,
  libxcursor,
  libxdamage,
  libxext,
  libxfixes,
  libxi,
  libxrandr,
  libxrender,
  libxscrnsaver,
  libxshmfence,
  libxtst,
  libxkbcommon,
  mesa,
  nspr,
  nss,
  pango,
  pciutils,
  pipewire,
  systemdLibs,
  wayland,
  # Flake inputs / configuration
  patcher,
  target,
  versions,
  # Enable the optional upstream patch that unlocks the Experiments panel in
  # Settings (on by default).
  experiments ? true,
}:
let
  inherit (lib) optionalString;

  parts = lib.splitString "-" target;
  platform = lib.elemAt parts 0; # linux | osx
  arch = lib.elemAt parts 1; # x64 | arm64
  cfg = versions.${target};
  inherit (cfg) version;
  isLinux = platform == "linux";

  src = fetchurl {
    name = "discord-phoenix-${version}-${target}-full.distro";
    url = cfg.url;
    hash = cfg.sri;
  };

  runtimeLibs = [
    alsa-lib
    atk
    at-spi2-atk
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
    libcxx
    libdrm
    libgbm
    libglvnd
    libnotify
    libpulseaudio
    libuuid
    libva
    libx11
    libxcomposite
    libxcursor
    libxdamage
    libxext
    libxfixes
    libxi
    libxrandr
    libxrender
    libxscrnsaver
    libxshmfence
    libxtst
    libxkbcommon
    mesa
    nspr
    nss
    pango
    pciutils
    pipewire
    stdenv.cc.cc
    systemdLibs
    wayland
  ]
  ++ [
    gst_all_1.gstreamer.out # the attribute itself is the `bin` output
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
  ];

  libPath = lib.makeLibraryPath runtimeLibs;

  # GStreamer doesn't discover plugins via LD_LIBRARY_PATH; the scanner needs
  # the plugin directories explicitly (libgstapp et al. ship in base).
  gstPluginPath = lib.makeSearchPath "lib/gstreamer-1.0" [
    gst_all_1.gstreamer.out # coreelements: capsfilter, queue, appsrc, ...
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
  ];

  desktopItem = makeDesktopItem {
    name = "discord-phoenix";
    desktopName = "Discord Phoenix";
    comment = "Unofficial Discord Phoenix build with the account-access gate patched out";
    exec = "discord-phoenix --url -- %u";
    icon = "discord-phoenix";
    genericName = "Instant Messenger";
    categories = [
      "Network"
      "InstantMessaging"
    ];
    mimeTypes = [ "x-scheme-handler/discord" ];
    # WM_CLASS reported by the Phoenix client windows.
    startupWMClass = "com.discord.libdiscord";
    keywords = [
      "discord"
      "chat"
      "messaging"
    ];
  };

  # The patcher needs Node >= 24 (native TypeScript type stripping) and runs
  # fully offline against the already-downloaded distro archive.
  patchCommand = ''
    ${nodejs_24}/bin/node ${patcher}/scripts/patchDesktop.ts \
      --input "$src" \
      --sha256 ${cfg.sha256} \
      --platform ${platform} \
      --architecture ${arch} \
      ${lib.optionalString (!experiments) "--no-experiments"} \
      --output app
  '';

  linuxInstall = ''
    runHook preInstall

    mkdir -p $out/opt/discord-phoenix $out/bin \
      $out/share/icons/hicolor/512x512/apps
    cp -R app/. $out/opt/discord-phoenix/

    # The Linux distro ships no icon; use the one vendored from Discord's
    # macOS app bundle (assets/discord-phoenix.png).
    install -Dm644 ${./assets/discord-phoenix.png} \
      $out/share/icons/hicolor/512x512/apps/discord-phoenix.png

    # The distro ships a tiny `DiscordDevelopment` shell launcher on top of the
    # real executable; wrap whichever of the two exists.
    main_binary=""
    for candidate in \
      "$out/opt/discord-phoenix/bin/discord-phoenix" \
      "$out/opt/discord-phoenix/bin/DiscordDevelopment" \
      "$out/opt/discord-phoenix/DiscordDevelopment"; do
      if [[ -f "$candidate" ]]; then
        main_binary="$candidate"
        break
      fi
    done
    if [[ -z "$main_binary" ]]; then
      echo "error: no Discord executable found in the patched tree" >&2
      exit 1
    fi
    chmod +x "$main_binary"

    makeWrapper "$main_binary" $out/bin/discord-phoenix \
      --add-flags "''${NIXOS_OZONE_WL:+''${WAYLAND_DISPLAY:+--ozone-platform=wayland --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}" \
      --prefix XDG_DATA_DIRS : "${gtk3}/share/gsettings-schemas/${gtk3.name}/" \
      --prefix GDK_PIXBUF_MODULE_FILE : "${gdk-pixbuf}/lib/gdk-pixbuf-2.0/2.10.0/loaders.cache" \
      --prefix LD_LIBRARY_PATH : "$out/opt/discord-phoenix:$out/opt/discord-phoenix/lib/discord-phoenix:${libPath}" \
      --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : "${gstPluginPath}"

    ln -s "${desktopItem}/share/applications" $out/share/

    runHook postInstall
  '';

  osxInstall = ''
    runHook preInstall

    mkdir -p $out/Applications $out/bin

    app_dir=$(find "$PWD/app" -maxdepth 1 -mindepth 1 -name '*.app' -print -quit)
    if [[ -z "$app_dir" ]]; then
      echo "error: no .app bundle found in the patched tree" >&2
      exit 1
    fi
    cp -R "$app_dir" "$out/Applications/"

    inner_binary=$(find "$out/Applications/$(basename "$app_dir")/Contents/MacOS" -maxdepth 1 -type f -perm -u+x -print -quit)
    if [[ -z "$inner_binary" ]]; then
      echo "error: no executable found inside the app bundle" >&2
      exit 1
    fi

    # Patching invalidates Discord's code signature. When building on macOS,
    # restore a runnable state with an ad-hoc signature.
    ${optionalString stdenv.hostPlatform.isDarwin ''
      codesign --force --deep --sign - "$out/Applications/$(basename "$app_dir")" || \
        echo "warning: ad-hoc codesign failed; the app may need manual re-signing" >&2
    ''}

    makeWrapper "$inner_binary" $out/bin/discord-phoenix

    runHook postInstall
  '';
in
stdenv.mkDerivation (finalAttrs: {
  pname = "discord-phoenix";
  inherit version src;

  nativeBuildInputs = [
    nodejs_24
    makeWrapper
  ]
  ++ lib.optionals isLinux [ autoPatchelfHook ];

  buildInputs = lib.optionals isLinux runtimeLibs;

  strictDeps = true;
  dontUnpack = true;
  # The payloads are prebuilt upstream binaries; strip only hurts debuggability.
  dontStrip = true;
  # The macOS bundle is copied as-is on any host, so skip fixups that assume
  # the host's binary format.
  dontPatchELF = !isLinux;
  dontPatchShebangs = !isLinux;

  buildPhase = ''
    runHook preBuild
    ${patchCommand}
    runHook postBuild
  '';

  installPhase =
    if isLinux then linuxInstall else osxInstall;

  passthru = {
    inherit target cfg;
  };

  meta = with lib; {
    description = "Discord Phoenix (unofficial) with the account-access gate patched out";
    longDescription = ''
      A Nix-built Discord Phoenix package. The official Phoenix build is
      downloaded from Discord's update servers at build time, patched with
      Vendicated's DiscordPhoenixPatcher to remove the account-access gate
      (and to enable the Experiments panel in Settings), then installed and
      wrapped like any other Nix package. The Phoenix client is an integrated
      build with its self-updater disabled, so the Nix build stays
      authoritative; update via `nix run .#update` plus a rebuild instead.
    '';
    homepage = "https://github.com/Vendicated/DiscordPhoenixPatcher";
    license = licenses.unfree; # the Phoenix binaries themselves are Discord's proprietary software
    # Every target is pure file assembly, so any host can build any target;
    # the produced app only *runs* on its own platform/arch.
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
      "x86_64-darwin"
      "aarch64-darwin"
    ];
    mainProgram = "discord-phoenix";
    sourceProvenance = [ sourceTypes.binaryNativeCode ];
  };
})