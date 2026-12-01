{
  lib,
  fetchFromGitHub,
  fetchurl,
  fontconfig,
  hicolor-icon-theme,
  libnotify,
  libxkbcommon,
  nix-update-script,
  openssh,
  pkg-config,
  qt6,
  rustPlatform,
  wayland,
  zig,
}:

let
  vtVersion = "1.0.2";
  vtArchive = "libghostty-vt-${vtVersion}";
  vtRelease = "https://release.files.ghostty.org/libghostty-vt/${vtVersion}";
  vtSrc = fetchurl {
    url = "${vtRelease}/${vtArchive}.tar.gz";
    hash = "sha256-Hcr6ijNX86a79PJpbmHeYRQAxUaVGHFnk9//018Aiz4=";
  };
  vtDeps = fetchurl {
    url = "${vtRelease}/${vtArchive}-deps.tar.gz";
    hash = "sha256-xWFW2+qC/fcfE78NcEzfQ5O2oEII1/lpHg1/YMf5yk0=";
  };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "little-arms";
  version = "0.1.2";
  __structuredAttrs = true;

  src = fetchFromGitHub {
    owner = "ryanrhughes";
    repo = "little-arms";
    tag = "v${finalAttrs.version}";
    hash = "sha256-xsLlZ+pHGilJQFKrxvnKauh+zHMgy2gVDmw5i6E2O1M=";
  };

  cargoHash = "sha256-ktYg4WJpiDS2bzknEU7+1jUrUgRtEI+hVbjuSh/a3og=";

  nativeBuildInputs = [
    pkg-config
    qt6.qtbase
    qt6.wrapQtAppsHook
    zig
  ];

  nativeCheckInputs = [ openssh ];

  buildInputs = [
    fontconfig
    hicolor-icon-theme
    libxkbcommon
    qt6.qtbase
    qt6.qtdeclarative
    qt6.qtshadertools
    qt6.qtsvg
    qt6.qtwayland
    wayland
  ];

  dontUseZigConfigure = true;
  dontUseZigBuild = true;
  dontUseZigCheck = true;
  dontUseZigInstall = true;

  postPatch = ''
    # Resolve the generated C++ archive's references before scanning libghostty-vt.
    substituteInPlace app/build.rs \
      --replace-fail 'println!("cargo::rustc-link-lib=static=ghostty-vt");' \
        'println!("cargo::rustc-link-arg={}", vt_lib.join("libghostty-vt.a").display());'
  '';

  preBuild = ''
    export QMAKE=${qt6.env "little-arms-qt" [ qt6.qtdeclarative ]}/bin/qmake
    export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-cache"
    export LIBGHOSTTY_VT_SOURCES="$TMPDIR/vt-sources"
    mkdir -p "$LIBGHOSTTY_VT_SOURCES"
    ln -s ${vtSrc} "$LIBGHOSTTY_VT_SOURCES/${vtArchive}.tar.gz"
    ln -s ${vtDeps} "$LIBGHOSTTY_VT_SOURCES/${vtArchive}-deps.tar.gz"
    bash scripts/build-libghostty-vt.sh
  '';

  qtWrapperArgs = [
    "--prefix"
    "PATH"
    ":"
    (lib.makeBinPath [
      libnotify
      openssh
    ])
  ];

  postInstall = ''
    install -Dm644 packaging/little-arms.desktop "$out/share/applications/little-arms.desktop"
    install -Dm644 packaging/icons/little-arms.svg "$out/share/icons/hicolor/scalable/apps/little-arms.svg"
    install -Dm644 -t "$out/share/licenses/little-arms" LICENSE LICENSES/{lucide-ISC,feather-MIT}.txt
    cp -r third_party/libghostty-vt/share/licenses/libghostty-vt "$out/share/licenses/little-arms/"
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Native Linux desktop client for Rex";
    homepage = "https://github.com/ryanrhughes/little-arms";
    changelog = "https://github.com/ryanrhughes/little-arms/releases/tag/${finalAttrs.src.tag}";
    license = with lib.licenses; [
      isc
      mit
    ];
    maintainers = with lib.maintainers; [ ];
    mainProgram = "little-arms";
    platforms = lib.platforms.linux;
  };
})
