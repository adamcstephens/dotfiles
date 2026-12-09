{
  config,
  dotlib,
  flake,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.apps.tuios;
  relay = flake.packages.${pkgs.stdenv.hostPlatform.system}.ssh-agent-relay;
  # A federation attach hook runs on the client, not the host of the panes.
  # On that host the real forwarded socket belongs to the SSH stdio-proxy.
  proxy = pkgs.writeShellScriptBin "tuios" ''
    if [[ $1 == stdio-proxy && -n $SSH_CONNECTION && ! -v NONO_CAP_FILE && -S $SSH_AUTH_SOCK ]]; then
      ${lib.getExe relay} register --owner "$$" "$SSH_AUTH_SOCK" </dev/null 2>/dev/null || :
    fi
    exec ${lib.getExe cfg.package} "$@"
  '';
in
{
  options.dotfiles.apps.tuios.package = (lib.mkPackageOption pkgs "tuios" { }) // {
    default = inputs.nixos-unstable-small.legacyPackages.${pkgs.stdenv.hostPlatform.system}.tuios;
    # inputs.nixpkgs-tuios.legacyPackages.${pkgs.stdenv.hostPlatform.system}.tuios.overrideAttrs
    #   { doCheck = false; };
  };

  config = lib.mkMerge [
    {
      home.packages = [
        cfg.package
        (lib.hiPrio proxy)
      ];

      smfh.xdg.config.files."tuios/config.toml".source = dotlib.source "apps/tuios/config.toml";
      smfh.xdg.config.files."tuios/themes".source = dotlib.source "apps/tuios/themes";
    }
    (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      systemd.user = {
        services.tuios = {
          Install.WantedBy = [ "default.target" ];
          Unit.X-SwitchMethod = "reload";

          Service = {
            Type = "simple";
            ExecStartPre = "${lib.getExe cfg.package} kill-server";
            ExecStart = "${lib.getExe cfg.package} daemon";
            ExecReload = "${lib.getExe cfg.package} daemon upgrade";
            Restart = "on-failure";
          };
        };
      };
    })
    (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      launchd.agents.tuios = {
        enable = true;
        config = {
          EnvironmentVariables.XDG_CONFIG_HOME = config.xdg.configHome;
          ProgramArguments = [
            (lib.getExe cfg.package)
            "daemon"
          ];
          RunAtLoad = true;
          KeepAlive.SuccessfulExit = false;
        };
      };
    })
  ];
}
