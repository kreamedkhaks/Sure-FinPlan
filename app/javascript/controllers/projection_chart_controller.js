import { Controller } from "@hotwired/stimulus";
import { createChartTooltip } from "utils/chart_tooltip";

const POINTER_GAP_PX = 14;

// Where the pointer was on each chart that left the page with a year showing,
// by the chart's id.
const pointers = new Map();

// Shows the figures of the year under the pointer. The chart itself, and each
// year's figures in a <template>, are drawn by the server. The server can also
// draw a chart again in place of itself, and the pointer keeps its year then.
export default class extends Controller {
  static targets = ["plot", "column"];

  connect() {
    this.tooltip = createChartTooltip(this.element);
    this.#resume();
  }

  disconnect() {
    if (this.activeColumn) pointers.set(this.element.id, this.pointer);
    this.hide();
    document.removeEventListener("pointermove", this.#hideIfOutside);
    this.tooltip.remove();
  }

  // Opens the months of the year chosen. A finger held down or moved along the
  // chart shows figures and makes no click.
  open(event) {
    if (event.target.closest("[role=slider]")) return;

    const path = this.#columnAt(event)?.dataset.monthsPath;
    if (!path) return;

    this.hide();
    window.Turbo.visit(path, { frame: "modal" });
  }

  show(event) {
    this.pointer = { clientX: event.clientX, clientY: event.clientY };
    const column = this.#columnAt(event);
    if (!column) return this.hide();

    if (column !== this.activeColumn) {
      this.#activate(column);
      this.tooltip.replaceChildren(
        column.querySelector("template").content.cloneNode(true),
      );
    }
    this.#place(event);
  }

  hide() {
    this.#activate(null);
    this.tooltip.style.display = "none";
  }

  #columnAt(event) {
    const plot = this.plotTarget.getBoundingClientRect();
    const position = (event.clientX - plot.left) / plot.width;
    return this.columnTargets[Math.floor(position * this.columnTargets.length)];
  }

  #resume() {
    const pointer = pointers.get(this.element.id);
    pointers.delete(this.element.id);
    if (!pointer) return;

    const under = document.elementFromPoint(pointer.clientX, pointer.clientY);
    if (!this.plotTarget.contains(under)) return;

    this.show(pointer);
    document.addEventListener("pointermove", this.#hideIfOutside, {
      once: true,
    });
  }

  // A plot drawn under a still pointer was never entered, so if the next move
  // is already off it, it hears of no leave.
  #hideIfOutside = (event) => {
    if (!this.plotTarget.contains(event.target)) this.hide();
  };

  #activate(column) {
    this.activeColumn?.removeAttribute("data-active");
    column?.setAttribute("data-active", "");
    this.activeColumn = column;
  }

  // Beside the pointer, on the side with room, and within the chart.
  #place(event) {
    this.tooltip.style.display = "block";
    const chart = this.element.getBoundingClientRect();
    const { offsetWidth, offsetHeight } = this.tooltip;
    const x = event.clientX - chart.left;
    const y = event.clientY - chart.top;
    const fitsRight = x + POINTER_GAP_PX + offsetWidth <= chart.width;
    const left = fitsRight
      ? x + POINTER_GAP_PX
      : x - POINTER_GAP_PX - offsetWidth;
    const lowest = Math.max(chart.height - offsetHeight, 0);

    this.tooltip.style.left = `${Math.max(left, 0)}px`;
    this.tooltip.style.top = `${Math.min(Math.max(y - offsetHeight / 2, 0), lowest)}px`;
  }
}
