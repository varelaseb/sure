import { Controller } from "@hotwired/stimulus";

// New goal: savings or a debt first, then that kind's form alone.
export default class extends Controller {
  static targets = ["radio", "savings", "debt"];

  refresh() {
    const picked = this.radioTargets.find((radio) => radio.checked)?.value;
    this.savingsTarget.hidden = picked !== "savings";
    this.debtTarget.hidden = picked !== "debt";
  }
}
