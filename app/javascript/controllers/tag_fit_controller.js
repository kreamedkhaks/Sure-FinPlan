import { Controller } from "@hotwired/stimulus";

// ResizeObserver supplies the content width, excluding padding. Reveal the
// pills together so measuring one row never invalidates another row's layout.
// `scrollWidth` is a whole number, so the width is rounded the same way: pills
// that fit exactly stay full.
const rows = new WeakMap();
const observer = new ResizeObserver((entries) => {
  const visible = [];
  for (const { target, contentRect } of entries) {
    if (!contentRect.width) continue;
    const share = Number.parseFloat(target.dataset.tagFitBounds) || 1;
    for (const row of rows.get(target) ?? []) {
      row.showFull(true);
      visible.push({ row, width: Math.round(contentRect.width) * share });
    }
  }

  const overflow = visible.filter(
    ({ row, width }) => row.fullTarget.firstElementChild.scrollWidth > width,
  );
  for (const { row } of overflow) row.showFull(false);
});

// Shows a transaction's tags as full pills when they all fit on one line,
// otherwise the compact letter-badge pill. The available width comes from the
// closest `[data-tag-fit-bounds]` ancestor (its value is the share of that
// width the tags may use), which is sized by the grid/line rather than by the
// tags, so toggling between the two forms can't feed back into the observer.
export default class extends Controller {
  static targets = ["full", "compact"];

  connect() {
    this.bounds =
      this.element.closest("[data-tag-fit-bounds]") ||
      this.element.parentElement;
    if (!rows.has(this.bounds)) rows.set(this.bounds, new Set());
    rows.get(this.bounds).add(this);
    observer.observe(this.bounds);
  }

  disconnect() {
    const group = rows.get(this.bounds);
    group.delete(this);
    if (group.size === 0) {
      observer.unobserve(this.bounds);
      rows.delete(this.bounds);
    }
  }

  showFull(full) {
    this.fullTarget.hidden = !full;
    this.compactTarget.hidden = full;
  }
}
