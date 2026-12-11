import { Controller } from "@hotwired/stimulus";

// Drives the interactive mid-reply steering prototype on /prototype/mid-reply-steer
// (dev/test only) by intercepting composer submission and fetching server-rendered
// Turbo Stream steps over GET so it works directly and through Spec Chat's GET-only proxy.
export default class extends Controller {
  static values = {
    stepUrl: String,
    run: String,
    direction: { type: String, default: "queued-strip" },
    takeDelay: { type: Number, default: 1800 },
    doneDelay: { type: Number, default: 2000 },
    pace: { type: Number, default: 1 },
  };

  connect() {
    this.stopped = false;
    this.phase = "idle";
    this.timer = null;
    this.controllers = new Set();
    this.pendingQueue = Promise.resolve();
  }

  disconnect() {
    this.stopped = true;
    if (this.timer) {
      clearTimeout(this.timer);
      this.timer = null;
    }
    for (const controller of this.controllers) {
      controller.abort();
    }
    this.controllers.clear();
  }

  submit(event) {
    event.preventDefault();

    const input = this.element.querySelector(
      '[data-testid="chat-composer-input"]',
    );
    const content = input ? input.value.trim() : "";
    if (!content) return;

    input.value = "";
    input.dispatchEvent(new Event("input", { bubbles: true }));

    if (this.phase === "taken" || this.phase === "done") return;

    const queueRequest = this.#fetchStream("queue", { content });
    this.pendingQueue = this.pendingQueue.then(() => queueRequest);

    if (this.phase === "idle") {
      this.phase = "queued";
      this.#schedulePhase("taken", this.takeDelayValue);
    }
  }

  #schedulePhase(phase, baseDelayMs) {
    const delay = Math.max(40, Math.round(baseDelayMs * this.paceValue));
    this.timer = setTimeout(async () => {
      if (this.stopped) return;

      if (phase === "taken") {
        await this.pendingQueue;
        if (this.stopped) return;
      }

      const ok = await this.#fetchStream(phase);
      if (!ok || this.stopped) return;

      this.phase = phase;
      if (phase === "taken") {
        this.#schedulePhase("done", this.doneDelayValue);
      }
    }, delay);
  }

  async #fetchStream(phase, extraParams = {}) {
    if (this.stopped) return false;

    const url = new URL(this.stepUrlValue, window.location.origin);
    url.searchParams.set("run", this.runValue);
    url.searchParams.set("direction", this.directionValue);
    url.searchParams.set("phase", phase);
    for (const [key, value] of Object.entries(extraParams)) {
      url.searchParams.set(key, String(value));
    }

    const controller = new AbortController();
    this.controllers.add(controller);

    try {
      const response = await fetch(url.toString(), {
        headers: {
          Accept: "text/vnd.turbo-stream.html",
        },
        signal: controller.signal,
      });

      if (!response.ok || this.stopped) return false;

      const html = await response.text();
      if (!this.stopped && html.trim().length > 0) {
        await Turbo.renderStreamMessage(html);
      }
      return true;
    } catch (error) {
      if (error.name === "AbortError") return false;
      return false;
    } finally {
      this.controllers.delete(controller);
    }
  }
}
