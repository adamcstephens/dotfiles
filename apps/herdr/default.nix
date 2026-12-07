{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  home.packages = lib.optionals config.dotfiles.gui.enable [
    inputs.nixos-unstable-small.legacyPackages.${pkgs.stdenv.hostPlatform.system}.herdr-desktop
  ];
}
