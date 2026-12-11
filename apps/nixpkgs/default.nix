{
  config,
  lib,
  pkgs,
  ...
}:
let
  timeField = if pkgs.stdenv.hostPlatform.isLinux then "st_mtime" else "st_birthtime";
  cleanup = pkgs.writers.writePython3Bin "nixpkgs-review-cleanup" { flakeIgnore = [ "E501" ]; } ''
    import os
    import shutil
    import time
    from pathlib import Path


    # Keep review directories for 30 days.
    RETENTION_SECONDS = 30 * 24 * 60 * 60


    def main():
        home = Path(${builtins.toJSON config.home.homeDirectory})
        cache = home / ".cache" / "nixpkgs-review"
        if cache.is_symlink() or not cache.is_dir():
            return

        cutoff = time.time() - RETENTION_SECONDS
        with os.scandir(cache) as entries:
            for entry in entries:
                if not entry.is_dir(follow_symlinks=False):
                    continue
                info = entry.stat(follow_symlinks=False)
                # Python exposes creation time on Darwin but not on Linux.
                timestamp = info.${timeField}
                if timestamp < cutoff:
                    shutil.rmtree(entry.path)


    main()
  '';
in
lib.mkMerge [
  (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    systemd.user = {
      services.nixpkgs-review-cleanup = {
        Unit.Description = "Clean old nixpkgs-review directories";
        Service = {
          Type = "oneshot";
          ExecStart = lib.getExe cleanup;
        };
      };
      timers.nixpkgs-review-cleanup = {
        Unit.Description = "Clean old nixpkgs-review directories daily";
        Timer = {
          OnCalendar = "daily";
          Persistent = true;
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };
  })
  (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    launchd.agents.nixpkgs-review-cleanup = {
      enable = true;
      config = {
        Program = lib.getExe cleanup;
        StartCalendarInterval = {
          Hour = 0;
          Minute = 0;
        };
      };
    };
  })
]
