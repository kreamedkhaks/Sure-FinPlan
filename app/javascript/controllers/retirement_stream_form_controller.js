import { Controller } from "@hotwired/stimulus";

// Shows only the fields the chosen type of line uses. The others are disabled
// too, so a value the browser would refuse cannot block the form from a field
// nobody can see.
export default class extends Controller {
  static targets = [
    "kind",
    "recurring",
    "oneOff",
    "everyYears",
    "endYear",
    "indexed",
    "growth",
  ];

  connect() {
    this.update();
  }

  update() {
    const oneOff = this.kindTarget.value.startsWith("one_off");

    this.#show(this.recurringTarget, !oneOff);
    this.#show(this.oneOffTarget, oneOff);
    this.#show(this.endYearTarget, !oneOff || this.everyYearsTarget.value);
    this.#show(this.growthTarget, this.indexedTarget.checked);
  }

  #show(section, shown) {
    section.hidden = !shown;
    for (const field of section.querySelectorAll("input, select")) {
      field.disabled = !shown;
    }
  }
}
