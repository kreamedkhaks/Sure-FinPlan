import { Controller } from "@hotwired/stimulus";

// Shows only the fields a line uses, by what it is and how often it is paid. The
// others are disabled too, so a value the browser would refuse cannot block the
// form from a field nobody can see.
export default class extends Controller {
  static targets = [
    "preset",
    "name",
    "frequency",
    "regular",
    "flexibility",
    "partial",
    "work",
    "every",
    "everyYears",
    "ends",
    "once",
    "span",
    "startAnchor",
    "startLink",
    "endAnchor",
    "endLink",
    "indexed",
    "growth",
    "dated",
    "month",
    "about",
  ];

  // What each preset usually is: only a new line takes that on, as changing what
  // a saved one is leaves its years alone.
  static values = { usual: Object, work: Array };

  connect() {
    this.preset = this.presetTarget.value;
    this.update();
  }

  place() {
    const usual = this.usualValue[this.presetTarget.value];
    if (usual) {
      const { name } = this.nameTarget;
      const before = this.usualValue[this.preset]?.name ?? "";
      if (this.nameTarget.value === before) this.nameTarget.value = usual.name;
      const input = (field) =>
        this.element.elements[name.replace("[name]", `[${field}]`)];
      // A price that was only an estimate goes along with what it was for.
      for (const field of ["amount", "growth_rate_percent"]) {
        const estimate = this.usualValue[this.preset]?.[field];
        if (estimate !== undefined && input(field).value === estimate) {
          input(field).value = "";
        }
      }
      const { name: _, amount, growth_rate_percent: growth, ...when } = usual;
      for (const [field, value] of Object.entries(when)) {
        input(field).value = value;
      }
      if (amount !== undefined && input("amount").value === "") {
        input("amount").value = amount;
        input("growth_rate_percent").value = growth;
      }
    }
    this.preset = this.presetTarget.value;
    this.update();
  }

  update() {
    const frequency = this.frequencyTarget.value;
    const once = frequency === "once";
    const regular = !once && frequency !== "repeats";
    const work = this.workValue.includes(this.presetTarget.value);

    for (const section of this.regularTargets) this.#show(section, regular);
    if (this.hasFlexibilityTarget) {
      this.#show(
        this.partialTarget,
        regular && this.flexibilityTarget.value === "partial",
      );
    }
    for (const section of this.workTargets) {
      this.#show(section, regular && work);
    }
    this.#show(this.everyTarget, frequency === "repeats");
    if (frequency === "repeats") this.everyYearsTarget.value ||= "5";
    this.#show(this.endsTarget, !once);
    for (const text of this.onceTargets) text.hidden = !once;
    for (const text of this.spanTargets) text.hidden = once;

    this.#show(this.startLinkTarget, this.startAnchorTarget.value);
    if (!once) this.#show(this.endLinkTarget, this.endAnchorTarget.value);
    this.#show(this.growthTarget, this.indexedTarget.checked);

    // A year is for what no milestone decides.
    for (const part of this.datedTargets) {
      const anchor = document.getElementById(part.dataset.anchor);
      this.#show(part, !anchor.disabled && anchor.value === "");
    }

    for (const text of this.aboutTargets) {
      text.hidden = text.dataset.preset !== this.presetTarget.value;
    }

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
