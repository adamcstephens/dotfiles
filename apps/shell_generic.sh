# shellcheck shell=bash disable=SC1091

export PATH="$HOME/.dotfiles/bin:$PATH"

[[ -e "$HOME/.dotfiles/apps/aliases.sh" ]] && . "$HOME/.dotfiles/apps/aliases.sh"
[[ -e "$HOME/.shell_local.sh" ]] && . "$HOME/.shell_local.sh"

if [ -x /opt/homebrew/bin/brew ]; then
  eval "$(/opt/homebrew/bin/brew shellenv "${BASH_VERSION:+bash}${ZSH_VERSION:+zsh}")"
fi

# shell
alias esl="exec \$SHELL -l"

# nix
if [ -e "${HOME}/.nix-profile/etc/profile.d/nix.sh" ]; then
  . "${HOME}/.nix-profile/etc/profile.d/nix.sh"
fi
if [ -e /nix/var/nix/profiles/default/etc/profile.d/nix.sh ]; then
  . /nix/var/nix/profiles/default/etc/profile.d/nix.sh
fi
if [ -d /run/current-system/sw/bin ]; then
  export PATH="$PATH:/run/current-system/sw/bin"
fi

if [ -e "${XDG_CONFIG_HOME:-$HOME/.config}/home-manager/session-env.sh" ]; then
  . "${XDG_CONFIG_HOME:-$HOME/.config}/home-manager/session-env.sh"
fi

# A TUIOS pane consumes the relay; the attach or federation transport owns
# its registration. Never publish the pane's mutable TUIOS proxy as an agent.
_ssh_stable="${XDG_RUNTIME_DIR:-$HOME/.ssh}/ssh-auth.sock"
if [[ -z ${NONO_CAP_FILE+x} && -z ${TUIOS_SESSION:-} && -z ${TUIOS_PANE_HOSTED:-} &&
      -S ${SSH_AUTH_SOCK:-} && $SSH_AUTH_SOCK != "$_ssh_stable" &&
      ( -n ${SSH_CONNECTION:-} || $OSTYPE != darwin* ) ]]; then
  command ssh-agent-relay register --owner "$$" "$SSH_AUTH_SOCK" </dev/null 2>/dev/null || :
fi
export SSH_AUTH_SOCK="$_ssh_stable"
unset _ssh_stable
