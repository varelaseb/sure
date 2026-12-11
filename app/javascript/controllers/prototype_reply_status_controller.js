import { Controller } from "@hotwired/stimulus";

// Drives the scripted reply-status sequence on /prototype/reply-status (dev/test only)
// by fetching each server-rendered Turbo Stream step over GET so it works both directly
// and through Spec Chat's GET-only prototype proxy.
export default class extends Controller {
  static values = {
    stepUrl: String,
    run: String,
    direction: { type: String, default: "line" },
    delays: Array,
    pace: { type: Number, default: 1 },
  };

  connect() {
    this.stepIndex = 0;
    this.stopped = false;
    this.abortController = null;
    this.#scheduleNext();
  }

  disconnect() {
    this.stopped = true;
    if (this.timer) {
      clearTimeout(this.timer);
      this.timer = null;
    }
    if (this.abortController) {
      this.abortController.abort();
      this.abortController = null;
    }
  }

  #scheduleNext() {
    if (this.stopped || this.stepIndex >= this.delaysValue.length) return;

    const baseDelay = Number(this.delaysValue[this.stepIndex]) || 1000;
    const delay = Math.max(50, Math.round(baseDelay * this.paceValue));
    this.timer = setTimeout(() => {
      this.#advance();
    }, delay);
  }

  async #advance() {
    if (this.stopped) return;

    const index = this.stepIndex;
    this.stepIndex += 1;

    const url = new URL(this.stepUrlValue, window.location.origin);
    url.searchParams.set("run", this.runValue);
    url.searchParams.set("step", String(index));
    url.searchParams.set("direction", this.directionValue);

    this.abortController = new AbortController();

    try {
      const response = await fetch(url.toString(), {
        headers: {
          Accept: "text/vnd.turbo-stream.html",
        },
        signal: this.abortController.signal,
      });

      if (response.ok && !this.stopped) {
        const html = await response.text();
        if (!this.stopped && html.trim().length > 0) {
          await Turbo.renderStreamMessage(html);
        }
      }
    } catch (error) {
      if (error.name === "AbortError") return;
    }

    this.#scheduleNext();
  }
}
