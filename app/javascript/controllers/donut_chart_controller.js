import { Controller } from "@hotwired/stimulus";
import { buildCategoryTransactionsUrl } from "utils/transactions_filter_url";

const SVG_NS = "http://www.w3.org/2000/svg";
const EPSILON = 1e-12;
const PATH_EPSILON = 1e-6;
const PI = Math.PI;
const HALF_PI = PI / 2;
const TAU = 2 * PI;

function clampedAcos(x) {
  return x > 1 ? 0 : x < -1 ? PI : Math.acos(x);
}

function clampedAsin(x) {
  return x >= 1 ? HALF_PI : x <= -1 ? -HALF_PI : Math.asin(x);
}

function intersect(x0, y0, x1, y1, x2, y2, x3, y3) {
  const x10 = x1 - x0;
  const y10 = y1 - y0;
  const x32 = x3 - x2;
  const y32 = y3 - y2;
  let t = y32 * x10 - x32 * y10;
  if (t * t < EPSILON) return null;
  t = (x32 * (y0 - y2) - y32 * (x0 - x2)) / t;
  return [x0 + t * x10, y0 + t * y10];
}

function cornerTangents(x0, y0, x1, y1, r1, rc, cw) {
  const x01 = x0 - x1;
  const y01 = y0 - y1;
  const lo = (cw ? rc : -rc) / Math.sqrt(x01 * x01 + y01 * y01);
  const ox = lo * y01;
  const oy = -lo * x01;
  const x11 = x0 + ox;
  const y11 = y0 + oy;
  const x10 = x1 + ox;
  const y10 = y1 + oy;
  const x00 = (x11 + x10) / 2;
  const y00 = (y11 + y10) / 2;
  const dx = x10 - x11;
  const dy = y10 - y11;
  const d2 = dx * dx + dy * dy;
  const r = r1 - rc;
  const d = x11 * y10 - x10 * y11;
  const dd = (dy < 0 ? -1 : 1) * Math.sqrt(Math.max(0, r * r * d2 - d * d));
  let cx0 = (d * dy - dx * dd) / d2;
  let cy0 = (-d * dx - dy * dd) / d2;
  const cx1 = (d * dy + dx * dd) / d2;
  const cy1 = (-d * dx + dy * dd) / d2;
  const dx0 = cx0 - x00;
  const dy0 = cy0 - y00;
  const dx1 = cx1 - x00;
  const dy1 = cy1 - y00;

  if (dx0 * dx0 + dy0 * dy0 > dx1 * dx1 + dy1 * dy1) {
    cx0 = cx1;
    cy0 = cy1;
  }

  return {
    cx: cx0,
    cy: cy0,
    x01: -ox,
    y01: -oy,
    x11: cx0 * (r1 / r - 1),
    y11: cy0 * (r1 / r - 1),
  };
}

class SvgPath {
  #commands = "";
  #x0 = null;
  #y0 = null;
  #x1 = null;
  #y1 = null;

  moveTo(x, y) {
    this.#x0 = this.#x1 = x;
    this.#y0 = this.#y1 = y;
    this.#commands += `M${x},${y}`;
  }

  lineTo(x, y) {
    this.#x1 = x;
    this.#y1 = y;
    this.#commands += `L${x},${y}`;
  }

