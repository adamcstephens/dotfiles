import { View, div } from "gpui-kit";
import { h_flex, v_flex, InputState, Input, ScrollHandle } from "gpui-base";
import { checking, closeOverlay, exec, hc, props, run, spaces, theme } from "herdr";

const ROW_HEIGHT = 32;
const hostLabel = (machine) => machine || "This computer";

function output(command, { code, stdout, stderr }) {
  if (code !== 0) throw new Error(stderr.trim() || `${command} exited with code ${code}`);
  return stdout;
}

export default class ProjectPicker extends View {
  init(_props, cx) {
    this.overlay = props().overlay;
    this.focus = cx.focus_handle();
    this.scroll = ScrollHandle.new();
    this.machine = spaces().find((space) => space.active)?.machine ?? "";
    this.hosts = [""];
    this.hostsLoading = true;
    this.projects = new Map();
    this.filter = "";
    this.at = 0;

    this.input = InputState.new({ placeholder: "Filter results…" });
    this.input.on("change", (_e, cx) => {
      const filter = this.input.value();
      if (filter === this.filter) return;
      this.filter = filter;
      this.at = 0;
      this.scroll.scroll_to_item(0);
      cx.notify();
    });
    this.input.on("submit", (_e, cx) => this.pick(this.rows()[this.at], cx));

    if (checking()) return;
    this.input.focus();
    cx.timer.after(600, () => this.input.focus());
    this.loadProjects(this.machine, cx);
    cx.spawn(async (cx) => {
      try {
        const result = output("hc machine ls", await hc(["machine", "ls", "--json"]));
        this.hosts = ["", ...(JSON.parse(result).machines ?? [])
          .filter((m) => m.state === "connected" && !m.temporary)
          .map((m) => m.name)];
      } catch (error) {
        this.hostsError = `Could not list machines: ${error.message}`;
      }
      this.hostsLoading = false;
      cx.notify();
    });
  }

  loadProjects(machine, cx) {
    const state = this.projects.get(machine);
    if (state && !state.error) return;
    // Each request updates only its own host's entry, even after switching away.
    const result = {};
    this.projects.set(machine, result);
    cx.spawn(async (cx) => {
      try {
        const args = ["query", "--list"];
        const stdout = output("zoxide query", await exec("zoxide", args, machine ? { on: machine } : undefined));
        result.paths = stdout.split(/\r?\n/).filter(Boolean);
      } catch (error) {
        result.error = `Could not list projects on ${hostLabel(machine)}: ${error.message}`;
      }
      cx.notify();
    });
  }

  rows() {
    const rows = this.choosingHost ? this.hosts : (this.projects.get(this.machine)?.paths ?? []);
    const terms = this.filter.trim().toLowerCase().split(/\s+/).filter(Boolean);
    if (!terms.length) return rows;
    return rows.filter((row) => {
      const text = (this.choosingHost ? hostLabel(row) : row).toLowerCase();
      return terms.every((term) => text.includes(term));
    });
  }

  showHosts(choosing, cx) {
    if (this.opening) return;
    this.choosingHost = choosing;
    this.openError = null;
    this.filter = "";
    this.input.set_value("");
    this.at = choosing ? Math.max(0, this.hosts.indexOf(this.machine)) : 0;
    this.scroll.scroll_to_item(this.at);
    this.input.focus();
    cx.notify();
  }

