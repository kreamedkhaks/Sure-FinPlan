import { Controller } from "@hotwired/stimulus";

// Shows only what the chosen type of income is asked for. Fields out of view
// are disabled, so they are neither required nor sent.
export default class extends Controller {
  static targets = ["type", "title", "recurring", "work", "benefit", "oneTime"];
  static values = { work: Array, benefits: Array };

  connect() {
    this.update();
  }

  update() {
    const type = this.typeTarget.value;
    const oneTime = type === "one_time";

    this.titleTarget.textContent = this.typeTarget.selectedOptions[0].text;
    this.#show(this.recurringTargets, !oneTime);
    this.#show(this.workTargets, this.workValue.includes(type));
    this.#show(this.benefitTargets, this.benefitsValue.includes(type));
    this.#show(this.oneTimeTargets, oneTime);
  }

  #show(sections, shown) {
    for (const section of sections) {
      section.hidden = !shown;
      for (const field of section.querySelectorAll("input, select")) {
        field.disabled = !shown;
      }
    }
  }
}
