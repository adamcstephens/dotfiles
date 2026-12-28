{
  config,
  flake,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./core.nix
    ./dev.nix
    ./gui.nix

    ../apps/finicky
    ../apps/karabiner
    ../apps/paseo
  ];

  home.packages = [
    pkgs.iproute2mac
    pkgs.gnugrep
    pkgs.gnused
    pkgs.gnutar
    pkgs.iftop
    pkgs.mas
    pkgs.openssh
    pkgs.pinentry_mac
    pkgs.trippy
    pkgs.xz

    flake.packages.${pkgs.stdenv.hostPlatform.system}.dark-mode
  ];

  launchd.agents.openssh-agent = {
    enable = true;
    config = {
      Program =
        pkgs.writeShellApplication {
          name = "ssh-agent";
          runtimeInputs = [ pkgs.openssh ];
          text = ''
            rm -f ${config.home.homeDirectory}/.ssh/openssh-agent.sock
            ssh-agent -D -a ${config.home.homeDirectory}/.ssh/openssh-agent.sock
          '';
        }
        |> lib.getExe;
      KeepAlive = true;
      RunAtLoad = true;
    };
  };

  dotfiles.apps = {
    zk.enable = true;
  };
}
