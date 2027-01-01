{
  config,
  dotlib,
  flake,
  lib,
  pkgs,
  ...
}:
let
  relay = flake.packages.${pkgs.stdenv.hostPlatform.system}.ssh-agent-relay;
  herdrConnect = pkgs.writeShellScriptBin "herdr-core" ''
    if [[ $1 == connect && -n $SSH_CONNECTION && ! -v NONO_CAP_FILE && -S $SSH_AUTH_SOCK ]]; then
      stable="''${XDG_RUNTIME_DIR:-$HOME/.ssh}/ssh-auth.sock"
      if [[ $SSH_AUTH_SOCK != "$stable" ]] &&
         ${lib.getExe relay} register --owner "$$" "$SSH_AUTH_SOCK" </dev/null 2>/dev/null; then
        export SSH_AUTH_SOCK="$stable"
      fi
    fi
    exec ${pkgs.herdr-core}/bin/herdr-core "$@"
  '';
in
{
  home.packages = [
    pkgs.herdr-core
    (lib.hiPrio herdrConnect)
  ]
  ++ lib.optional config.dotfiles.gui.enable pkgs.herdr-desktop;

  systemd.user.services.herdr-core = {
    Unit.Description = "Herdr Core";
    Service = {
      Type = "simple";
      ExecStart = "${pkgs.herdr-core}/bin/herdr-core serve";
      KillMode = "process";
      Restart = "on-failure";
    };
    Install.WantedBy = [ "default.target" ];
  };

  smfh.xdg.config.files = lib.mkIf config.dotfiles.gui.enable {
    "herdr-app/themes/moonfly.json".source = dotlib.source "apps/herdr/moonfly.json";
    "herdr-app/mods/vcs-tui".source = dotlib.source "apps/herdr/mods/vcs-tui";
    "herdr-app/mods/prj".source = dotlib.source "apps/herdr/mods/prj";
    "herdr-app/mods/smart-splits".source = dotlib.source "apps/herdr/mods/smart-splits";
    "herdr-app/mods/space-home".source = dotlib.source "apps/herdr/mods/space-home";
    "herdr-app/keys.json".source = dotlib.source "apps/herdr/keys.json";
    "herdr-app/programs.json".source = dotlib.source "apps/herdr/programs.json";
    "herdr-app/settings.json".source = dotlib.source "apps/herdr/settings.json";
    "herdr-app/icons/mux-review.svg".source = dotlib.source "apps/herdr/icons/mux-review.svg";
    "herdr-app/mods/dock-badge" = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      source = dotlib.source "apps/herdr/mods/dock-badge";
    };
  };
}
