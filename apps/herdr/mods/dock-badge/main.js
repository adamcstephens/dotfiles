import { View } from "gpui-kit";
import { agents, checking, setBadge } from "herdr";

export default class DockBadge extends View {
  render() {
    if (checking()) return null;

    let count = 0;
    for (const { status } of agents()) {
      if (status === "blocked" || status === "done") count++;
    }
    const badge = count ? String(count) : null;
    if (badge !== this.badge) {
      this.badge = badge;
      setBadge(badge);
    }
    return null;
  }

  close() {
    if (this.badge) setBadge(null);
  }
}
