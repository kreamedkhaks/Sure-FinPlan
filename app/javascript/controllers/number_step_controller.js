import { Controller } from "@hotwired/stimulus";

const NUMBER = /^-?(\d+\.?\d*|\.\d+)$/;

// A number typed as text, so an amount can have its digits grouped, with arrows
// that change it by a step worth taking: more for a larger amount.
export default class extends Controller {
  static targets = ["input"];

  static values = {
    step: Number,
    min: Number,
    max: Number,
    fine: Boolean,
    grouped: Boolean,
    refused: String,
  };

  connect() {
    this.show();
  }

  up() {
    this.#move(1);
  }

  down() {
    this.#move(-1);
  }

  key(event) {
    const by = { ArrowUp: 1, ArrowDown: -1 }[event.key];
    if (!by) return;

    event.preventDefault();
    this.#move(by);
  }

  // Whoever draws the plan again leaves out what is no number in range.
  check() {
    const text = this.#text;
    const value = Number(text);
    const fits =
      (text === "" && !this.inputTarget.required) ||
      (NUMBER.test(text) &&
        !(this.hasMinValue && value < this.minValue) &&
        !(this.hasMaxValue && value > this.maxValue));
    this.inputTarget.setCustomValidity(fits ? "" : this.refusedValue);
  }

  show() {
    this.check();
    const text = this.#text;
    if (!this.groupedValue || !NUMBER.test(text)) return;

    const [whole, ...rest] = text.split(".");
    this.inputTarget.value = [
      whole.replace(/\B(?=(\d{3})+$)/g, ","),
      ...rest,
    ].join(".");
  }

  // The number itself goes to the server.
  send({ target, formData }) {
    const { form, name } = this.inputTarget;
    if (target === form && formData.has(name)) formData.set(name, this.#text);
  }

  get #text() {
    return this.inputTarget.value.replace(/[,\s]/g, "");
  }

  // To the next multiple of the step, as ordinary arrows do.
  #move(by) {
    if (this.inputTarget.disabled) return;

    const value = Number(this.#text || this.inputTarget.placeholder) || 0;
    const step = this.#stepAt(Math.abs(value));
    const steps = value / step;
    const next =
      by > 0 ? Math.floor(steps + 1e-9) + 1 : Math.ceil(steps - 1e-9) - 1;
    let moved = Number((next * step).toFixed(2));
    if (this.hasMinValue) moved = Math.max(moved, this.minValue);
    if (this.hasMaxValue) moved = Math.min(moved, this.maxValue);

    this.inputTarget.value = String(moved);
    this.show();
    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }));
  }

  #stepAt(size) {
    if (this.hasStepValue) return this.stepValue;
    if (this.fineValue && size < 100) return 1;
    if (size < 1_000) return 10;
    return size < 10_000 ? 100 : 1_000;
  }
}
