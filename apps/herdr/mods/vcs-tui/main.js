import { View, div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { checking, closeOverlay, focused, hc, notify, openOverlay, props, spaces, terminals, theme } from "herdr";

const MOD = "vcs-tui";
let active = false;

function hcError({ code, stderr }) {
  try {
    const { error } = JSON.parse(stderr);
    if (error?.message) return error.message;
  } catch {
    // The CLI can also fail before it can emit JSON.
  }
  return stderr.trim() || `hc exited with code ${code}`;
}

function launchError(body) {
  notify({ title: "Could not open vcs-tui", body, level: "error" });
}

async function killTerminal(address) {
  const result = await hc(["kill", "--json", address]);
  // A --rm terminal that already ended is not found.
  if (result.code !== 0 && result.code !== 3) throw new Error(hcError(result));
}

export default class VcsTui extends View {
  init(_props, cx) {
    if (checking()) return;
    const { overlay, role, cwd, machine, terminal } = props() ?? {};
    if (!overlay) return;
    this.overlay = overlay;
    this.role = role;
    this.terminal = terminal;

    if (role === "terminal") {
      // If --rm removed an early exit before Herdr could attach, there's no
      // terminal stream to close the overlay. Check only if it's not listed.
      cx.spawn(async (cx) => {
        await cx.sleep(500);
        if (terminals().some((t) => t.address === terminal)) return;
        const result = await hc(["get", "--json", terminal]);
        if (!this.closed && result.code === 3) {
          launchError("vcs-tui exited before Herdr could attach to its terminal.");
          closeOverlay(overlay);
        }
      });
      return;
    }
    if (role === "launch") {
      cx.spawn(async () => this.launch(cwd, machine));
      return;
    }

    // mod.open toggles its own overlay; keep the pending launch in a separate copy.
    closeOverlay(overlay);
    if (active) return;
    const focus = focused();
    const space = spaces().find((s) => focus ? s.id === focus.space : s.active);
    const folder = focus?.cwd || space?.folder;
    if (!space || !folder) {
      launchError("Cannot determine the focused working directory.");
      return;
    }
    openOverlay({
      mod: MOD, kind: "window", frame: "none", width: 0, height: 0,
      props: { role: "launch", cwd: folder, machine: space.machine },
    });
    active = true;
  }

  async launch(cwd, machine) {
    try {
      const args = ["run", "--json", "--bg", "--rm", "--no-parent", "--cwd", cwd];
      if (machine) args.push("--on", machine);
      const result = await hc([...args, "--", MOD]);
      if (result.code !== 0) throw new Error(hcError(result));
      const { address } = JSON.parse(result.stdout);
      if (typeof address !== "string" || !address) throw new Error("Herdr Core returned no terminal address.");
      this.terminal = address;
      if (this.closed) {
        await killTerminal(address);
        return;
      }

      openOverlay({
        kind: "dialog", frame: "none", width: 0.7, height: 0.9,
        layout: {
          type: "column",
          background: "popover",
          border: { width: 1, color: "accent" },
          radius: 8,
          shadow: "lg",
          children: [
            { type: "block", size: { px: 34 }, content: { mod: MOD, props: { role: "terminal", terminal: address } } },
            { type: "block", content: { terminal: address } },
          ],
        },
      });
      this.handedOff = true;
    } catch (error) {
      if (!this.closed) launchError(error.message);
    } finally {
      if (!this.closed) closeOverlay(this.overlay);
    }
  }

  async close() {
    this.closed = true;
    if (!this.role || this.handedOff) return;
    active = false;
    if (!this.terminal) return;
    // Use the exact address even if the desktop hasn't seen the terminal in
    // its live list yet. A not-found terminal has already ended with --rm.
    try {
      await killTerminal(this.terminal);
    } catch (error) {
      notify({ title: "Could not close vcs-tui", body: error.message, level: "error" });
    }
  }

  render() {
    if (this.role !== "terminal") return null;
    const t = theme();
    const bar = h_flex().size_full().px(12).items_center().bg(t.surface).text_size(12).text_color(t.foreground);
    return bar.border_b(1).border_color(t.border)
      .child(div().flex_1().font_semibold().child("VCS TUI"))
      .child(div().id("close-vcs-tui").px(8).py(2).rounded(5).text_color(t.muted).cursor_pointer()
        .hover((s) => s.bg(t.hover).text_color(t.foreground))
        .on_click(() => closeOverlay(this.overlay)).child("Close ×"));
  }
}
