function ssh-auth-sock
    set --local stable "$HOME/.ssh/ssh-auth.sock"
    if test -n "$XDG_RUNTIME_DIR"
        set stable "$XDG_RUNTIME_DIR/ssh-auth.sock"
    end

    # A local Darwin login inherits Apple's agent, not a forwarded socket.
    # A TUIOS pane is a consumer; its SSH transport registers on attach.
    if not set --query NONO_CAP_FILE; and test -z "$TUIOS_SESSION"; and test -z "$TUIOS_PANE_HOSTED"; and test "$SSH_AUTH_SOCK" != "$stable"; and test -S "$SSH_AUTH_SOCK"
        if test -n "$SSH_CONNECTION"; or test (uname -s) != Darwin
            command ssh-agent-relay register --owner "$fish_pid" "$SSH_AUTH_SOCK" </dev/null 2>/dev/null
        end
    end
    set --global --export SSH_AUTH_SOCK "$stable"
end
