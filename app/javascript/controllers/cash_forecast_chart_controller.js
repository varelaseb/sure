import { Controller } from "@hotwired/stimulus";
import * as d3 from "d3";
import {
  CHART_TOOLTIP_CLASSES,
  CHART_TOOLTIP_CONTEXT_CLASSES,
  CHART_TOOLTIP_VALUE_CLASSES,
} from "utils/chart_tooltip";
import SettledResize from "utils/settled_resize";

// Cash at month end for each month of the forecast, one bar a month, below
// the zero line when the month runs short and below the credit line when the
// family's credit cannot cover it. A month in which a goal finishes is
// flagged, named over its bar where the names fit, else in the keys below the
// chart. Pointing at or tapping a month shows what came in and went out that
// month.
const MARGIN = { top: 12, right: 4, bottom: 24, left: 4 };
const FLAG_COLOR = "var(--color-success)";
const FLAG_GAP_PX = 6;
const FLAG_HEIGHT_PX = { named: 14, keyed: 6 };
const FLAG_LABEL_GAP_PX = 4;
const FLAG_LABEL_SIZE_PX = 12;
const FLAG_LABELS_APART_PX = 8;
const BAND_PADDING = 0.28;
const LABEL_GAP_PX = 6;
const STATUS_COLOR = {
  short: "var(--color-warning)",
  out_of_credit: "var(--color-destructive)",
};
const STATUS_TEXT = {
  short: "text-primary",
  out_of_credit: "text-destructive",
};

export default class extends Controller {
  static targets = ["canvas", "keys"];

  static values = {
    data: Array,
    credit: Number,
    creditLabel: String,
    label: String,
    moneyInLabel: String,
    moneyOutLabel: String,
    cashAtEndLabel: String,
  };

  _settledResize = null;

  connect() {
    this._install();
    document.addEventListener("turbo:load", this._reinstall);
    this._settledResize = new SettledResize(this.canvasTarget, this._reinstall, {
      margins: { left: MARGIN.left, right: MARGIN.right },
    });
    this._settledResize.start();
  }

  disconnect() {
    this._teardown();
    document.removeEventListener("turbo:load", this._reinstall);
    this._settledResize?.stop();
  }

  _reinstall = () => {
    this._teardown();
    this._install();
    this._settledResize?.drew();
  };

  _teardown() {
    d3.select(this.canvasTarget).selectAll("*").remove();
  }

