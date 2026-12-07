{
  config,
  dotlib,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  home.packages = lib.optionals config.dotfiles.gui.enable [
    inputs.nixos-unstable-small.legacyPackages.${pkgs.stdenv.hostPlatform.system}.herdr-desktop
  ];

  smfh.xdg.config.files."herdr-app/themes/moonfly.json" = lib.mkIf config.dotfiles.gui.enable {
    source = dotlib.source "apps/herdr/moonfly.json";
  };

  smfh.xdg.config.files."herdr-app/keys.json" =
    lib.mkIf (config.dotfiles.gui.enable && pkgs.stdenv.hostPlatform.isDarwin)
      {
        source = dotlib.source "apps/herdr/keys.json";
      };
}
