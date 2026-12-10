import { Controller } from "@hotwired/stimulus";

// One-off motion on a Goals card: a moved card flashes its new place, and a
// debt goal passing a quarter of the way to zero pops its mark, bursts, and
// shows its pill. Web Animations, so no stylesheet rules; skipped under
// reduced motion, where the card simply shows its end state. A quarter is
// recorded as shown once the card is on screen, so a prefetch of Goals never spends it.
export default class extends Controller {
  static targets = ["mark", "pill"];
  static values = { kind: String, recordUrl: String };

  connect() {
    if (this.hasRecordUrlValue) this.#record();
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;

    if (this.kindValue === "moved") this.#moved();
    if (this.kindValue === "quarter") this.#quarter();
  }

  #record() {
    const token = document.querySelector('meta[name="csrf-token"]')?.content;
    fetch(this.recordUrlValue, {
      method: "PATCH",
      headers: { "X-CSRF-Token": token, Accept: "application/json" },
      credentials: "same-origin",
    }).catch(() => {});
  }

  #moved() {
    this.element.animate(
      [
        { boxShadow: "0 0 0 3px var(--color-focus-ring)" },
        { boxShadow: "0 0 0 0 transparent" },
      ],
      { duration: 1000, easing: "cubic-bezier(0, 0, 0.2, 1)" },
    );
  }

  #quarter() {
    const pop = [
      { transform: "scale(0.3)", opacity: 0 },
      { transform: "scale(1.3)", opacity: 1, offset: 0.6 },
      { transform: "scale(1)", opacity: 1 },
    ];
    const easing = "cubic-bezier(0, 0, 0.2, 1)";

    if (this.hasMarkTarget) {
      this.markTarget.animate(
        pop.map((frame) => ({
          ...frame,
          transform: `translate(-50%, -50%) ${frame.transform}`,
        })),
        { duration: 300, delay: 600, easing, fill: "backwards" },
      );
      this.#burst(this.markTarget);
    }
    if (this.hasPillTarget) {
      this.pillTarget.animate(pop, {
        duration: 300,
        delay: 1000,
        easing,
        fill: "backwards",
      });
    }
    this.element.animate(
      [
        {
          boxShadow:
            "0 0 0 4px color-mix(in oklab, var(--color-success) 35%, transparent)",
        },
        { boxShadow: "0 0 0 0 transparent" },
      ],
      { duration: 2000, delay: 600, easing },
    );
  }

  // Eight sparks fly out from the mark and fade.
  #burst(mark) {
    const origin = document.createElement("span");
    origin.setAttribute("aria-hidden", "true");
    origin.className = "absolute top-1/2 size-0 pointer-events-none";
    origin.style.left = mark.style.left;
    mark.after(origin);

    for (let i = 0; i < 8; i++) {
      const spark = document.createElement("span");
      spark.className =
        "absolute -left-0.75 -top-0.75 size-1.5 rounded-full bg-success";
      origin.append(spark);
      const angle = i * 45;
      spark
        .animate(
          [
            { opacity: 1, transform: `rotate(${angle}deg) translateY(0)` },
            { opacity: 0, transform: `rotate(${angle}deg) translateY(-30px)` },
          ],
          {
            duration: 1000,
            delay: 600,
            easing: "cubic-bezier(0, 0, 0.2, 1)",
            fill: "both",
          },
        )
        .finished.then(() => spark.remove());
    }
  }
}
