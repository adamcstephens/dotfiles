{
  lib,
  stdenv,
  rustPlatform,
  fetchFromGitHub,
  aws-lc,
  sqlite,
  libicns,
  pkg-config,
  copyDesktopItems,
  makeDesktopItem,
  fontconfig,
  freetype,
  libxcb,
  libxkbcommon,
  libGL,
  vulkan-loader,
  wayland,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  pname = "panda-reader";
  version = "0.2.15";

  src = fetchFromGitHub {
    owner = "yuhangch";
    repo = "panda-reader";
    tag = "v${finalAttrs.version}";
    hash = "sha256-1nhn0Y8yqNoRqJOU2xy40VoZ5JtaVFC4AieoQ3A0H5Y=";
  };

  cargoHash = "sha256-fS24J1ObrsT91+brTNiU6G7kA3z739FxoGrTmw5mjKc=";

  nativeBuildInputs = [
    pkg-config
  ]
  ++ lib.optionals stdenv.hostPlatform.isDarwin [ libicns ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [ copyDesktopItems ];

  buildInputs = [
    aws-lc
    sqlite
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [
    fontconfig
    freetype
    libxcb
    libxkbcommon
  ];

  desktopItems = lib.optionals stdenv.hostPlatform.isLinux [
    (makeDesktopItem {
      name = "panda-reader";
      desktopName = "Panda Reader";
      exec = "panda-reader";
      icon = "panda-reader";
      categories = [
        "Network"
        "News"
      ];
    })
  ];

  postInstall =
    lib.optionalString stdenv.hostPlatform.isDarwin ''
      contents="$out/Applications/Panda Reader.app/Contents"
      mkdir -p "$contents"/{MacOS,Resources}
      mv "$out/bin/panda-reader"* "$contents/MacOS/"
      ln -s "$contents/MacOS/panda-reader" "$out/bin/panda-reader"
      png2icns "$contents/Resources/PandaReader.icns" apps/panda-reader/assets/app-icon.png
      sed --quiet '/^<?xml/,/^<\/plist>/p' .github/scripts/bundle-macos.sh > "$contents/Info.plist"
      substituteInPlace "$contents/Info.plist" --replace-fail "\''${VERSION}" "${finalAttrs.version}"
    ''
    + lib.optionalString stdenv.hostPlatform.isLinux ''
      install -Dm644 apps/panda-reader/assets/app-icon.png \
        "$out/share/icons/hicolor/512x512/apps/panda-reader.png"
    '';

  # GPUI loads the display and graphics backends with dlopen.
  postFixup = lib.optionalString stdenv.hostPlatform.isLinux ''
    patchelf --add-rpath ${
      lib.makeLibraryPath [
        libGL
        vulkan-loader
        wayland
      ]
    } "$out/bin/panda-reader"
  '';

  meta = {
    description = "Desktop RSS reader with local storage and Miniflux sync";
    homepage = "https://github.com/yuhangch/panda-reader";
    changelog = "https://github.com/yuhangch/panda-reader/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    maintainers = [ lib.maintainers.adamcstephens ];
    mainProgram = "panda-reader";
    platforms = [
      "aarch64-darwin"
      "aarch64-linux"
      "x86_64-linux"
    ];
  };
})
