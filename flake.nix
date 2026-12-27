{
  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";
    nixpkgs-unstable.url = "https://channels.nixos.org/nixpkgs-unstable/nixexprs.tar.zst";
    nixos-unstable-small.url = "https://channels.nixos.org/nixos-unstable-small/nixexprs.tar.zst";
    nixpkgs-tuios.url = "github:adamcstephens/nixpkgs?ref=push-oprwxoqssukl";

    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    epi.url = "git+https://tangled.org/adam.robins.wtf/epi";
    fast-nix-gc.url = "github:Mic92/fast-nix-gc";
    fast-nix-gc.inputs.nix-darwin.follows = "nix-darwin";
    fast-nix-gc.inputs.nixpkgs.follows = "nixpkgs-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    mnw.url = "github:Gerg-L/mnw";
    nbac.inputs.nix-darwin.follows = "nix-darwin";
    nbac.inputs.nixpkgs.follows = "nixpkgs";
    nbac.url = "git+https://tangled.org/adam.robins.wtf/nbac";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    nix-darwin.url = "github:lnl7/nix-darwin/master";
    nix-index-database.inputs.nixpkgs.follows = "nixpkgs";
    nix-index-database.url = "github:nix-community/nix-index-database";
    onenix.url = "git+https://tangled.org/adam.robins.wtf/onenix";
    onenix.inputs.nixpkgs.follows = "nixpkgs";
    profile-parts.url = "git+https://tangled.org/adam.robins.wtf/profile-parts";
    sower.url = "git+https://tangled.org/adam.robins.wtf/sower";
  };

  outputs =
    { flake-parts, ... }@inputs:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        ./apps/epi/part.nix
        ./apps/neovim/part.nix
        ./darwin/part.nix
        ./devshells/part.nix
        ./home/part.nix
        ./ocamlPackages/part.nix
        ./templates/part.nix

        inputs.sower.flakeModules.sower
      ];

      systems = [
        "x86_64-linux"
        "aarch64-darwin"
        "aarch64-linux"
      ];

      sower.nixos.enable = false;

      flake.lib = inputs.nixpkgs.lib;

      perSystem =
        {
          lib,
          pkgs,
          system,
          self',
          ...
        }:
        {
          apps.hm = {
            type = "app";
            program = "${inputs.home-manager.packages.${system}.home-manager}/bin/home-manager";
          };

          checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            ssh-agent-relay = import ./tests/ssh-agent-relay.nix {
              inherit pkgs;
              flake = inputs.self;
            };
          };

          packages =
            let
              ocamlPackages = pkgs.ocaml-ng.ocamlPackages_latest;
            in
            lib.filesystem.packagesFromDirectoryRecursive {
              inherit (pkgs) callPackage;
              directory = ./packages;
            }
            // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin (
              lib.filesystem.packagesFromDirectoryRecursive {
                inherit (pkgs) callPackage;
                directory = ./packages-darwin;
              }
            )
            // {
              default = self'.packages.dotfiles;

              dotfiles = pkgs.callPackage ./packages/dotfiles.nix {
                inherit ocamlPackages;
              };
            };
        };
    };
}