  arc(cx, cy, r, a0, a1, ccw) {
    const dx = r * Math.cos(a0);
    const dy = r * Math.sin(a0);
    const x0 = cx + dx;
    const y0 = cy + dy;
    const cw = ccw ? 0 : 1;
    let da = ccw ? a0 - a1 : a1 - a0;

    if (this.#x1 === null) {
      this.#commands += `M${x0},${y0}`;
    } else if (
      Math.abs(this.#x1 - x0) > PATH_EPSILON ||
      Math.abs(this.#y1 - y0) > PATH_EPSILON
    ) {
      this.#commands += `L${x0},${y0}`;
    }

    if (!r) return;

    if (da < 0) da = (da % TAU) + TAU;
    if (da > TAU - PATH_EPSILON) {
      this.#x1 = x0;
      this.#y1 = y0;
      this.#commands +=
        `A${r},${r},0,1,${cw},${cx - dx},${cy - dy}` +
        `A${r},${r},0,1,${cw},${x0},${y0}`;
    } else if (da > PATH_EPSILON) {
      this.#x1 = cx + r * Math.cos(a1);
      this.#y1 = cy + r * Math.sin(a1);
      this.#commands += `A${r},${r},0,${da >= PI ? 1 : 0},${cw},${this.#x1},${this.#y1}`;
    }
  }

  closePath() {
    if (this.#x1 !== null) {
      this.#x1 = this.#x0;
      this.#y1 = this.#y0;
      this.#commands += "Z";
    }
  }

  toString() {
    return this.#commands;
  }
}

function buildArcPath({
  innerRadius,
  outerRadius,
  startAngle,
  endAngle,
  cornerRadius = 0,
  padAngle = 0,
}) {
  let r0 = innerRadius;
  let r1 = outerRadius;
  if (r1 < r0) [r0, r1] = [r1, r0];

  const a0 = startAngle - HALF_PI;
  const a1 = endAngle - HALF_PI;
  const da = Math.abs(a1 - a0);
  const cw = a1 > a0;
  const path = new SvgPath();

  if (r1 <= EPSILON) {
    path.moveTo(0, 0);
  } else if (da > TAU - EPSILON) {
    path.moveTo(r1 * Math.cos(a0), r1 * Math.sin(a0));
    path.arc(0, 0, r1, a0, a1, !cw);
    if (r0 > EPSILON) {
      path.moveTo(r0 * Math.cos(a1), r0 * Math.sin(a1));
      path.arc(0, 0, r0, a1, a0, cw);
    }
  } else {
    let a01 = a0;
    let a11 = a1;
    let a00 = a0;
    let a10 = a1;
    let da0 = da;
    let da1 = da;
    const ap = padAngle / 2;
    const rp = ap > EPSILON ? Math.sqrt(r0 * r0 + r1 * r1) : 0;
    const rc = Math.min(Math.abs(r1 - r0) / 2, cornerRadius);
    let rc0 = rc;
    let rc1 = rc;

    if (rp > EPSILON) {
      let p0 = r0 > EPSILON ? clampedAsin((rp / r0) * Math.sin(ap)) : 0;
      let p1 = clampedAsin((rp / r1) * Math.sin(ap));
      da0 -= 2 * p0;
      if (da0 > EPSILON) {
        p0 *= cw ? 1 : -1;
        a00 += p0;
        a10 -= p0;
      } else {
        da0 = 0;
        a00 = (a0 + a1) / 2;
        a10 = a00;
      }
      da1 -= 2 * p1;
      if (da1 > EPSILON) {
        p1 *= cw ? 1 : -1;
        a01 += p1;
        a11 -= p1;
      } else {
        da1 = 0;
        a01 = (a0 + a1) / 2;
        a11 = a01;
      }
    }

    const x01 = r1 * Math.cos(a01);
    const y01 = r1 * Math.sin(a01);
    const x10 = r0 * Math.cos(a10);
    const y10 = r0 * Math.sin(a10);
    let x11 = 0;
    let y11 = 0;
    let x00 = 0;
    let y00 = 0;

    if (rc > EPSILON) {
      x11 = r1 * Math.cos(a11);
      y11 = r1 * Math.sin(a11);
      x00 = r0 * Math.cos(a00);
      y00 = r0 * Math.sin(a00);

      if (da < PI) {
        const oc = intersect(x01, y01, x00, y00, x11, y11, x10, y10);
        if (oc) {
          const ax = x01 - oc[0];
          const ay = y01 - oc[1];
          const bx = x11 - oc[0];
          const by = y11 - oc[1];
          const kc =
            1 /
            Math.sin(
              clampedAcos(
                (ax * bx + ay * by) /
                  (Math.sqrt(ax * ax + ay * ay) * Math.sqrt(bx * bx + by * by)),
              ) / 2,
            );
          const lc = Math.sqrt(oc[0] * oc[0] + oc[1] * oc[1]);
          rc0 = Math.min(rc, (r0 - lc) / (kc - 1));
          rc1 = Math.min(rc, (r1 - lc) / (kc + 1));
        }
      }
    }

    if (da1 > EPSILON) {
      if (rc1 > EPSILON) {
        const t0 = cornerTangents(x00, y00, x01, y01, r1, rc1, cw);
        const t1 = cornerTangents(x11, y11, x10, y10, r1, rc1, cw);
        path.moveTo(t0.cx + t0.x01, t0.cy + t0.y01);
        if (rc1 < rc) {
          path.arc(
            t0.cx,
            t0.cy,
            rc1,
            Math.atan2(t0.y01, t0.x01),
            Math.atan2(t1.y01, t1.x01),
            !cw,
          );
        } else {
          path.arc(
            t0.cx,
            t0.cy,
            rc1,
            Math.atan2(t0.y01, t0.x01),
            Math.atan2(t0.y11, t0.x11),
            !cw,
          );
          path.arc(
            0,
            0,
            r1,
            Math.atan2(t0.cy + t0.y11, t0.cx + t0.x11),
            Math.atan2(t1.cy + t1.y11, t1.cx + t1.x11),
            !cw,
          );
          path.arc(
            t1.cx,
            t1.cy,
            rc1,
            Math.atan2(t1.y11, t1.x11),
            Math.atan2(t1.y01, t1.x01),
            !cw,
          );
        }
      } else {
        path.moveTo(x01, y01);
        path.arc(0, 0, r1, a01, a11, !cw);
      }
    } else {
      path.moveTo(x01, y01);
    }

    if (r0 > EPSILON && da0 > EPSILON) {
      if (rc0 > EPSILON) {
        const t0 = cornerTangents(x10, y10, x11, y11, r0, -rc0, cw);
        const t1 = cornerTangents(x01, y01, x00, y00, r0, -rc0, cw);
        path.lineTo(t0.cx + t0.x01, t0.cy + t0.y01);
        if (rc0 < rc) {
          path.arc(
            t0.cx,
            t0.cy,
            rc0,
            Math.atan2(t0.y01, t0.x01),
            Math.atan2(t1.y01, t1.x01),
            !cw,
          );
        } else {
          path.arc(
            t0.cx,
            t0.cy,
            rc0,
            Math.atan2(t0.y01, t0.x01),
            Math.atan2(t0.y11, t0.x11),
            !cw,
          );
          path.arc(
            0,
            0,
            r0,
            Math.atan2(t0.cy + t0.y11, t0.cx + t0.x11),
            Math.atan2(t1.cy + t1.y11, t1.cx + t1.x11),
            cw,
          );
          path.arc(
            t1.cx,
            t1.cy,
            rc0,
            Math.atan2(t1.y11, t1.x11),
            Math.atan2(t1.y01, t1.x01),
            !cw,
          );
        }
      } else {
        path.arc(0, 0, r0, a10, a00, cw);
      }
    } else {
      path.lineTo(x10, y10);
    }
  }

  path.closePath();
  return path.toString();
}

function createSvgElement(tag, attrs = {}) {
  const el = document.createElementNS(SVG_NS, tag);
  for (const [key, value] of Object.entries(attrs)) {
    el.setAttribute(key, String(value));
  }
  return el;
}

function colorWithOpacity(color, opacity) {
  if (typeof color !== "string") return color;
  const trimmed = color.trim();

  const hexMatch = /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(trimmed);
  if (hexMatch) {
    let hex = hexMatch[1];
    if (hex.length === 3) {
      hex = hex[0] + hex[0] + hex[1] + hex[1] + hex[2] + hex[2];
    }
    const r = Number.parseInt(hex.slice(0, 2), 16);
    const g = Number.parseInt(hex.slice(2, 4), 16);
    const b = Number.parseInt(hex.slice(4, 6), 16);
    return `rgba(${r}, ${g}, ${b}, ${opacity})`;
  }

  const rgbMatch =
    /^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)(?:\s*,\s*[\d.]+)?\s*\)$/i.exec(
      trimmed,
    );
  if (rgbMatch) {
    return `rgba(${rgbMatch[1]}, ${rgbMatch[2]}, ${rgbMatch[3]}, ${opacity})`;
  }

