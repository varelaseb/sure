import { Controller } from "@hotwired/stimulus";

// The payoff moment on Goals: opens full screen, records itself as shown, and
// plays once: the debt counts down to zero as the ring closes, the check pops
// with sparks and confetti, then the ladder, then what the rollover unlocks.
// Web Animations, so no stylesheet rules; under reduced motion it shows its
// end state at once. Continue (or Escape) moves on to Goals.
const SHORT = 300;
const LONG = 1000;
const EASE_OUT = "cubic-bezier(0, 0, 0.2, 1)";
const CONFETTI_PIECES = 44;
// A dot, a strip, then two plain pieces, over and over.
const CONFETTI_SHAPES = [
  "size-2 rounded-full",
  "w-1 h-3.5 rounded-xs",
  "w-2 h-3 rounded-xs",
  "w-2 h-3 rounded-xs",
];
const SPARKS = 12;
const PHONE_WIDTH = 1024;

const RISE = [
  { opacity: 0, transform: "translateY(12px)" },
  { opacity: 1, transform: "none" },
];
const POP = [
  { opacity: 0, transform: "scale(0.3)" },
  { opacity: 1, transform: "scale(1.15)", offset: 0.6 },
  { opacity: 1, transform: "scale(1)" },
];

export default class extends Controller {
  static targets = [
    "confetti",
    "seal",
    "halo",
    "ring",
    "check",
    "zeroReel",
    "ladder",
    "rungCheck",
    "countReel",
    "connector",
    "unlock",
    "payReel",
    "now",
    "sooner",
    "countdown",
    "away",
    "continue",
  ];
  static values = { recordUrl: String, colors: Array };

  connect() {
    if (!this.element.open) this.element.showModal();
    this.continueTarget.focus({ preventScroll: true });
    // Opening focuses Continue, which scrolls a phone past the moment's top.
    this.element.scrollTop = 0;
    this.recorded = this.#record();

    if (!window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      this.#play();
    }
  }

  // Moves on once the moment is recorded, so Goals no longer lists the paid
  // goal in the order.
  async continue(event) {
    event.preventDefault();
    await this.recorded;
    Turbo.visit(this.continueTarget.href, { action: "replace" });
  }

  // The moment is modal: Tab stays on Continue.
  trapFocus(event) {
    if (event.key !== "Tab") return;

    event.preventDefault();
    this.continueTarget.focus();
  }

