{
  config,
  inputs,
  pkgs,
  ...
}:
let
  pi-extensions = pkgs.importNpmLock.buildNodeModules {
    npmRoot = ./pi;
    nodejs = pkgs.nodejs;
  };

  pi-coding-agent-wrapped = pkgs.symlinkJoin {
    name = "pi-coding-agent-wrapped";
    paths = [
      inputs.nixos-unstable-small.legacyPackages.${pkgs.stdenv.hostPlatform.system}.pi-coding-agent
    ];
    buildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/pi \
        --set-default PI_CODING_AGENT_DIR "${config.xdg.configHome}/pi/agent" \
        --set-default PI_OFFLINE true \
        --set-default PI_TELEMETRY true \
        --set-default PI_LENS_HOME "${config.xdg.configHome}/pi/pi-lens" \
        --set-default PI_LENS_CONFIG_PATH "${config.xdg.configHome}/pi/pi-lens/config.json" \
        --set-default PILENS_DATA_DIR "${config.xdg.configHome}/pi/pi-lens/projects"
    '';
  };
in
{
  home.packages = [
    pi-coding-agent-wrapped
  ];

  smfh.xdg.config.files = {
    "pi/agent/AGENTS.md".source = config.smfh.xdg.config.files."agents/AGENTS.md".source;
    "pi/agent/commands".source = config.smfh.xdg.config.files."agents/commands".source;
    "pi/agent/skills".source = config.smfh.xdg.config.files."agents/skills".source;
  };

  xdg.configFile = {
    "pi/agent/npm/node_modules".source = "${pi-extensions}/node_modules";
    "pi/agent/npm/package-lock.json".source = ./pi/package-lock.json;
    "pi/agent/npm/package.json".source = ./pi/package.json;
  };
}
