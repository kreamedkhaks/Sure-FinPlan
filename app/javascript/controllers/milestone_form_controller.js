import { Controller } from "@hotwired/stimulus";

// Adds and removes a milestone's conditions, and shows only the fields each
// one's subject uses. The others are disabled too: every subject has its own
// `operator` select under one name, and only the shown one may be sent.
export default class extends Controller {
  static targets = ["list", "template", "criterion"];

  connect() {
    this.update();
  }

  add() {
    this.sequence = (this.sequence ?? 0) + 1;
    const html = this.templateTarget.innerHTML.replaceAll(
      "NEW_INDEX",
      Date.now() * 100 + this.sequence,
    );
    this.listTarget.insertAdjacentHTML("beforeend", html);
    this.update();
    this.dispatch("changed");
  }

  // Kept in the form, hidden: a saved condition is deleted by its flag.
  remove(event) {
    const criterion = event.target.closest(
      "[data-milestone-form-target='criterion']",
    );
    criterion.querySelector("[data-field='destroy']").value = "1";
    this.update();
    this.dispatch("changed");
  }

  update() {
    for (const criterion of this.criterionTargets) {
      const gone =
        criterion.querySelector("[data-field='destroy']").value === "1";
      criterion.hidden = gone;
      criterion.toggleAttribute(
        "data-plan-panel-gone",
        gone && criterion.dataset.added === "true",
      );
    }

    const shown = this.criterionTargets.filter(
      (criterion) => !criterion.hidden,
    );

    for (const criterion of this.criterionTargets) {
      const subject = criterion.querySelector("[data-field='subject']").value;
      for (const section of criterion.querySelectorAll("[data-subject]")) {
        this.#show(
          section,
          !criterion.hidden && section.dataset.subject === subject,
        );
      }
    }

    shown.forEach((criterion, index) => {
      this.#show(criterion.querySelector("[data-field='joiner']"), index > 0);
      criterion.querySelector("[data-field='remove']").hidden =
        shown.length === 1;
    });
  }

  #show(section, shown) {
    section.hidden = !shown;
    for (const field of section.querySelectorAll("input, select")) {
      field.disabled = !shown;
    }
  }
}
