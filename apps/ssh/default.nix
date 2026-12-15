{
  config,
  dotlib,
  flake,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.apps.ssh;
  relay = flake.packages.${pkgs.stdenv.hostPlatform.system}.ssh-agent-relay;
in
{
  options.dotfiles.apps.ssh = {
    agent.askpass.enable = lib.mkEnableOption "askpass support";
    tpm.enable = lib.mkEnableOption "ssh-tpm-agent";
  };

  config = lib.mkMerge [
    {
      home.packages = [ relay ] ++ lib.optionals cfg.tpm.enable [ pkgs.ssh-tpm-agent ];

      smfh.files.".ssh/config".source = dotlib.source "apps/ssh/dotfiles.config";
    }
    (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
      systemd.user.sockets.ssh-agent-relay = {
        Unit.Description = "SSH agent relay sockets";
        Socket = {
          ListenStream = [
            "%t/ssh-auth.sock"
            "%t/ssh-agent-relay.control"
          ];
          Accept = false;
          SocketMode = "0600";
          RemoveOnStop = true;
        };
        Install.WantedBy = [ "sockets.target" ];
      };

      systemd.user.services = {
        ssh-agent-relay = {
          Unit = {
            Description = "SSH agent relay";
            Requires = [ "ssh-agent-relay.socket" ];
          };
          Service = {
            ExecStart = "${lib.getExe relay} serve";
            Restart = "on-failure";
          };
        };

        ssh-agent = lib.mkIf cfg.agent.askpass.enable {
          Install.WantedBy = lib.mkForce [ "graphical-session.target" ];
          Service.Environment = [
            "SSH_ASKPASS=${pkgs.seahorse}/libexec/seahorse/ssh-askpass"
          ];
        };

        ssh-tpm-agent = lib.mkIf cfg.tpm.enable {
          Install.WantedBy = [ "graphical-session.target" ];
          Unit.PartOf = [ "graphical-session.target" ];
          Unit.Requires = [ "ssh-agent.service" ];
          Unit.After = [
            "ssh-agent.service"
            "graphical-session.target"
          ];

          Unit = {
            ConditionEnvironment = "WAYLAND_DISPLAY";
          };

          Service = {
            Type = "simple";
            Environment = [
              "SSH_ASKPASS=${pkgs.seahorse}/libexec/seahorse/ssh-askpass"
            ];
            ExecStart = "${lib.getExe pkgs.ssh-tpm-agent} -l %t/ssh-tpm-agent -A %t/ssh-agent ";
            RestartSec = 3;
            Restart = "on-abort";
          };
        };
      };
    })
    (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
      launchd.agents.ssh-agent-relay = {
        enable = true;
        config = {
          ProgramArguments = [
            (lib.getExe relay)
            "serve"
          ];
          RunAtLoad = true;
          KeepAlive = true;
          StandardOutPath = "${config.home.homeDirectory}/Library/Logs/ssh-agent-relay.log";
        };
      };
    })
  ];
}