  _install() {
    const canvas = this.canvasTarget;
    const width = canvas.clientWidth;
    const height = canvas.clientHeight;
    const data = this.dataValue || [];
    if (width < 50 || height < 50 || data.length === 0) return;

    const innerWidth = width - MARGIN.left - MARGIN.right;

    const svg = d3
      .select(canvas)
      .append("svg")
      .attr("width", width)
      .attr("height", height)
      .attr("viewBox", [0, 0, width, height])
      .attr("role", "img")
      .attr("aria-label", this.labelValue);

    const x = d3
      .scaleBand()
      .domain(data.map((d) => d.index))
      .range([0, innerWidth])
      .padding(BAND_PADDING);

    const flagged = data.filter((d) => d.milestone);
    const flagLabels = this._flagLabels(svg, flagged, x, innerWidth);
    if (this.hasKeysTarget) this.keysTarget.hidden = Boolean(flagLabels);
    const flagLength = FLAG_HEIGHT_PX[flagLabels ? "named" : "keyed"];
    const headroom = flagged.length
      ? FLAG_GAP_PX +
        flagLength +
        (flagLabels ? FLAG_LABEL_GAP_PX + FLAG_LABEL_SIZE_PX : 0)
      : 0;
    const top = MARGIN.top + headroom;
    const innerHeight = height - top - MARGIN.bottom;

    const group = svg
      .append("g")
      .attr("transform", `translate(${MARGIN.left},${top})`);

    const low = Math.min(
      0,
      d3.min(data, (d) => d.end),
    );
    const high = Math.max(
      0,
      d3.max(data, (d) => d.end),
    );
    const y = d3
      .scaleLinear()
      .domain([low * 1.08, high * 1.08 || 1])
      .range([innerHeight, 0]);
    const zero = y(0);

    const tooltip = d3
      .select(canvas)
      .append("div")
      .attr("class", `${CHART_TOOLTIP_CLASSES} opacity-0 top-0 left-0`);

    const months = group
      .selectAll("g.month")
      .data(data)
      .join("g")
      .attr("class", "month cursor-default")
      .attr("data-month-index", (d) => d.index);

    // The whole column answers the pointer, not only the bar, so a short bar
    // is as easy to point at as a tall one.
    months
      .append("rect")
      .attr("x", (d) => x(d.index) - (x.step() - x.bandwidth()) / 2)
      .attr("y", 0)
      .attr("width", x.step())
      .attr("height", innerHeight)
      .attr("rx", 4)
      .attr("fill", (d) => STATUS_COLOR[d.status] || "transparent")
      .attr("fill-opacity", (d) => (d.status ? 0.1 : 0));

    months
      .append("rect")
      .attr("class", "bar")
      .attr("x", (d) => x(d.index))
      .attr("y", (d) => Math.min(y(d.end), zero))
      .attr("width", x.bandwidth())
      .attr("height", (d) => Math.max(2, Math.abs(y(d.end) - zero)))
      .attr("rx", 3)
      .attr(
        "fill",
        (d) =>
          STATUS_COLOR[d.status] ||
          (d.milestone ? FLAG_COLOR : "var(--color-gray-400)"),
      );

    // Each month a goal finishes: a flag over its bar, and its goals' names
    // over the flag where they fit.
    const flagFoot = (d) => Math.min(y(d.end), zero) - FLAG_GAP_PX;
    const flagTop = (d) => flagFoot(d) - flagLength;
    group
      .selectAll("line.flag")
      .data(flagged)
      .join("line")
      .attr("class", "flag")
      .attr("x1", (d) => x(d.index) + x.bandwidth() / 2)
      .attr("x2", (d) => x(d.index) + x.bandwidth() / 2)
      .attr("y1", flagFoot)
      .attr("y2", flagTop)
      .attr("stroke", FLAG_COLOR)
      .attr("stroke-width", 1.5);
    if (flagLabels) {
      group
        .selectAll("text.flag-label")
        .data(flagged)
        .join("text")
        .attr("class", "flag-label fill-current text-primary")
        .attr("x", (d) => flagLabels.get(d.index).x)
        .attr("y", (d) => flagTop(d) - FLAG_LABEL_GAP_PX)
        .attr("text-anchor", (d) => flagLabels.get(d.index).anchor)
        .style("font-size", `${FLAG_LABEL_SIZE_PX}px`)
        .style("font-weight", 500)
        .text((d) => d.milestone);
    }

    group
      .append("line")
      .attr("x1", 0)
      .attr("x2", innerWidth)
      .attr("y1", zero)
      .attr("y2", zero)
      .attr("stroke", "var(--color-gray-300)")
      .attr("stroke-dasharray", low < 0 ? "3 3" : null);

    // Where the available credit runs out, once a month reaches it.
    const creditFloor = -this.creditValue;
    if (data.some((d) => d.status === "out_of_credit") && creditFloor < 0) {
      const floorY = y(creditFloor);
      group
        .append("line")
        .attr("x1", 0)
        .attr("x2", innerWidth)
        .attr("y1", floorY)
        .attr("y2", floorY)
        .attr("stroke", "var(--color-destructive)")
        .attr("stroke-dasharray", "4 3");
      group
        .append("text")
        .attr("x", 0)
        .attr("y", floorY - 4)
        .attr("class", "fill-current text-destructive")
        .style("font-size", "12px")
        .style("font-weight", 500)
        .text(this.creditLabelValue);
    }

    const show = (event, d) => {
      months
        .selectAll("rect.bar")
        .attr("fill-opacity", (m) => (m.index === d.index ? 1 : 0.45));
      tooltip.html(this._tooltip(d)).style("opacity", 1);
      const node = tooltip.node();
      // Along the top, beside the month rather than over it, so the pointer
      // and the month it rests on stay in view.
      const columnLeft = MARGIN.left + x(d.index);
      const columnRight = columnLeft + x.bandwidth();
      const beside =
        columnRight + 8 + node.offsetWidth <= width
          ? columnRight + 8
          : columnLeft - 8 - node.offsetWidth;
      const left = Math.max(0, Math.min(width - node.offsetWidth, beside));
      tooltip.style("left", `${left}px`).style("top", "0px");
    };
    const hide = () => {
      months.selectAll("rect.bar").attr("fill-opacity", 1);
      tooltip.style("opacity", 0);
    };

    months.on("mouseenter", show).on("click", show);
    svg.on("mouseleave", hide);

    const labels = group
      .append("g")
      .attr("transform", `translate(0,${innerHeight + 6})`)
      .selectAll("text")
      .data(data)
      .join("text")
      .attr("x", (d) => x(d.index) + x.bandwidth() / 2)
      .attr("dy", "0.71em")
      .attr("text-anchor", "middle")
      .attr(
        "class",
        (d) => `fill-current ${STATUS_TEXT[d.status] || "text-secondary"}`,
      )
      .style("font-size", "12px")
      .style("font-weight", 500)
      .text((d) => d.short_label);

    // Every other month when the short names touch, as on a phone.
    const widest =
      d3.max(labels.nodes(), (node) => node.getComputedTextLength()) || 0;
    if (widest > x.step() - LABEL_GAP_PX) {
      labels.style("display", (_d, i) => (i % 2 === 0 ? null : "none"));
    }
  }

