{
  config,
  dotlib,
  lib,
  pkgs,
  ...
}:
let
  tea-wrapped = pkgs.symlinkJoin {
    name = "tea-wrapped";
    paths = [ pkgs.tea ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/tea" \
        --set GITEA_INSTANCE_URL https://git.junco.dev \
        --run ${lib.escapeShellArg ''
          token=$(<${lib.escapeShellArg config.onenix.secrets.forgejo-token.path}) || exit 1
          export GITEA_TOKEN="''${token:?empty Forgejo token}"
        ''}
    '';
  };
in
{
  imports = [
    ../gh
  ];

  home.packages = [
    pkgs.git
    pkgs.git-extras
  ]
  ++ lib.optionals config.dotfiles.dev.enable [
    pkgs.lazygit
    (pkgs.writeShellScriptBin "lg" "exec ${lib.getExe pkgs.lazygit} $@")
    pkgs.forgejo-cli
    (if config.onenix.enable then tea-wrapped else pkgs.tea)
  ];

  smfh.xdg.config.files = {
    "git/config".source = dotlib.source "apps/git/gitconfig";
    "git/ignore".source = dotlib.source "apps/git/ignore";
  };
}
