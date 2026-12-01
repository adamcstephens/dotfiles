{
  lib,
  cmake,
  fetchFromGitHub,
  freerdp,
  hicolor-icon-theme,
  ninja,
  nix-update-script,
  openssh,
  pkg-config,
  qt6,
  qt6Packages,
  stdenv,
  tmux,
  yaml-cpp,
  zlib,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "puddlejumper";
  version = "0-unstable-2026-11-29";
  __structuredAttrs = true;
  strictDeps = true;

  src = fetchFromGitHub {
    owner = "undefinedopcode";
    repo = "puddlejumper";
    rev = "8d503cac7b6717bbb0021b14a0fdabb576740daf";
    hash = "sha256-ycvK+lCfZe8hMWxlBxeFMoEaLuU5GEpqznTQVgSYDoA=";
  };

  nativeBuildInputs = [
    cmake
    ninja
    pkg-config
    qt6.wrapQtAppsHook
  ];

  buildInputs = [
    freerdp
    hicolor-icon-theme
    qt6.qtbase
    qt6Packages.qtkeychain
    qt6.qtsvg
    qt6.qtwayland
    qt6.qtwebengine
    qt6.qtwebsockets
    yaml-cpp
    zlib
  ];

  qtWrapperArgs = [
    "--prefix"
    "PATH"
    ":"
    (lib.makeBinPath [
      openssh
      tmux
    ])
  ];

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "A Qt based terminal supporting local, tmux, vnc/apple screensharing, rdp, and Rex sessions";
    homepage = "https://github.com/undefinedopcode/puddlejumper";
    license = lib.licenses.gpl2Plus;
    maintainers = with lib.maintainers; [ ];
    mainProgram = "puddlejumper";
    platforms = lib.platforms.linux;
  };
})
