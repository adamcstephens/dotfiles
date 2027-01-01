import { View, div } from "gpui-kit";
import { checking, focused, nextCommand, run, terminals } from "herdr";

const keys = new Map([
  ["left", "alt-h"],
  ["down", "alt-j"],
  ["up", "alt-k"],
  ["right", "alt-l"],
]);
const label = "smart-splits.focus";

export default class SmartSplits extends View {
  init(_, cx) {
    if (checking()) return;

    cx.spawn(async () => {
      for (;;) {
        const direction = await nextCommand();
        const key = keys.get(direction);
        if (!key) continue;

        const focus = focused();
        const terminal = terminals().find(({ address }) => address === focus?.terminal);
        const executable = terminal?.foreground?.name;
        this.pending = null;
        if (terminal?.program?.key === "nvim" || executable === "nvim" || executable === ".nvim-wrapped") {
          this.pending = {
            pane: focus.pane,
            terminal: terminal.address,
            direction,
            previous: terminal.labels?.[label],
            deadline: Date.now() + 1000,
          };
          run("terminal.send_key", { keys: key, terminal: terminal.address });
        } else {
          run("pane.go", { direction });
        }
      }
    });
  }

  render() {
    const focus = focused();
    const terminal = terminals().find(({ address }) => address === focus?.terminal);
    const pending = this.pending;
    if (!pending) return div();

    if (Date.now() > pending.deadline || focus?.pane !== pending.pane || focus?.terminal !== pending.terminal) {
      this.pending = null;
    } else {
      const request = terminal?.labels?.[label];
      if (request !== pending.previous && request?.startsWith(`${pending.direction}:`)) {
        this.pending = null;
        run("pane.go", { direction: pending.direction });
      }
    }
    return div();
  }
}
