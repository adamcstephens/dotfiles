{
  dotlib,
  pkgs,
  ...
}:
{
  home.packages = [
    pkgs.xwayland-satellite
  ];

  smfh.xdg.config.files."niri/config.kdl".source = dotlib.source "apps/niri/config.kdl";
}
