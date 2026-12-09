import { Controller } from "@hotwired/stimulus";

// Show the parts of a debt's Interest settings that the picked rate rule uses.
// A hidden part's inputs are disabled, so a save keeps what they held.
export default class extends Controller {
  static targets = ["rule", "fixed", "usury", "schedule"];

  connect() {
    this.toggle();
  }

  toggle() {
    const rule = this.ruleTarget.value;
    this.#show(this.fixedTarget, rule === "fixed");
    this.#show(this.usuryTarget, rule === "colombia_usury");
    this.#show(this.scheduleTarget, rule !== "");
  }

  #show(element, visible) {
    element.hidden = !visible;
    for (const input of element.querySelectorAll("input, select")) {
      input.disabled = !visible;
    }
  }
}
