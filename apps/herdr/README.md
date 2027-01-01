# Herdr pane navigation

After applying the desktop config, enable Smart Splits once in each Herdr layout you use:

```sh
herdr-app do mod.open --name smart-splits
```

Herdr remembers the mod for that layout. Apply the Neovim config on each machine that runs Neovim, including remote Herdr Core hosts.

`Alt-h/j/k/l` moves between Neovim splits first, then crosses into a neighboring Herdr pane at the edge. In other programs it moves directly between Herdr panes. `Super-Alt` + arrow keys still move directly between Herdr panes, even from Neovim.
