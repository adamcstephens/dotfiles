{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  nix-update-script,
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
  ];

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "A Qt based terminal supporting local, tmux, vnc/apple screensharing, rdp, and Rex sessions";
    homepage = "https://github.com/undefinedopcode/puddlejumper";
    # license = lib.licenses.unfree; # FIXME: nix-init did not find a license
    maintainers = with lib.maintainers; [ ];
    mainProgram = "puddlejumper";
    platforms = lib.platforms.all;
  };
})
