#!/usr/bin/env bash

# after-attach is a client-side `sh -c` hook. config.toml execs this script,
# so PPID is the attached client, not an intermediate shell or the daemon.
[[ -z ${NONO_CAP_FILE+x} && -n $SSH_CONNECTION && -n $TUIOS_SESSION_ID &&
   -z $TUIOS_SESSION && -S $SSH_AUTH_SOCK ]] || exit 0
stable="${XDG_RUNTIME_DIR:-$HOME/.ssh}/ssh-auth.sock"
[[ ! $SSH_AUTH_SOCK -ef $stable ]] || exit 0

# Do not promote another attached client's agent or the daemon fallback.
# The link is mutable; this registration belongs to this client's socket.
link=$(tuios ssh-agent-path --session "$TUIOS_SESSION_ID" 2>/dev/null) || exit 0
[[ $link -ef $SSH_AUTH_SOCK ]] || exit 0
exec ssh-agent-relay register --owner "$PPID" "$SSH_AUTH_SOCK" </dev/null
