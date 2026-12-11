import { Controller } from "@hotwired/stimulus";
import { buildCategoryTransactionsUrl } from "utils/transactions_filter_url";

// Connects to data-controller="donut-chart"
// Wires hover/click/highlight interactivity and inner amount text fitting onto
// the server-rendered DS::DonutRing SVG.
export default class extends Controller {
  static targets = [
    "chartContainer",
    "contentContainer",
    "defaultContent",
    "amount",
  ];
  static values = {
    segments: { type: Array, default: [] },
    rings: { type: Array, default: [] },
    ringGap: { type: Number, default: 1.5 },
    unusedSegmentId: { type: String, default: "unused" },
    overageSegmentId: { type: String, default: "overage" },
    segmentHeight: { type: Number, default: 3 },
    segmentOpacity: { type: Number, default: 1 },
    enableClick: { type: Boolean, default: false },
    startDate: String,
    endDate: String,
    accountIds: { type: Array, default: [] },
    // e.g. ["confirmed"] when the segment amounts exclude pending entries,
    // so the drill-down lists only what the arc counted.
    statuses: { type: Array, default: [] },
  };

  #viewBoxSize = 100;
  #visiblePaths = null;
  #segmentAbortController = null;
  #resizeObserver = null;
  #measureCanvas = null;
  // Largest square inscribed in a circle has side D/√2 ≈ 0.707·D. A single
  // line of text only needs horizontal room, so 0.78 leaves a touch of
  // padding without being overly conservative.
  #innerRingTextWidthRatio = 0.78;
  // ~text-sm (0.875rem at the default 16px root). Acceptance criterion is
  // "shrink proportionally, never below text-sm".
  #minAmountFontSizePx = 14;

  connect() {
    this.#bindSsrSvg();
    this.#fitAmountTargets();
    document.addEventListener("turbo:load", this.#sync);
    document.addEventListener("turbo:morph", this.#sync);
    this.element.addEventListener("mouseleave", this.#clearSegmentHover);
    this.contentContainerTarget.addEventListener(
      "mouseleave",
      this.#clearSegmentHover,
    );

    if (typeof ResizeObserver !== "undefined" && this.hasChartContainerTarget) {
      this.#resizeObserver = new ResizeObserver(() => this.#fitAmountTargets());
      this.#resizeObserver.observe(this.chartContainerTarget);
    }
  }

  disconnect() {
    this.#teardown();
    document.removeEventListener("turbo:load", this.#sync);
    document.removeEventListener("turbo:morph", this.#sync);
    this.element.removeEventListener("mouseleave", this.#clearSegmentHover);
    this.contentContainerTarget.removeEventListener(
      "mouseleave",
      this.#clearSegmentHover,
    );

    if (this.#resizeObserver) {
      this.#resizeObserver.disconnect();
      this.#resizeObserver = null;
    }
  }

  get #ringCount() {
    return this.ringsValue.length || 1;
  }

  // Radial depth taken up by every ring plus the gaps between them.
  get #ringDepth() {
    return (
      this.#ringCount * this.segmentHeightValue +
      (this.#ringCount - 1) * this.ringGapValue
    );
  }

  #sync = () => {
    this.#bindSsrSvg();
    this.#fitAmountTargets();
  };

  #teardown() {
    if (this.#segmentAbortController) {
      this.#segmentAbortController.abort();
      this.#segmentAbortController = null;
    }
    this.#visiblePaths = null;
  }

  #bindSsrSvg() {
    if (!this.hasChartContainerTarget) return;

    if (this.#segmentAbortController) {
      this.#segmentAbortController.abort();
    }
    this.#segmentAbortController = new AbortController();
    const { signal } = this.#segmentAbortController;

    const segmentsById = new Map();
    const rawRings = this.ringsValue.length
      ? this.ringsValue
      : [this.segmentsValue];
    for (const ring of rawRings) {
      for (const segment of ring) {
        segmentsById.set(String(segment.id), segment);
      }
    }

    const groups = this.chartContainerTarget.querySelectorAll("g.arc");
    for (const group of groups) {
      const id =
        group.dataset.segmentId ||
        group.querySelector("[data-segment-id]")?.dataset.segmentId;
      const segment = segmentsById.get(String(id)) || { id };
      this.#bindSegmentGroupEvents(group, segment, signal);
    }

    this.#visiblePaths = Array.from(
      this.chartContainerTarget.querySelectorAll("path.visible-path"),
    );
  }

  #bindSegmentGroupEvents(group, segment, signal) {
    // Ensures that user can click on default content without triggering hover on a segment if that is their intent
    let hoverTimeout = null;

    group.addEventListener(
      "mouseover",
      () => {
        hoverTimeout = setTimeout(() => {
          this.#clearSegmentHover();
          this.#handleSegmentHover(String(segment.id));
        }, 10);
      },
      { signal },
    );

    group.addEventListener(
      "mouseleave",
      (event) => {
        clearTimeout(hoverTimeout);
        const leavingUnused = String(segment.id) === this.unusedSegmentIdValue;
        if (
          leavingUnused ||
          !this.contentContainerTarget.contains(event.relatedTarget)
        ) {
          this.#clearSegmentHover();
        }
      },
      { signal },
    );

    group.addEventListener(
      "click",
      () => {
        if (this.enableClickValue) {
          this.#handleClick(segment);
        }
      },
      { signal },
    );
  }

