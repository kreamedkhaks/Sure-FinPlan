import { Controller } from "@hotwired/stimulus";

// One cost of a home, entered as a percent of its value a year or as an amount
// a month. Switching between the two converts what was typed, and switching
// back with nothing typed since restores it to the digit.
export default class extends Controller {
  static targets = ["amount", "unit", "segment", "hint"];
  static values = {
    home: Number,
    currency: String,
    locale: String,
    percentHint: String,
    moneyHint: String,
    percentLimit: Number,
    moneyLimit: Number,
  };

  switch({ currentTarget }) {
    const unit = currentTarget.dataset.unit;
    if (unit === this.unitTarget.value) return;

    const typed = this.amountTarget.value;
    const converted = this.before?.unit === unit ? this.before.amount : this.#convertedTo(unit);
    this.before = { unit: this.unitTarget.value, amount: typed };

    this.unitTarget.value = unit;
    this.amountTarget.value = converted;
    this.show();
    this.dispatch("switched");
  }

  // The unit was changed, here or by undoing a change.
  show() {
    const unit = this.unitTarget.value;
    const percent = unit === "percent";
    const { dataset } = this.amountTarget.closest("[data-controller~='number-step']");
    dataset.numberStepMaxValue = percent ? this.percentLimitValue : this.moneyLimitValue;
    dataset.numberStepStepValue = percent ? 0.1 : 10;
    for (const segment of this.segmentTargets) {
      const active = segment.dataset.unit === unit;
      segment.classList.toggle("segmented-control__segment--active", active);
      segment.setAttribute("aria-pressed", active.toString());
    }
    this.#describe();
  }

  typed() {
    this.before = null;
    this.#describe();
  }

  #convertedTo(unit) {
    const amount = Number.parseFloat(this.amountTarget.value);
    if (Number.isNaN(amount)) return "";

    const converted = unit === "percent" ? this.#percentOf(amount) : this.#monthOf(amount);
    return String(Math.round(converted * 100) / 100);
  }

  #percentOf(month) {
    return ((month * 12) / this.homeValue) * 100;
  }

  #monthOf(percent) {
    return (this.homeValue * percent) / 100 / 12;
  }

  // The same cost in the other unit.
  #describe() {
    const amount = Number.parseFloat(this.amountTarget.value);
    if (!(amount > 0)) {
      this.hintTarget.textContent = "";
    } else if (this.unitTarget.value === "percent") {
      const money = new Intl.NumberFormat(this.localeValue, { style: "currency", currency: this.currencyValue, maximumFractionDigits: 0 });
      this.hintTarget.textContent = this.percentHintValue.replace("AMOUNT", money.format(this.#monthOf(amount)));
    } else {
      const percent = new Intl.NumberFormat(this.localeValue, { maximumFractionDigits: 2 });
      this.hintTarget.textContent = this.moneyHintValue.replace("RATE", `${percent.format(this.#percentOf(amount))}%`);
    }
  }
}