  #record() {
    const token = document.querySelector('meta[name="csrf-token"]')?.content;
    return fetch(this.recordUrlValue, {
      method: "PATCH",
      headers: { "X-CSRF-Token": token, Accept: "application/json" },
      credentials: "same-origin",
    }).catch(() => {});
  }

  #play() {
    const at = (delay, duration = SHORT) => ({
      delay,
      duration,
      easing: EASE_OUT,
      fill: "backwards",
    });
    const burst = SHORT + LONG;

    this.element.animate([{ opacity: 0 }, { opacity: 1 }], at(0));
    this.#reel(this.zeroReelTarget, at(SHORT, LONG * 1.2));
    this.#closeRing(at(SHORT, LONG));
    this.checkTarget.animate(POP, at(burst));
    this.haloTarget.animate(
      [
        { opacity: 0.9, transform: "scale(1)" },
        { opacity: 0, transform: "scale(1.9)" },
      ],
      { ...at(burst, LONG * 1.5), fill: "both" },
    );
    this.#sparks(at(burst, LONG));
    this.#confetti(at(burst, LONG * 2.5));

    // The ladder: 1 of 2 debts cleared.
    const ladder = burst + SHORT;
    this.ladderTarget.animate(RISE, at(ladder));
    if (this.hasRungCheckTarget)
      this.rungCheckTarget.animate(POP, at(ladder + SHORT));
    this.#reel(this.countReelTarget, at(ladder + SHORT));
    if (this.hasConnectorTarget) {
      this.connectorTarget.animate(
        [{ transform: "scaleY(0)" }, { transform: "scaleY(1)" }],
        at(ladder + SHORT * 2),
      );
    }

    // What the rollover unlocks, then the debt-free countdown.
    const unlocks = ladder + SHORT * 3;
    if (this.hasUnlockTarget) {
      this.unlockTarget.animate(RISE, at(unlocks));
      if (this.hasPayReelTarget)
        this.#reel(this.payReelTarget, at(unlocks + SHORT, LONG));
      if (this.hasNowTarget)
        this.nowTarget.animate(RISE, at(unlocks + SHORT + LONG));
      if (this.hasSoonerTarget)
        this.soonerTarget.animate(POP, at(unlocks + SHORT * 2 + LONG));
    }
    this.countdownTarget.animate(RISE, at(unlocks + SHORT * 3 + LONG));
    if (this.hasAwayTarget)
      this.awayTarget.animate(POP, at(unlocks + SHORT * 4 + LONG));
  }

  // A reel rests on its last value; it plays from its first.
  #reel(reel, timing) {
    if (reel.children.length < 2) return;

    reel.animate(
      [{ transform: "translateY(0)" }, { transform: reel.style.transform }],
      timing,
    );
  }

  #closeRing(timing) {
    const arc = this.ringTarget.querySelector("circle:last-of-type");
    if (!arc) return;

    const full = Number(arc.getAttribute("stroke-dasharray"));
    arc.animate(
      [{ strokeDashoffset: full * 0.45 }, { strokeDashoffset: 0 }],
      timing,
    );
  }

  #sparks(timing) {
    const origin = this.#origin(this.sealTarget, "top-1/2");
    for (let i = 0; i < SPARKS; i++) {
      const angle = i * (360 / SPARKS);
      const spark = this.#piece(origin, "-m-1 size-2 rounded-full", i);
      spark
        .animate(
          [
            { opacity: 1, transform: `rotate(${angle}deg) translateY(0)` },
            { opacity: 0, transform: `rotate(${angle}deg) translateY(-128px)` },
          ],
          { ...timing, fill: "both" },
        )
        .finished.then(() => spark.remove());
    }
  }

  #confetti(timing) {
    const spread = window.innerWidth < PHONE_WIDTH ? 0.34 : 1;

    for (let i = 0; i < CONFETTI_PIECES; i++) {
      const piece = this.#piece(
        this.confettiTarget,
        `-left-1 -top-1.5 ${CONFETTI_SHAPES[i % CONFETTI_SHAPES.length]}`,
        i,
      );
      const x = (Math.random() * 1400 - 700) * spread;
      const y = -Math.random() * 340 * spread;
      const turn = (Math.random() < 0.5 ? -1 : 1) * (180 + Math.random() * 340);
      piece
        .animate(
          [
            {
              opacity: 1,
              transform: "translate(0, 0) rotate(0deg) scale(0.4)",
            },
            {
              opacity: 1,
              transform: `translate(${x}px, ${y}px) rotate(${turn}deg) scale(1)`,
              offset: 0.3,
            },
            {
              opacity: 0,
              transform: `translate(${x * 1.2}px, ${y + 420 * spread}px) rotate(${turn * 3}deg) scale(1)`,
            },
          ],
          { ...timing, fill: "both" },
        )
        .finished.then(() => piece.remove());
    }
  }

  #origin(parent, position) {
    const origin = document.createElement("span");
    origin.setAttribute("aria-hidden", "true");
    origin.className = `absolute left-1/2 ${position} size-0 pointer-events-none`;
    parent.prepend(origin);
    return origin;
  }

  #piece(parent, shape, index) {
    const piece = document.createElement("span");
    piece.className = `absolute ${shape}`;
    piece.style.backgroundColor =
      this.colorsValue[index % this.colorsValue.length];
    parent.append(piece);
    return piece;
  }
}
