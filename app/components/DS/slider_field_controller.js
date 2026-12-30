import { Controller } from "@hotwired/stimulus";

// Keeps a slider, the box beside it and the field that is submitted on one
// number. Nothing typed is refused with a message: what is not part of a
// number is dropped, and a number out of range is brought into it.
export default class extends Controller {
  static targets = ["box", "field", "range", "ticks"];
  static values = {
    unit: String,
    currency: String,
    locale: String,
    estimate: String,
    limit: Number,
  };

  connect() {
    this.redraw();
  }

  // A page refreshed in place keeps the controller, but has lost the text it
  // wrote.
  redraw() {
    this.scale = Number(this.rangeTarget.max);
    this.#showTicks();
    this.#showBox();
    this.#showRange();
  }

  slide() {
    this.#set(this.rangeTarget.value);
    this.#showBox();
    this.#paint();
  }

  // The slider follows as a number is typed; the box itself is left alone.
  type() {
    const number = this.#read(this.boxTarget.value);
    if (number === null || number < Number(this.rangeTarget.min)) return;

    this.#set(Math.min(number, this.limitValue));
    this.#showRange();
  }

  settle() {
    const number = this.#read(this.boxTarget.value);
    if (number !== null) {
      this.#set(
        Math.min(
          Math.max(number, Number(this.rangeTarget.min)),
          this.limitValue,
        ),
      );
    } else if (this.hasEstimateValue && this.estimateValue !== "") {
      this.#set("");
    }
    this.#showBox();
    this.#showRange();
  }

  // The field or its estimate was given a number from outside, which sends a
  // `change` event to the field to say so. A number being typed is left alone.
  restore() {
    if (document.activeElement === this.boxTarget) this.#showPlaceholder();
    else this.#showBox();
    this.#showRange();
  }

  #set(value) {
    const next = String(value);
    if (this.fieldTarget.value === next) return;

    this.fieldTarget.value = next;
    this.fieldTarget.dispatchEvent(new Event("input", { bubbles: true }));
  }

  #showBox() {
    const { value } = this.fieldTarget;
    this.boxTarget.value = value === "" ? "" : this.#format(Number(value));
    this.#showPlaceholder();
  }

  #showPlaceholder() {
    this.boxTarget.placeholder =
      this.estimateValue === "" ? "" : this.#format(Number(this.estimateValue));
  }

  #showRange() {
    const number = Number(
      this.fieldTarget.value || this.estimateValue || this.rangeTarget.min,
    );
    if (number > Number(this.rangeTarget.max)) this.#grow(number);
    this.rangeTarget.value = number;
    this.rangeTarget.setAttribute("aria-valuetext", this.#format(number));
    this.#paint();
  }

  // In whole multiples of the scale, so that the numbers under it stay round.
  #grow(number) {
    const max = Math.ceil(number / this.scale) * this.scale;
    const min = Number(this.rangeTarget.min);
    const ticks = [...this.ticksTarget.children];
    this.rangeTarget.max = max;
    ticks.forEach((tick, index) => {
      tick.dataset.value = min + ((max - min) * index) / (ticks.length - 1);
    });
    this.#showTicks();
  }

  #showTicks() {
    for (const tick of this.ticksTarget.children) {
      tick.textContent = this.#format(Number(tick.dataset.value), true);
    }
  }

  #paint() {
    const { min, max, value } = this.rangeTarget;
    const share = max === min ? 0 : ((value - min) / (max - min)) * 100;
    this.rangeTarget.style.setProperty("--slider-fill", `${share}%`);
  }

  // Digits and the locale's decimal mark, with a leading minus where the scale
  // goes below zero; letters, other signs and grouping go.
  #read(text) {
    const mark = new Intl.NumberFormat(this.localeValue)
      .formatToParts(1.5)
      .find((part) => part.type === "decimal").value;
    const plain = [...text]
      .filter((character) => /\d/.test(character) || character === mark)
      .join("")
      .replace(mark, ".");
    const number = Number.parseFloat(plain);
    if (!Number.isFinite(number)) return null;

    const negative =
      Number(this.rangeTarget.min) < 0 && /^\s*[-\u2212]/.test(text);
    return negative ? -number : number;
  }

  #format(number, short = false) {
    const options = { maximumFractionDigits: 2 };
    if (short) {
      Object.assign(options, {
        notation: "compact",
        maximumFractionDigits: 1,
      });
    }
    if (this.unitValue === "money" && !short) {
      Object.assign(options, {
        style: "currency",
        currency: this.currencyValue,
        minimumFractionDigits: 0,
        currencyDisplay: "narrowSymbol",
      });
    }
    if (this.unitValue === "percent") {
      return new Intl.NumberFormat(this.localeValue, {
        style: "percent",
        maximumFractionDigits: short ? 1 : 2,
      }).format(number / 100);
    }
    if (this.unitValue === "number") options.useGrouping = false;
    return new Intl.NumberFormat(this.localeValue, options).format(number);
  }
}
