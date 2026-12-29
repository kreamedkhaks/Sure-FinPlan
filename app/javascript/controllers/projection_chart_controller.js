import { Controller } from "@hotwired/stimulus";
import { createChartTooltip } from "utils/chart_tooltip";

const POINTER_GAP_PX = 14;

// Shows the figures of the year under the pointer. The chart itself, and each
// year's figures in a <template>, are drawn by the server.
export default class extends Controller {
  static targets = ["plot", "column"];

  connect() {
    this.tooltip = createChartTooltip(this.element);
  }

  disconnect() {
    this.hide();
    this.tooltip.remove();
  }

  show(event) {
    const plot = this.plotTarget.getBoundingClientRect();
    const position = (event.clientX - plot.left) / plot.width;
    const index = Math.floor(position * this.columnTargets.length);
    const column = this.columnTargets[index];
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
