function find_ssh_agent --argument-names alias_sock
    if test -n "$TUIOS_SESSION" && test "$TUIOS_HOST" != "$hostname"
        tuios ssh-agent-path
        return
    end

    set --local inherited "$SSH_AUTH_SOCK"
    if not test -S "$inherited"; or test "$inherited" = "$alias_sock"; or string match --quiet '/tmp/tuios*/*.sock' "$inherited"
        set inherited ""
    else if test -n "$XDG_RUNTIME_DIR" && test "$inherited" = "$XDG_RUNTIME_DIR/ssh-agent"
        set inherited ""
    end

    if test -n "$inherited"
        if test -z "$TUIOS_SESSION"; or test -z "$XDG_RUNTIME_DIR"; or not string match --quiet "$XDG_RUNTIME_DIR/tuios/*.sock" "$inherited"
            printf '%s\n' "$inherited"
            return
        end
    end

    set --local fallback
    if test (uname -s) = Darwin
        set fallback (launchctl getenv SSH_AUTH_SOCK)
    else if test -n "$XDG_RUNTIME_DIR"
        for sock in "$XDG_RUNTIME_DIR/ssh-tpm-agent" "$XDG_RUNTIME_DIR/yubikey-agent/yubikey-agent.sock"
            if test -S "$sock"
                set fallback "$sock"
                break
            end
        end
    end

    # Keep a real forwarded agent, but not a wrapper around our local agent.
    if test -n "$inherited" && test "$(readlink -f "$inherited")" != "$fallback"
        printf '%s\n' "$inherited"
    else if test -S "$fallback"
        printf '%s\n' "$fallback"
    end
end

function ssh-auth-sock --on-event=fish_preexec
    set --local alias_sock "$HOME/.ssh/ssh-auth.sock"
    if test -n "$XDG_RUNTIME_DIR"
        set alias_sock "$XDG_RUNTIME_DIR/ssh-auth.sock"
    end

    if set --query NONO_CAP_FILE
        set --global --export SSH_AUTH_SOCK "$alias_sock"
        return
    end

    set --local sock (find_ssh_agent "$alias_sock")
    if not test -S "$sock" || test "$sock" = "$alias_sock"
        set --global --erase SSH_AUTH_SOCK
        return
    end

    if test "$(readlink "$alias_sock")" != "$sock"
        ln -svf "$sock" "$alias_sock"; or return
    end

    # Keep an inherited agent visible to the next invocation instead of replacing it with our alias.
    if test "$sock" != "$SSH_AUTH_SOCK"
        set --global --export SSH_AUTH_SOCK "$alias_sock"
    end

    # Keys can change without the socket changing. Preserve the file if the agent has no keys.
    set --local signing_keys (ssh-add -L)
    if test $status -eq 0; and test (count $signing_keys) -gt 0
        printf '%s\n' "$signing_keys[1]" >"$HOME/.ssh/signing-key.pub"
    end
end
