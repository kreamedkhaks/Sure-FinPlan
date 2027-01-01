import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["groups", "item", "search", "empty", "back"];
  open(event) {
    this.group = event.currentTarget.dataset.group;
    this.filter();
    this.searchTarget.focus();
  }
  reset() {
    this.searchTarget.value = "";
    this.group = null;
    this.filter();
    this.searchTarget.focus();
  }
  filter() {
    const query = this.searchTarget.value.trim().toLowerCase();
    this.groupsTarget.hidden = Boolean(this.group || query);
    this.backTarget.hidden = !this.groupsTarget.hidden;
    for (const item of this.itemTargets) {
      item.hidden = query
        ? !item.dataset.label.toLowerCase().includes(query)
        : this.group
          ? item.dataset.group !== this.group
          : item.dataset.group !== "other" || item !== this.itemTargets.at(-1);
    }
    this.emptyTarget.hidden = this.itemTargets.some((item) => !item.hidden);
  }
}
