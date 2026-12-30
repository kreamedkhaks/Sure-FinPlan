import { Controller } from "@hotwired/stimulus";

// Shows only the fields the chosen type of line uses. The others are disabled
// too, so a value the browser would refuse cannot block the form from a field
// nobody can see.
export default class extends Controller {
  static targets = [
    "kind",
    "income",
    "incomeType",
    "taxed",
    "work",
    "recurring",
    "oneOff",
    "everyYears",
    "startAnchor",
    "startYear",
    "startLink",
    "endYear",
    "endAnchor",
    "endYearField",
    "endLink",
    "indexed",
    "growth",
    "month",
  ];

  // Where each type of income usually starts and ends. Only a new line has
  // them: changing the type of a saved one leaves its years alone.
  static values = { spans: Object, work: Array };

  connect() {
    this.update();
  }

  place() {
    const span = this.spansValue[this.incomeTypeTarget.value];
    if (span) {
      this.startAnchorTarget.value = span.start;
      this.endAnchorTarget.value = span.end;
    }
    this.update();
  }

  update() {
    const kind = this.kindTarget.value;
    for (const section of this.incomeTargets) {
      this.#show(section, kind === "income");
    }
    const work =
      kind === "income" && this.workValue.includes(this.incomeTypeTarget.value);
    for (const section of this.workTargets) this.#show(section, work);
    for (const section of this.taxedTargets) {
      this.#show(section, kind === "income" || kind === "one_off_income");
    }

    const oneOff = kind.startsWith("one_off");

    this.#show(this.recurringTarget, !oneOff);
    this.#show(this.oneOffTarget, oneOff);
    this.#show(this.startYearTarget, !this.startAnchorTarget.value);
    this.#show(this.startLinkTarget, this.startAnchorTarget.value);

    const ends = !oneOff || this.everyYearsTarget.value;
    this.#show(this.endYearTarget, ends);
    if (ends) {
      this.#show(this.endYearFieldTarget, !this.endAnchorTarget.value);
      this.#show(this.endLinkTarget, this.endAnchorTarget.value);
    }
    this.#show(this.growthTarget, this.indexedTarget.checked);

    // A month is of a year, so without one there is nothing to choose.
    for (const month of this.monthTargets) {
      const year = document.getElementById(month.dataset.year);
      this.#show(month, !year.disabled && year.value !== "");
    }
  }

  #show(section, shown) {
    section.hidden = !shown;
    for (const field of section.querySelectorAll("input, select")) {
      field.disabled = !shown;
    }
  }
}
