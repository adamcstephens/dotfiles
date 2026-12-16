# `adamcstephens:~$` cd .dotfiles

**Three machines, one Nix flake.** My Linux and macOS setup, from the
[Moonfly palette](themes/moonfly/) to the [Neovim config](apps/neovim/).

## Poke around

| If you want to… | Start here |
| --- | --- |
| Borrow a keybinding | [App configs](apps/) |
| See how it all fits together | [Nix flake](flake.nix) · [Home Manager](home/) · [nix-darwin](darwin/) |
| Start a Rust, OCaml, or Elixir project | [Project templates](templates/) · [Dev shells](devshells/) |
| Steal a shortcut | [Scripts](bin/) · [Just recipes](justfile) |

## Installation

The [installer](install) switches to a machine-specific configuration.
It uses the short hostname by default: `deck` or `punk` on Linux, `willow`
on macOS. For a different machine, adapt the configuration first.

Replace `<repository-url>` with this repo’s clone URL:

```sh
git clone "<repository-url>" ~/.dotfiles
cd ~/.dotfiles
./install
```
