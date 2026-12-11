import { Controller } from "@hotwired/stimulus";

// Shorter than any phone's on-screen keyboard, taller than a browser toolbar
// showing or hiding.
const KEYBOARD_MIN_HEIGHT = 100;

export default class extends Controller {
  connect() {
    this.update = this.update.bind(this);
    this.update();

    window.addEventListener("resize", this.update);
    window.addEventListener("orientationchange", this.update);
    window.visualViewport?.addEventListener("resize", this.update);
  }

  disconnect() {
    window.removeEventListener("resize", this.update);
    window.removeEventListener("orientationchange", this.update);
    window.visualViewport?.removeEventListener("resize", this.update);
  }

  update() {
    const root = document.documentElement;
    root.style.setProperty("--app-height", `${window.innerHeight}px`);
    root.toggleAttribute("data-keyboard-open", this.keyboardOpen());
  }

  // The on-screen keyboard overlays the layout viewport (interactive-widget in
  // layouts/shared/_head.html.erb; iOS always does), so it shows as the visual
  // viewport, unzoomed, falling short of the layout viewport.
  keyboardOpen() {
    const visual = window.visualViewport;
    if (!visual) return false;

    const covered =
      document.documentElement.clientHeight - visual.height * visual.scale;
    return covered > KEYBOARD_MIN_HEIGHT;
  }
}
