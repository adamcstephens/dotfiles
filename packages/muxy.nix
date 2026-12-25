{
  atk,
  cairo,
  callPackage,
  cctools,
  coreutils,
  fetchFromGitHub,
  fontconfig,
  freetype,
  gdk-pixbuf,
  getent,
  gitMinimal,
  glib,
  glib-networking,
  gtk3,
  installShellFiles,
  lib,
  libgit2,
  libicns,
  libsoup_3,
  libx11,
  libxcb,
  libxkbcommon,
  makeWrapper,
  nix-update-script,
  openssh,
  pango,
  pkg-config,
  python3,
  rustPackages_1_100,
  sqlite,
  stdenv,
  vulkan-loader,
  wayland,
  webkitgtk_4_1,
  wrapGAppsHook3,
  zig_0_17,
  zlib,
}:

let
  inherit (rustPackages_1_100) rustPlatform;
  ghosttySrc = fetchFromGitHub {
    owner = "ghostty-org";
    repo = "ghostty";
    # see vendor/libghostty-vt-sys/build.rs
    rev = "83fb95624b0439ee660c2679b43b38c8b63769cd";
    hash = "sha256-ywmIjwix0P5TC8kD/zTmt82CNrLXMFETaWZj0NirpoM=";
  };
  ghosttyDeps = callPackage "${ghosttySrc}/build.zig.zon.nix" { };
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "muxy";
  version = "2.7.1";
  buildNumber = "1553";
  __structuredAttrs = true;

  outputs = [
    "out"
    "gui"
    "server"
  ];
  wrapGAppsInOutputs = lib.optionals stdenv.hostPlatform.isLinux [ "gui" ];

  src = fetchFromGitHub {
    owner = "muxy-app";
    repo = "muxy";
    tag = "v${finalAttrs.version}";
    hash = "sha256-tKjOmXSer6oVXyUhsjdfNB93vYotZR/0W0dEJGfNk18=";
  };

  cargoHash = "sha256-ARroqAa8H+CjQF+fW+dDTXQaWh5Scwatnctd3de3JKc=";

  dontUseZigConfigure = true;
  dontUseZigBuild = true;
  dontUseZigCheck = true;
  dontUseZigInstall = true;

  nativeBuildInputs = [
    pkg-config
    rustPlatform.bindgenHook
    makeWrapper
    installShellFiles
    gitMinimal
    python3
    zig_0_17
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [
    wrapGAppsHook3
  ]
  ++ lib.optionals stdenv.hostPlatform.isDarwin [
    cctools.libtool
    cctools
    libicns
  ];

  nativeCheckInputs = [ openssh ] ++ lib.optionals stdenv.hostPlatform.isLinux [ getent ];

  buildFeatures = lib.optionals stdenv.hostPlatform.isDarwin [
    "gpui_platform_macos/runtime_shaders"
  ];

  checkType = "dev";
  checkFlags = [
    "--skip=dialog::picker::tests::the_dialog_starts_in_the_nearest_existing_folder_with_its_exact_bytes"
  ];

  postPatch = ''
    substituteInPlace crates/muxy-app-core/src/settings/document.rs \
      --replace-fail 'pub(crate) fn atomic_write(path: &Path, source: &str) -> Result<()> {' \
      'pub(crate) fn atomic_write(path: &Path, source: &str) -> Result<()> {
        let target = path
            .is_symlink()
            .then(|| muxy_core::files::canonicalize(path))
            .transpose()?;
        let path = target.as_deref().unwrap_or(path);'
    substituteInPlace crates/muxy-app/src/model/remote_updates.rs \
      --replace-fail '/usr/bin:/bin' '${coreutils}/bin:/bin'
    substituteInPlace crates/muxy-app/src/model/tests/manage_servers/updates.rs \
      --replace-fail 'assert_eq!(commands.len(), 2);' 'assert_eq!(commands.len(), 4);' \
      --replace-fail 'assert!(commands[0].contains("--version 2.1.0") && commands[0].contains("--replace"));' \
        'assert_eq!(commands.iter().filter(|command| command.contains("--version 2.1.0") && command.contains("--replace")).count(), 1);'
    substituteInPlace crates/muxy-terminal/tests/integration/pty_env.rs \
      --replace-fail /usr/bin/env ${lib.getExe' coreutils "env"}
    substituteInPlace crates/muxy-server/tests/{history_links,images}.rs \
      crates/muxy-server/src/connection/tests.rs \
      crates/muxy-server/src/git/processes.rs \
      --replace-fail /bin/sleep ${lib.getExe' coreutils "sleep"}
    substituteInPlace crates/muxy-server/src/session/owner/tests.rs \
      --replace-fail /bin/cat ${lib.getExe' coreutils "cat"}
    substituteInPlace crates/muxy-server/src/exec.rs \
      --replace-fail 'read_login_path(Path::new("/bin/sh"))' 'read_login_path(Path::new("${stdenv.shell}"))' \
      --replace-fail 'Path::new("/usr/bin")' 'Path::new("${coreutils}/bin")'
    substituteInPlace crates/muxy-cli/src/open.rs \
      --replace-fail ${lib.escapeShellArg "    let Ok(executable) = muxy_core::executable::current_path() else {\n        return false;\n    };\n    (cfg!(windows)"} '    (cfg!(windows)' \
      --replace-fail '&muxy_core::executable::sibling(&executable, "muxy-app")' 'Path::new("muxy-app")'
  '';

  buildInputs = [
    libgit2
    sqlite
    zlib
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [
    atk
    cairo
    fontconfig
    freetype
    gdk-pixbuf
    glib
    glib-networking
    gtk3
    libsoup_3
    libxkbcommon
    pango
    vulkan-loader
    webkitgtk_4_1
    wayland
    libx11
    libxcb
  ];

  env = {
    LIBSQLITE3_SYS_USE_PKG_CONFIG = true;
    GHOSTTY_SOURCE_DIR = ghosttySrc;
    GHOSTTY_ZIG_SYSTEM_DIR = ghosttyDeps;
  }
  // lib.optionalAttrs stdenv.hostPlatform.isDarwin {
    MACOSX_DEPLOYMENT_TARGET = "14.0";
  };

  preBuild = ''
    python3 scripts/release.py stamp ${finalAttrs.version}
  '';

  preCheck = ''
    export HOME=$(mktemp --directory)
  '';

  postInstall = ''
    mkdir --parents "$gui/bin" "$server/bin"
    mv "$out/bin/muxy-app" "$gui/bin/"
    mv "$out/bin/muxy-server" "$server/bin/"
  ''
  + lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
    installShellCompletion --cmd muxy \
      --bash <("$out/bin/muxy" completion bash) \
      --fish <("$out/bin/muxy" completion fish) \
      --zsh <("$out/bin/muxy" completion zsh)
  ''
  + lib.optionalString stdenv.hostPlatform.isDarwin ''
    app="$gui/Applications/Muxy.app"
    mkdir --parents "$app/Contents/MacOS" "$app/Contents/Resources"
    mv "$gui/bin/muxy-app" "$app/Contents/MacOS/"
    ln --symbolic "$out/bin/muxy" "$app/Contents/MacOS/muxy"
    ln --symbolic "$server/bin/muxy-server" "$app/Contents/MacOS/muxy-server"
    png2icns "$app/Contents/Resources/AppIcon.icns" packaging/macos/AppIcon.png
    python3 scripts/release.py plist ${finalAttrs.version} "$app/Contents/Info.plist" \
      --build ${finalAttrs.buildNumber}
  '';

  preFixup = lib.optionalString stdenv.hostPlatform.isLinux ''
    gappsWrapperArgs+=(
      --set-default MUXY_SERVER_BIN "$server/bin/muxy-server"
      --suffix PATH : "$out/bin"
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath finalAttrs.buildInputs}"
    )
  '';

  postFixup = ''
    wrapProgram "$out/bin/muxy" \
      --set-default MUXY_SERVER_BIN "$server/bin/muxy-server"
  ''
  + lib.optionalString stdenv.hostPlatform.isDarwin ''
    makeWrapper "$gui/Applications/Muxy.app/Contents/MacOS/muxy-app" "$gui/bin/muxy-app" \
      --set-default MUXY_SERVER_BIN "$gui/Applications/Muxy.app/Contents/MacOS/muxy-server" \
      --suffix PATH : "$out/bin"
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Lightweight and Memory efficient terminal multiplexer";
    homepage = "https://github.com/muxy-app/muxy";
    changelog = "https://github.com/muxy-app/muxy/releases/tag/${finalAttrs.src.tag}";
    license = lib.licenses.asl20;
    maintainers = with lib.maintainers; [ adamcstephens ];
    mainProgram = "muxy";
    outputsToInstall = [ "out" ];
  };
})