  pick(value, cx) {
    if (value === undefined || this.opening || this.closed) return;
    if (this.choosingHost) {
      this.machine = value;
      this.loadProjects(value, cx);
      this.showHosts(false, cx);
      return;
    }

    const machine = this.machine;
    this.opening = true;
    this.openError = null;
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        // Like bin/prj, update local rankings without writing to remote databases.
        if (!machine) output("zoxide add", await exec("zoxide", ["add", "--", value]));
        if (!this.closed) await this.openProject(machine, value);
      } catch (error) {
        this.opening = false;
        this.openError = error.message;
        if (!this.closed) cx.notify();
      }
    });
  }

  async openProject(machine, folder) {
    const existing = spaces().find((space) => (space.machine ?? "") === machine && space.folder === folder);
    if (existing) {
      this.dismiss();
      run("space.select", { id: existing.id });
      return;
    }

    const separators = folder.startsWith("/") ? /\/+/ : /[\\/]+/;
    const name = folder.split(separators).filter(Boolean).at(-1) || folder;
    // The CLI returns the created space, so a failed launch cannot split the old one.
    const created = await exec("herdr-app", ["do", "space.new", JSON.stringify({ machine, name, folder })]);
    const { space, tab, terminal } = JSON.parse(output("space.new", created));
    const world = JSON.parse(output("herdr-app ls", await exec("herdr-app", ["ls"])));
    const pane = world.spaces.find((s) => s.id === space)?.tabs.find((t) => t.id === tab)
      ?.terminals.find((t) => t.terminal === terminal)?.pane;
    if (!pane) throw new Error(`Opened ${name}, but could not find its first pane to split.`);
    if (!this.closed) this.dismiss();
    run("pane.split", { direction: "right", pane });
    run("pane.focus", { pane });
  }

  dismiss() {
    this.closed = true;
    closeOverlay(this.overlay);
  }

  async close() {
    this.closed = true;
  }

  render() {
    const t = theme();
    const choosing = this.choosingHost;
    const machine = this.machine;
    const rows = this.rows();
    const projects = this.projects.get(machine);
    const error = choosing ? this.hostsError : this.openError || projects?.error;
    const status = choosing
      ? this.hostsLoading ? "Finding connected machines…" : !rows.length ? "No matching machines" : null
      : this.opening ? "Opening project…"
        : error ? null
          : !projects?.paths ? "Loading projects…"
            : !rows.length ? projects.paths.length ? "No matching projects" : "No projects in zoxide" : null;

    const button = (id, label, click) => div().id(id).max_w(220).truncate().px(8).py(4).rounded(5)
      .text_size(12).text_color(t.muted).cursor_pointer().hover((s) => s.bg(t.hover)).on_click(click).child(label);
    const list = v_flex().id("prj-results").min_h(0).h(Math.min(rows.length, 8) * ROW_HEIGHT)
      .overflow_y_scroll().track_scroll(this.scroll)
      .children(rows.map((row, index) =>
        h_flex().id(`prj-row-${row}`).h(ROW_HEIGHT).flex_none().px(8).items_center().rounded(5).cursor_pointer()
          .when(index === this.at, (el) => el.bg(t.selected))
          .hover((s) => s.bg(t.hover))
          .on_click((_e, cx) => {
            if (choosing === this.choosingHost && machine === this.machine) this.pick(row, cx);
          })
          .child(div().min_w(0).flex_1().truncate().child(choosing ? hostLabel(row) : row)),
      ));

    return v_flex().id("prj").track_focus(this.focus).w_full().min_h(0).p(14).gap(8)
      .bg(t.popover).text_color(t.foreground).text_size(13)
      .on_key_down((e, cx) => {
        if (e.key === "escape") {
          cx.stop_propagation();
          this.dismiss();
        } else if (e.key === "l" && e.modifiers.control) {
          cx.stop_propagation();
          this.showHosts(!choosing, cx);
        } else if ((e.key === "up" || e.key === "down") && rows.length) {
          cx.stop_propagation();
          this.at = (this.at + (e.key === "down" ? 1 : rows.length - 1)) % rows.length;
          const top = this.at * ROW_HEIGHT;
          const offset = this.scroll.offset().y;
          if (top < offset || top + ROW_HEIGHT > offset + this.scroll.viewport_size().height) {
            this.scroll.scroll_to_item(this.at);
          }
          cx.notify();
        }
      })
      .child(h_flex().flex_none().gap(6).items_center()
        .child(div().flex_1().font_semibold().text_size(15).child(choosing ? "Choose Machine" : "Open Project"))
        .child(button("prj-host", choosing ? "Back to projects · Ctrl+L" : `${hostLabel(machine)} ▾ · Ctrl+L`, (_e, cx) => this.showHosts(!choosing, cx)))
        .child(button("prj-close", "Esc", () => this.dismiss())))
      .child(h_flex().h(34).flex_none().px(8).items_center().rounded(6).border_1().border_color(t.accent).bg(t.background)
        .child(Input.new(this.input).flex_1().h_full().text_size(13).text_color(t.foreground)))
      .when(Boolean(error), (el) => el.child(div().px(8).py(4).text_color(t.ansi1).child(error)))
      .when(Boolean(status), (el) => el.child(div().px(8).py(4).text_color(t.muted).child(status)))
      .when(rows.length > 0, (el) => el.child(list));
  }
}
