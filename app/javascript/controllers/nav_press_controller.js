import { Controller } from "@hotwired/stimulus";

// Marks a pressed nav item as the current page the moment it is pressed, as
// the page it opens will mark it, so a tap shows before that page arrives
// (docs/specs/navigation.spec.html#bar-press). Each item styles itself off
// aria-current, so moving that attribute is the whole mark.
export default class extends Controller {
  static targets = ["item"];

  connect() {
    this.restore = this.restore.bind(this);
    document.addEventListener("turbo:before-cache", this.restore);
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.restore);
  }

  press(event) {
    if (event.defaultPrevented || event.button > 0) return;
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey)
      return;

    this.rendered ??= this.itemTargets.map((item) =>
      item.getAttribute("aria-current"),
    );
    for (const item of this.itemTargets) {
      if (item === event.currentTarget)
        item.setAttribute("aria-current", "page");
      else item.removeAttribute("aria-current");
    }
  }

  // The page left behind is cached as rendered, so Back shows its own item marked.
  restore() {
    if (!this.rendered) return;
    this.itemTargets.forEach((item, i) => {
      const current = this.rendered[i];
      if (current) item.setAttribute("aria-current", current);
      else item.removeAttribute("aria-current");
    });
    this.rendered = null;
  }
}
