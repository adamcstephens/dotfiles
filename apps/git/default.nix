{
  config,
  dotlib,
  lib,
  pkgs,
  ...
}:
let
  forgejoTokenPath = lib.escapeShellArg config.onenix.secrets.forgejo-token.path;
  forgejoCredentialHelper = pkgs.writeShellScript "git-credential-junco" ''
    [[ "$1" == get ]] || exit 0
    token=$(<${forgejoTokenPath}) || exit 1
    printf 'username=oauth2\npassword=%s\n\n' "''${token:?empty Forgejo token}"
  '';

  tea-wrapped = pkgs.symlinkJoin {
    name = "tea-wrapped";
    paths = [ pkgs.tea ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/tea" \
        --set GITEA_INSTANCE_URL https://git.junco.dev \
        --run ${lib.escapeShellArg ''
          token=$(<${forgejoTokenPath}) || exit 1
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

  xdg.configFile."git/config.forgejo".text = ''
    [credential "https://git.junco.dev"]
    helper =
    helper = ${if config.onenix.enable then forgejoCredentialHelper else "!tea login helper"}
  '';

  smfh.xdg.config.files = {
    "git/config".source = dotlib.source "apps/git/gitconfig";
    "git/ignore".source = dotlib.source "apps/git/ignore";
  };
}