  #getVisiblePaths() {
    if (this.#visiblePaths) return this.#visiblePaths;
    if (!this.hasChartContainerTarget) return [];
    return Array.from(
      this.chartContainerTarget.querySelectorAll("path.visible-path"),
    );
  }

  // Highlights segment and shows segment specific content (all other segments are grayed out)
  #handleSegmentHover(segmentId) {
    const template = this.element.querySelector(`#segment_${segmentId}`);
    const unusedSegmentId = this.unusedSegmentIdValue;

    if (!template) return;

    for (const path of this.#getVisiblePaths()) {
      if (path.dataset.segmentId === segmentId) {
        path.setAttribute(
          "fill",
          path.dataset.segmentId === unusedSegmentId
            ? "var(--budget-unused-fill)"
            : path.dataset.originalColor,
        );
      } else {
        path.setAttribute("fill", "var(--budget-unallocated-fill)");
      }
    }

    this.defaultContentTarget.classList.add("hidden");
    template.classList.remove("hidden");

    // The newly-visible amount is now in flow; re-fit in case the container
    // size has changed since initial draw.
    this.#fitAmountTargets(template);
  }

  // Restores original segment colors and hides segment specific content
  #clearSegmentHover = () => {
    this.defaultContentTarget.classList.remove("hidden");

    for (const path of this.#getVisiblePaths()) {
      path.setAttribute("fill", path.dataset.originalColor);
      path.style.opacity = "";
    }

    for (const child of this.contentContainerTarget.children) {
      if (child !== this.defaultContentTarget) {
        child.classList.add("hidden");
      }
    }
  };

  // Handles click on segment (optional, controlled by enableClick value)
  #handleClick(segment) {
    if (!segment.filter_value) return;

    Turbo.visit(
      buildCategoryTransactionsUrl({
        filterValue: segment.filter_value,
        startDate: this.startDateValue,
        endDate: this.endDateValue,
        accountIds: this.accountIdsValue,
        statuses: this.statusesValue,
      }),
    );
  }

  // Public methods for external highlighting (e.g., from category list hover)
  highlightSegment(event) {
    const segmentId = event.currentTarget.dataset.categoryId;

    for (const path of this.#getVisiblePaths()) {
      path.style.opacity = path.dataset.segmentId === segmentId ? "1" : "0.3";
    }
  }

  unhighlightSegment() {
    for (const path of this.#getVisiblePaths()) {
      path.style.opacity = "";
    }
  }

  // Shrinks amount text down so it never overflows the inner ring of the
  // donut. Re-runs on connect, on resize, and when a segment template becomes
  // visible. Optional `scope` limits the work to a subtree (e.g. the segment
  // that just appeared).
  #fitAmountTargets(scope = null) {
    if (!this.hasChartContainerTarget || !this.hasAmountTarget) return;

    // The donut SVG uses `preserveAspectRatio="xMidYMid meet"`, so the actual
    // rendered diameter is the *smaller* of the container's width and height.
    // Using width alone over-estimates available room in non-square cells
    // (e.g. the budget show page renders the donut inside a grid column that
    // grows wider than tall on large viewports).
    const rect = this.chartContainerTarget.getBoundingClientRect();
    const containerSize = Math.min(rect.width, rect.height);
    if (containerSize <= 0) return;

    const innerDiameterRatio =
      (this.#viewBoxSize - 2 * this.#ringDepth) / this.#viewBoxSize;
    const availableWidth =
      containerSize * innerDiameterRatio * this.#innerRingTextWidthRatio;
    if (availableWidth <= 0) return;

    const targets = scope
      ? this.amountTargets.filter((el) => scope.contains(el))
      : this.amountTargets;

    targets.forEach((el) => this.#fitAmountElement(el, availableWidth));
  }

  #fitAmountElement(element, availableWidth) {
    // Reset previous inline sizing so we measure at the source size each pass.
    element.style.fontSize = "";

    const text = element.textContent.trim();
    if (!text) return;

    const computed = window.getComputedStyle(element);
    const baseFontSize = Number.parseFloat(computed.fontSize);
    if (!baseFontSize) return;

    // Canvas-based measurement works for hidden elements (segment_<id>
    // templates start with `display: none`), where scrollWidth would be 0.
    const intrinsicWidth = this.#measureTextWidth(text, computed, baseFontSize);
    if (intrinsicWidth <= 0 || intrinsicWidth <= availableWidth) return;

    const scaled = Math.max(
      this.#minAmountFontSizePx,
      Math.floor((availableWidth / intrinsicWidth) * baseFontSize),
    );

    if (Math.abs(scaled - baseFontSize) >= 1) {
      element.style.fontSize = `${scaled}px`;
    }
  }

  #measureTextWidth(text, computed, fontSize) {
    if (!this.#measureCanvas) {
      this.#measureCanvas = document.createElement("canvas");
    }
    const ctx = this.#measureCanvas.getContext("2d");
    if (!ctx) return 0;

    const fontStyle = computed.fontStyle || "normal";
    const fontWeight = computed.fontWeight || "400";
    const fontFamily = computed.fontFamily || "sans-serif";
    ctx.font = `${fontStyle} ${fontWeight} ${fontSize}px ${fontFamily}`;
    return ctx.measureText(text).width;
  }
}
