{ pkgs, flake }:
let
  inherit (pkgs) lib;
  home = flake.inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    extraSpecialArgs = {
      inherit flake;
      dotlib.source = path: "${flake}/${path}";
    };
    modules = [
      ../apps/ssh
      ../home/smfh.nix
      {
        home = {
          username = "relay";
          homeDirectory = "/home/relay";
          stateVersion = "25.11";
        };
        # Make the cold connection wait while the daemon's token doesn't exist yet.
        systemd.user.services.ssh-agent-relay.Service.ExecStartPre = "${pkgs.coreutils}/bin/sleep 0.25";
      }
    ];
  };
  relay = lib.getExe flake.packages.${pkgs.stdenv.hostPlatform.system}.ssh-agent-relay;
  session = pkgs.writeShellScript "test-relay-session" ''
    set -euxo pipefail
    public="$XDG_RUNTIME_DIR/ssh-auth.sock"
    control="$XDG_RUNTIME_DIR/ssh-agent-relay.control"
    unit=ssh-agent-relay.socket
    service=ssh-agent-relay.service
    register() { ${relay} register --owner "$$" "$SSH_AUTH_SOCK"; }
    keys() { SSH_AUTH_SOCK="$public" ssh-add -L; }
    state() { systemctl --user show --property=ActiveState --value "$1"; }

    forwarded=$(ssh-add -L)
    test "$(state "$service")" = inactive
    register
    test "$(keys)" = "$forwarded"
    test "$(stat --format=%a "$public" "$control" | sort --unique)" = 600
    token=$(cat "$control.lock")

    PATH=/nonexistent register
    test "$(keys)" = "$forwarded"

    systemctl --user stop "$unit"
    test ! -S "$control"
    test ! -S "$public"
    register
    test "$(keys)" = "$forwarded"
    test "$token" != "$(cat "$control.lock")"

    ssh-agent -a "$XDG_RUNTIME_DIR/ssh-tpm-agent" >/dev/null
    ssh-keygen -q -t ed25519 -N "" -f "$HOME/local-key"
    SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/ssh-tpm-agent" ssh-add "$HOME/local-key"
    inode=$(stat --format=%i "$public")
    systemctl --user stop "$service"
    test "$(state "$service")" = inactive
    test "$(keys)" = "$(cat "$HOME/local-key.pub")"
    test "$inode" = "$(stat --format=%i "$public")"
  '';
in
pkgs.testers.runNixOSTest {
  name = "ssh-agent-relay-cold-login";
  nodes.machine = {
    services.openssh.enable = true;
    users.users.relay = {
      isNormalUser = true;
      uid = 1000;
    };
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("sshd.service")
    machine.succeed(
        'ssh-keygen -q -t ed25519 -N "" -f /tmp/key',
        'install --directory --mode=700 --owner=relay /home/relay/.ssh',
        'install --mode=600 --owner=relay /tmp/key.pub /home/relay/.ssh/authorized_keys',
        'install --directory --mode=700 --owner=relay /home/relay/.config/systemd',
        'ln --symbolic ${home.config.home-files}/.config/systemd/user /home/relay/.config/systemd/user',
        'ssh-agent -a /tmp/test-agent >/dev/null',
        'SSH_AUTH_SOCK=/tmp/test-agent ssh-add /tmp/key',
    )
    machine.fail("systemctl is-active --quiet user@1000.service")
    machine.succeed(
        "SSH_AUTH_SOCK=/tmp/test-agent ssh -A -o BatchMode=yes "
        "-o StrictHostKeyChecking=no relay@localhost ${session}"
    )
  '';
}
