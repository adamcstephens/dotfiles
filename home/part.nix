{
  inputs,
  self,
  withSystem,
  ...
}:
let
  flake = self;

  user.home = {
    username = "adam";
    homeDirectory = "/home/adam";
  };

  extraSpecialArgs = {
    inherit flake inputs;

    npins = import ../npins;
  };

  nixosCommon = [
    inputs.home-manager.nixosModules.home-manager
    ({ pkgs, ... }: {
      home-manager = {
        extraSpecialArgs = extraSpecialArgs // {
          pkgs = withSystem pkgs.stdenv.hostPlatform.system ({ pkgs, ... }: pkgs);
          lib = import "${inputs.home-manager}/modules/lib/stdlib-extended.nix" inputs.nixpkgs.lib;
        };
        useGlobalPkgs = false;
        useUserPackages = true;
        users.adam = {
          imports = [ ./core.nix ];
          dotfiles.nixosManaged = true;
          home.file.".dotfiles".source = "${self}";
        };
      };
    })
  ];

  standaloneModules = [
    user
    ./core.nix
    ./dev.nix
    ./linux-gui.nix
  ];
in
{
  flake.homeManagerProfiles = {
    core = nixosCommon;

    dev = nixosCommon ++ [
      {
        home-manager.users.adam.imports = [
          ./dev.nix
          ../apps/paseo
          {
            dotfiles.apps.paseo.daemon.enable = true;
          }
        ];
      }
    ];
  };

  flake.homeConfigurations = withSystem "x86_64-linux" (
    { pkgs, ... }:
    {
      agents = inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;

        inherit extraSpecialArgs;

        modules = standaloneModules ++ [
          {
            dconf.enable = false;
            dotfiles.apps.paseo.daemon.enable = true;
            dotfiles.profile = "agents";
          }
        ];
      };

      deck = inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;

        inherit extraSpecialArgs;

        modules = standaloneModules ++ [
          inputs.epi.homeManagerModules.epi

          {
            dotfiles.profile = "deck";
          }
        ];
      };

      funk = inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;

        inherit extraSpecialArgs;

        modules = standaloneModules ++ [
          {
            dotfiles.profile = "funk";
            dotfiles.apps.ssh.tpm.enable = true;
          }
        ];
      };
    }
  );
}