  // Where each flagged month's name sits over its bar: centred, or held to
  // the edge it would cross. Null when any name is wider than the chart or
  // two would touch, so the keys below the chart name them instead.
  _flagLabels(svg, flagged, x, innerWidth) {
    if (flagged.length === 0) return null;

    const probe = svg
      .append("text")
      .style("font-size", `${FLAG_LABEL_SIZE_PX}px`)
      .style("font-weight", 500);
    const placed = flagged.map((d) => {
      const textWidth = probe.text(d.milestone).node().getComputedTextLength();
      const barLeft = x(d.index);
      const barRight = barLeft + x.bandwidth();
      const centre = (barLeft + barRight) / 2;
      if (centre - textWidth / 2 < 0) {
        return { index: d.index, left: barLeft, right: barLeft + textWidth, x: barLeft, anchor: "start" };
      }
      if (centre + textWidth / 2 > innerWidth) {
        return { index: d.index, left: barRight - textWidth, right: barRight, x: barRight, anchor: "end" };
      }
      return { index: d.index, left: centre - textWidth / 2, right: centre + textWidth / 2, x: centre, anchor: "middle" };
    });
    probe.remove();

    const fits = placed.every(
      (label, i) =>
        label.left >= 0 &&
        label.right <= innerWidth &&
        (i === 0 || label.left >= placed[i - 1].right + FLAG_LABELS_APART_PX),
    );
    return fits ? new Map(placed.map((label) => [label.index, label])) : null;
  }

  // Goal names are the owner's own text, so they go in as text, never markup.
  _milestoneNote(d) {
    if (!d.milestone_text) return "";

    const note = document.createElement("div");
    note.className = "mb-1 font-medium text-success";
    note.textContent = d.milestone_text;
    return note.outerHTML;
  }

  _tooltip(d) {
    const row = (label, value, tone = "text-primary") =>
      `<div class="flex justify-between gap-4"><span class="text-secondary">${label}</span><span class="${CHART_TOOLTIP_VALUE_CLASSES} ${tone}">${value}</span></div>`;

    return `
      <div class="${CHART_TOOLTIP_CONTEXT_CLASSES}">${d.label}${d.status_text ? ` · <span class="font-medium ${STATUS_TEXT[d.status]}">${d.status_text}</span>` : ""}</div>
      ${this._milestoneNote(d)}
      <div class="space-y-0.5 min-w-44">
        ${row(this.moneyInLabelValue, d.in_text)}
        ${row(this.moneyOutLabelValue, d.out_text)}
        ${row(this.cashAtEndLabelValue, d.end_text, d.status === "out_of_credit" ? "text-destructive" : "text-primary")}
      </div>
    `;
  }
}
