import { Controller } from "@hotwired/stimulus";
import { previousHistoryMatches } from "utils/replace_url";

// Navigates back in browser history. A strict script-src CSP blocks
// `javascript:` URLs (they're treated as inline script, same as
// onclick="..."), so this replaces any `href="javascript:history.back()"`.
//
// When `expectedPath` is set, pops browser history only when the previous
// history entry matches the link's destination; otherwise lets the link
// navigate normally so direct deep links still land on that destination.
export default class extends Controller {
  static values = {
    expectedPath: String,
    seedParent: Boolean,
  };

  back(event) {
    if (
      event.defaultPrevented ||
      event.button > 0 ||
      event.metaKey ||
      event.ctrlKey ||
      event.shiftKey ||
      event.altKey
    ) {
      return;
    }

    if (!this.hasExpectedPathValue) {
      event.preventDefault();
      window.history.back();
      return;
    }

    const targetHref =
      this.element.getAttribute("href") || this.expectedPathValue;

    if (previousHistoryMatches(targetHref)) {
      event.preventDefault();
      window.history.back();
    }
  }
}
