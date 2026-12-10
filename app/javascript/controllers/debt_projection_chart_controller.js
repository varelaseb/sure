import { Controller } from "@hotwired/stimulus";
import * as d3 from "d3";

// A debt goal's owed at each month end, one bar a month until it is paid off
// (goals spec #goals-debt-detail). Months that take another goal's rolled
// over payments draw lighter; the target month's end carries a dashed line,
// and the month the debt reaches zero is labelled with its zero amount.
// Months past the payoff, up to a later target, have no bar.

const MARGIN = { top: 18, right: 4, bottom: 22, left: 4 };
const LABEL_MIN_PX = 32;

export default class extends Controller {
  static values = {
    data: Array,
    targetLabel: { type: String, default: "Target" },
  };

  connect() {
    this._draw();
    this._resizeObserver = new ResizeObserver(() => this._scheduleDraw());
    this._resizeObserver.observe(this.element);
  }

  disconnect() {
    this._resizeObserver?.disconnect();
    if (this._frame) cancelAnimationFrame(this._frame);
  }

  _scheduleDraw() {
    if (this._frame) return;
    this._frame = requestAnimationFrame(() => {
      this._frame = null;
      this._draw();
    });
  }

  _draw() {
    const root = d3.select(this.element);
    root.selectAll("*").remove();

    const data = this.dataValue || [];
    const width = this.element.clientWidth;
    const height = this.element.clientHeight;
    if (data.length === 0 || width < 50 || height < 50) return;

    const innerWidth = width - MARGIN.left - MARGIN.right;
    const innerHeight = height - MARGIN.top - MARGIN.bottom;

    const svg = root
      .append("svg")
      .attr("width", width)
      .attr("height", height)
      .attr("viewBox", [0, 0, width, height])
      .attr("aria-hidden", "true");
    const group = svg
      .append("g")
      .attr("transform", `translate(${MARGIN.left},${MARGIN.top})`);

    const x = d3
      .scaleBand()
      .domain(data.map((_, index) => index))
      .range([0, innerWidth])
      .padding(0.44);
    const max = d3.max(data, (d) => d.owed || 0) || 1;
    const y = d3.scaleLinear().domain([0, max]).range([innerHeight, 0]);

    group
      .append("line")
      .attr("x1", 0)
      .attr("x2", innerWidth)
      .attr("y1", innerHeight)
      .attr("y2", innerHeight)
      .attr("stroke", "var(--color-tertiary)");

    const bars = data.filter((d) => d.owed !== null);
    group
      .selectAll("rect.bar")
      .data(bars)
      .join("rect")
      .attr("class", "bar")
      .attr("x", (d) => x(data.indexOf(d)))
      .attr("width", x.bandwidth())
      .attr("y", (d) => Math.min(y(d.owed), innerHeight - 2))
      .attr("height", (d) => Math.max(innerHeight - y(d.owed), 2))
      .attr("rx", 3)
      .attr("fill", "var(--utility-bg-subdued)")
      .attr("fill-opacity", (d) => (d.rolled ? 0.5 : 1))
      .append("title")
      .text((d) => `${d.month}: ${d.owed_label}`);

    const every = Math.max(1, Math.ceil(LABEL_MIN_PX / x.step()));
    group
      .selectAll("text.month")
      .data(data)
      .join("text")
      .attr("class", "month")
      .attr("x", (_, index) => x(index) + x.bandwidth() / 2)
      .attr("y", innerHeight + 16)
      .attr("text-anchor", "middle")
      .attr("font-size", 11)
      .attr("fill", "var(--utility-text-secondary)")
      .text((d, index) =>
        index % every === 0 || d.target || d.paid_off ? d.label : "",
      );

    const paidOff = data.findIndex((d) => d.paid_off);
    if (paidOff >= 0) {
      group
        .append("text")
        .attr("x", x(paidOff) + x.bandwidth() / 2)
        .attr("y", innerHeight - 8)
        .attr("text-anchor", "middle")
        .attr("font-size", 11)
        .attr("font-weight", 500)
        .attr("fill", "var(--color-success)")
        .text(data[paidOff].owed_label);
    }

    const target = data.findIndex((d) => d.target);
    if (target >= 0) {
      const lineX = x(target) + x.bandwidth() + (x.step() - x.bandwidth()) / 2;
      group
        .append("line")
        .attr("x1", lineX)
        .attr("x2", lineX)
        .attr("y1", 0)
        .attr("y2", innerHeight)
        .attr("stroke", "var(--color-warning)")
        .attr("stroke-width", 1.5)
        .attr("stroke-dasharray", "4 3");
      group
        .append("text")
        .attr("x", lineX < LABEL_MIN_PX * 2 ? lineX + 4 : lineX - 4)
        .attr("y", -6)
        .attr("text-anchor", lineX < LABEL_MIN_PX * 2 ? "start" : "end")
        .attr("font-size", 11)
        .attr("font-weight", 500)
        .attr("fill", "var(--color-warning)")
        .text(this.targetLabelValue);
    }
  }
}
