{
  config,
  flake,
  inputs,
  npins,
  pkgs,
  ...
}:
{
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;

    extraSpecialArgs = {
      inherit flake inputs npins;
    };

    users.adam = {
      imports = [
        ../../home/darwin.nix
      ];

      dotfiles.apps.paseo = {
        daemon.enable = true;

        profiles = {
          claude = true;
          omp = false;
        };
      };

      home = {
        username = "adam";
        homeDirectory = "/Users/adam";
        packages = [
          pkgs.e1s
          pkgs.terraform-mcp-server
          pkgs.typescript-language-server
        ];
      };
    };
  };

  launchd.user.envVariables.SSH_AUTH_SOCK = "${config.users.users.adam.home}/.ssh/ssh-auth.sock";

  system.primaryUser = "adam";

  users.users.adam = {
    home = "/Users/adam";
    shell = "${config.home-manager.users.adam.home.profileDirectory}/bin/fish";
  };
}
