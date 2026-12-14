import { View, div } from "gpui-kit";
import { checking, closeOverlay, home, props, run } from "herdr";

export default class SpaceHome extends View {
  init(_props, cx) {
    if (checking()) return;
    const { overlay } = props();
    cx.spawn(async () => {
      closeOverlay(overlay);
      run("space.new", { folder: home(), machine: "" });
    });
  }

  render() {
    return div();
  }
}
