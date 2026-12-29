import { Controller } from "@hotwired/stimulus";

// Walks through the steps of setting up a plan. One form throughout: a step is
// left only once its own fields are complete, and the last two show the plan
// as it stands.
export default class extends Controller {
  static targets = [
    "step",
    "indicator",
    "back",
    "next",
    "create",
    "incomes",
    "income",
    "incomeTemplate",
    "addIncome",
    "noIncome",
    "incomeMissing",
    "previewArea",
    "previewButton",
  ];

  static values = { index: Number };

  connect() {
    this.toggleIncome();
  }

  indexValueChanged() {
    const last = this.stepTargets.length - 1;

    this.stepTargets.forEach((step, index) => {
      step.hidden = index !== this.indexValue;
    });
    this.indicatorTargets.forEach((indicator, index) => {
      if (index === this.indexValue) {
        indicator.setAttribute("aria-current", "step");
      } else {
        indicator.removeAttribute("aria-current");
      }
    });
    this.backTarget.hidden = this.indexValue === 0;
    this.nextTarget.hidden = this.indexValue === last;
    this.createTarget.hidden = this.indexValue !== last;
    this.previewAreaTarget.hidden = this.indexValue < last - 1;
    this.preview();
  }

  next() {
    if (!this.#complete()) return;

    this.indexValue += 1;
    this.stepTargets[this.indexValue].querySelector("input:not([type=hidden]), select")?.focus();
  }

  back() {
    this.indexValue -= 1;
  }

  // Enter moves on a step rather than creating a plan half filled in.
  enter(event) {
    if (event.target.matches("button, a, summary") || this.indexValue === this.stepTargets.length - 1) return;

    event.preventDefault();
    this.next();
  }

  addIncome() {
    const position = Date.now();
    this.incomesTarget.insertAdjacentHTML("beforeend", this.incomeTemplateTarget.innerHTML.replaceAll("NEW_INCOME", position));
    this.incomeMissingTarget.hidden = true;
    this.incomeTargets.at(-1).querySelector("select").focus();
  }

  removeIncome(event) {
    event.target.closest("[data-plan-setup-target=income]").remove();
  }

  // With no income to enter, what is on the cards is neither asked for nor sent.
  toggleIncome() {
    const none = this.noIncomeTarget.checked;

    this.incomesTarget.hidden = none;
    this.addIncomeTarget.hidden = none;
    for (const income of this.incomeTargets) {
      income.disabled = none;
    }
    this.incomeMissingTarget.hidden = true;
  }

  preview() {
    if (this.previewAreaTarget.hidden) return;

    this.element.requestSubmit(this.previewButtonTarget);
  }

  #complete() {
    const step = this.stepTargets[this.indexValue];
    for (const field of step.querySelectorAll("input, select")) {
      if (field.checkValidity()) continue;

      // A field in a closed disclosure cannot show what is wrong with it.
      const disclosure = field.closest("details");
      if (disclosure) disclosure.open = true;
      field.reportValidity();
      return false;
    }

    if (step.contains(this.noIncomeTarget) && !this.noIncomeTarget.checked && this.incomeTargets.length === 0) {
      this.incomeMissingTarget.hidden = false;
      return false;
    }
    return true;
  }
}