  // CSS variables and unsupported color syntax pass through as written.
  return color;
}

// Connects to data-controller="donut-chart"
export default class extends Controller {
  static targets = [
    "chartContainer",
    "contentContainer",
    "defaultContent",
    "amount",
  ];
  static values = {
    segments: { type: Array, default: [] },
    // Concentric rings, outermost first. When present, `segments` is ignored.
    rings: { type: Array, default: [] },
    ringGap: { type: Number, default: 1.5 },
    unusedSegmentId: { type: String, default: "unused" },
    overageSegmentId: { type: String, default: "overage" },
    segmentHeight: { type: Number, default: 3 },
    segmentOpacity: { type: Number, default: 1 },
    extendedHover: { type: Boolean, default: false },
    hoverExtension: { type: Number, default: 3 },
    enableClick: { type: Boolean, default: false },
    startDate: String,
    endDate: String,
    accountIds: { type: Array, default: [] },
    // e.g. ["confirmed"] when the segment amounts exclude pending entries,
    // so the drill-down lists only what the arc counted.
    statuses: { type: Array, default: [] },
  };

  #viewBoxSize = 100;
  #minSegmentAngle = 0.02; // Minimum angle in radians (~1.15 degrees)
  #padAngle = 0.005; // Spacing between segments (~0.29 degrees)
  #visiblePaths = null;
  #segmentAbortController = null;
  #ssrAdopted = false;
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
    this.#mountChart();
    this.#fitAmountTargets();
    document.addEventListener("turbo:load", this.#redraw);
    document.addEventListener("turbo:morph", this.#syncAfterMorph);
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
    document.removeEventListener("turbo:load", this.#redraw);
    document.removeEventListener("turbo:morph", this.#syncAfterMorph);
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

  get #rings() {
    const rings = this.ringsValue.length
      ? this.ringsValue
      : [this.segmentsValue];
    return rings.map((segments) => this.#ringData(segments));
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

  #ringData(segments) {
    const totalPieValue = segments.reduce(
      (acc, s) => acc + Number(s.amount),
      0,
    );
    const minAmount = totalPieValue * (this.#minSegmentAngle / TAU);
    const visible = segments.filter((s) => Number(s.amount) > 0);

    // Tiny segments are widened so they stay visible. With several rings on
    // one scale the other segments shrink to absorb that widening, so every
    // ring still closes at its real total and the rings stay comparable.
    const widenedCount = visible.filter(
      (s) => Number(s.amount) < minAmount,
    ).length;
    const keptTotal = visible.reduce(
      (acc, s) => acc + (Number(s.amount) < minAmount ? 0 : Number(s.amount)),
      0,
    );
    const absorbedTotal = totalPieValue - widenedCount * minAmount;
    const shrink =
      this.ringsValue.length && keptTotal > 0 && absorbedTotal > 0
        ? absorbedTotal / keptTotal
        : 1;

    // Overage is always first segment, unused is always last segment
    return visible
      .map((s) => ({
        ...s,
        amount:
          Number(s.amount) < minAmount ? minAmount : Number(s.amount) * shrink,
      }))
      .sort((a, b) => {
        if (a.id === this.overageSegmentIdValue) return -1;
        if (b.id === this.overageSegmentIdValue) return 1;
        if (a.id === this.unusedSegmentIdValue) return 1;
        if (b.id === this.unusedSegmentIdValue) return -1;
        return b.amount - a.amount;
      });
  }

  #mountChart() {
    if (!this.hasChartContainerTarget) return;

    const ssrSvg = this.chartContainerTarget.querySelector(
      "svg[data-ssr='true']",
    );
    if (ssrSvg) {
      this.#ssrAdopted = true;
      this.#bindSsrSvg();
      return;
    }

    this.#ssrAdopted = false;
    this.#draw();
  }

  #redraw = () => {
    if (this.#ssrAdopted) {
      this.#bindSsrSvg();
      return;
    }
    this.#teardown();
    this.#draw();
  };

  #syncAfterMorph = () => {
    if (this.#ssrAdopted) {
      this.#bindSsrSvg();
      this.#fitAmountTargets();
    }
  };

  #teardown() {
    if (this.#segmentAbortController) {
      this.#segmentAbortController.abort();
      this.#segmentAbortController = null;
    }
    if (this.hasChartContainerTarget && !this.#ssrAdopted) {
      this.chartContainerTarget.replaceChildren();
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
    for (const ring of this.#rings) {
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

  #draw() {
    if (!this.hasChartContainerTarget) return;

    if (this.#segmentAbortController) {
      this.#segmentAbortController.abort();
    }
    this.#segmentAbortController = new AbortController();
    const { signal } = this.#segmentAbortController;

    const svg = createSvgElement("svg", {
      viewBox: `0 0 ${this.#viewBoxSize} ${this.#viewBoxSize}`,
      preserveAspectRatio: "xMidYMid meet",
      class: "w-full h-full",
    });

    const rootGroup = createSvgElement("g", {
      transform: `translate(${this.#viewBoxSize / 2}, ${this.#viewBoxSize / 2})`,
    });
    svg.appendChild(rootGroup);

    const rings = this.#rings;
    const ringStep = this.segmentHeightValue + this.ringGapValue;
    // Hover areas between rings share the gap so neither ring claims the other's pointer events.
    const betweenRingsExtension = Math.min(
      this.hoverExtensionValue,
      this.ringGapValue / 2,
    );

    rings.forEach((data, ringIndex) => {
      const outerRadius = this.#viewBoxSize / 2 - ringIndex * ringStep;
      const innerRadius = outerRadius - this.segmentHeightValue;
      const ringGroup = createSvgElement("g", { class: "ring" });
      rootGroup.appendChild(ringGroup);

      const total = data.reduce((acc, s) => acc + s.amount, 0);
      if (total <= 0) return;

      let angle = 0;
      for (const segment of data) {
        const startAngle = angle;
        const endAngle = angle + (segment.amount / total) * TAU;
        angle = endAngle;

        const segmentGroup = createSvgElement("g", {
          class: "arc pointer-events-auto",
          "data-segment-id": segment.id,
        });

        // Add invisible hover paths with extended area if enabled
        if (this.extendedHoverValue) {
          const outerExtension =
            ringIndex === 0 ? this.hoverExtensionValue : betweenRingsExtension;
          const innerExtension =
            ringIndex === rings.length - 1
              ? this.hoverExtensionValue
              : betweenRingsExtension;
          const hoverPath = createSvgElement("path", {
            class: "hover-path",
            d: buildArcPath({
              innerRadius: innerRadius - innerExtension,
              outerRadius: outerRadius + outerExtension,
              startAngle,
              endAngle,
              padAngle: this.#padAngle,
            }),
            fill: "transparent",
            "data-segment-id": segment.id,
          });
          hoverPath.style.pointerEvents = "all";
          segmentGroup.appendChild(hoverPath);
        }

        const fillColor = this.#transformRingColor(segment);
        const visiblePath = createSvgElement("path", {
          class: "visible-path",
          "data-segment-id": segment.id,
          "data-original-color": fillColor,
          fill: fillColor,
          d: buildArcPath({
            innerRadius,
            outerRadius,
            startAngle,
            endAngle,
            cornerRadius: this.segmentHeightValue,
            padAngle: this.#padAngle,
          }),
        });

        // Disable pointer events on visible paths if extended hover is enabled
        if (this.extendedHoverValue) {
          visiblePath.style.pointerEvents = "none";
        }

        segmentGroup.appendChild(visiblePath);
        this.#bindSegmentGroupEvents(segmentGroup, segment, signal);
        ringGroup.appendChild(segmentGroup);
      }
    });

    this.chartContainerTarget.replaceChildren(svg);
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

  #transformRingColor({ id, color }) {
    if (
      String(id) === this.unusedSegmentIdValue ||
      String(id) === this.overageSegmentIdValue ||
      this.segmentOpacityValue >= 1
    ) {
      return color;
    }

    return colorWithOpacity(color, this.segmentOpacityValue);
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
  // donut. Re-runs on draw, on resize, and when a segment template becomes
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
