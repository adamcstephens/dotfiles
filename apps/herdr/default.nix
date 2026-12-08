{
  config,
  dotlib,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  herdrPackages = inputs.nixos-unstable-small.legacyPackages.${pkgs.stdenv.hostPlatform.system};
  herdrConnect = pkgs.writeShellScriptBin "herdr-core" ''
    alias_sock="$XDG_RUNTIME_DIR/ssh-auth.sock"
    if [[ $1 == connect && -n $SSH_CONNECTION && -n $XDG_RUNTIME_DIR &&
          -S $SSH_AUTH_SOCK && $SSH_AUTH_SOCK != "$alias_sock" ]]; then
      ${lib.getExe' pkgs.coreutils "ln"} --symbolic --force --no-target-directory -- "$SSH_AUTH_SOCK" "$alias_sock"
    fi
    exec ${lib.getExe' herdrPackages.herdr-core "herdr-core"} "$@"
  '';
in
{
  home.packages =
    lib.optionals config.dotfiles.gui.enable [ herdrPackages.herdr-desktop ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      herdrPackages.herdr-core
      (lib.hiPrio herdrConnect)
    ];

  systemd.user.services.herdr-core = {
    Unit.Description = "Herdr Core";
    Service = {
      Type = "simple";
      ExecStart = "${lib.getExe' herdrPackages.herdr-core "herdr-core"} serve";
      KillMode = "process";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "default.target" ];
  };

  smfh.xdg.config.files = lib.mkIf config.dotfiles.gui.enable {
    "herdr-app/themes/moonfly.json".source = dotlib.source "apps/herdr/moonfly.json";
    "herdr-app/mods/vcs-tui".source = dotlib.source "apps/herdr/mods/vcs-tui";
    "herdr-app/mods/prj".source = dotlib.source "apps/herdr/mods/prj";
    "herdr-app/keys.json".source = dotlib.source "apps/herdr/keys.json";
    "herdr-app/programs.json".source = dotlib.source "apps/herdr/programs.json";
    "herdr-app/settings.json".source = dotlib.source "apps/herdr/settings.json";
    "herdr-app/icons/mux-review.svg".source = dotlib.source "apps/herdr/icons/mux-review.svg";
    "herdr-app/mods/dock-badge" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      source = dotlib.source "apps/herdr/mods/dock-badge";
    };
  };
}
