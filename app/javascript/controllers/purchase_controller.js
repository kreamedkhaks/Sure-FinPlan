import { Controller } from "@hotwired/stimulus";

// What a purchase comes to while it is entered: a summary of its settings, each
// opened in the summary's place. The server works out what is saved.
export default class extends Controller {
  static targets = [
    "heading",
    "menu",
    "navigation",
    "step",
    "position",
    "next",
    "previous",
  ];
  static values = { currency: String, birth: Number, words: Object };

  connect() {
    const language = document.documentElement.lang || "en";
    this.format = new Intl.NumberFormat(language, {
      style: "currency",
      currency: this.currencyValue,
      trailingZeroDisplay: "stripIfInteger",
    });
    this.plain = new Intl.NumberFormat("en", { maximumFractionDigits: 2 });
    this.monthFormat = new Intl.DateTimeFormat(language, {
      month: "short",
      year: "numeric",
    });
    this.update();
  }

  field(key) {
    return this.element.elements.namedItem(`purchase[${key}]`);
  }
  value(key) {
    return this.field(key)?.value ?? "";
  }
  number(key) {
    return this.amount(this.field(key));
  }
  // Amounts have their digits grouped while they are shown.
  amount(input) {
    return Number(input?.value.replace(/[,\s]/g, "")) || 0;
  }
  // The event stays on the field, where it groups the digits again.
  put(input, value) {
    if (!input || input.value === String(value)) return;
    input.value = value;
    input.dispatchEvent(new Event("change"));
  }
  set(key, value) {
    this.put(this.field(key), value);
  }
  toggle(key) {
    return this.element.querySelector(`[data-switch="${key}"]`);
  }
  menu() {
    this.show(-1);
  }
  open(event) {
    this.show(
      this.stepTargets.findIndex(
        (step) => step.dataset.key === event.currentTarget.dataset.section,
      ),
    );
  }
  previous() {
    this.show(this.index - 1);
  }
  next() {
    this.show(this.index + 1);
  }
  show(index) {
    const steps = this.stepTargets;
    const back = this.index;
    this.index = index;
    this.menuTarget.hidden = index >= 0;
    this.navigationTarget.hidden = index < 0;
    steps.forEach((step, i) => {
      step.hidden = index !== i;
    });
    this.previousTarget.disabled = index === 0;
    this.nextTarget.disabled = index === steps.length - 1;
    this.positionTarget.textContent = this.wordsValue.position
      .replace("{page}", index + 1)
      .replace("{count}", steps.length);
    if (index < 0) {
      this.menuTarget.querySelectorAll("button")[back]?.focus();
    } else {
      this.headingTarget.textContent = steps[index].dataset.label;
      this.headingTarget.focus({ preventScroll: true });
    }
    this.element.parentElement.scrollTop = 0;
  }
  date(event) {
    const key = event.currentTarget.closest("[data-date]").dataset.date;
    this.set(key, event.currentTarget.dataset.month);
    this.update();
  }
  update(event) {
    const source = event?.target;
    const mode = source?.dataset.switch;
    const financed = this.toggle("financed");
    if (mode === "borrow") financed.value = source.checked ? "credit" : "cash";
    this.toggle("borrow").checked = financed.value === "credit";
    const growth = this.number("growth");
    for (const block of this.element.querySelectorAll("[data-bound]")) {
      const key = block.dataset.bound;
      block.hidden =
        !this.value(key) && (key === "maximum" ? growth <= 0 : growth >= 0);
    }
    if (source === this.field("usage") && source.value === "rental")
      this.toggle("rent").checked = true;
    const price = this.number("price");
    const down = this.element.elements.namedItem("down");
    if (source === down) {
      this.set("loan", Math.max(0, price - this.amount(down)).toFixed(2));
    } else if (
      financed.value === "credit" &&
      (["borrow", "financed"].includes(mode) || source === this.field("price"))
    ) {
      // Most of the price, until the loan is set to something else.
      const loan = this.number("loan");
      if (!loan || loan === this.suggested) {
        this.suggested = Number((price * 0.8).toFixed(2));
        this.set("loan", this.suggested);
      }
    }
    const loan = financed.value === "credit" ? this.number("loan") : 0;
    if (source !== down) this.put(down, Number((price - loan).toFixed(2)));
    const selling = this.toggle("selling");
    const repeat = this.toggle("repeat");
    if (mode === "selling" && selling.value === "never") repeat.checked = false;
    if (repeat.checked) selling.value = "date";
    if (repeat.checked && !this.value("repeat_gap")) this.set("repeat_gap", 0);
    const flags = {
      financed: financed.value === "credit",
      selling: selling.value === "date",
      repeat: repeat.checked,
      rental: this.toggle("rent")?.checked,
    };
    for (const block of this.element.querySelectorAll("[data-visible]")) {
      block.hidden = !flags[block.dataset.visible];
    }
    const buy = this.value("buy_on");
    if (
      selling.value === "date" &&
      !this.value("sell_on") &&
      buy &&
      source !== this.field("sell_on")
    ) {
      this.set(
        "sell_on",
        `${Number(buy.slice(0, 4)) + this.number("term")}${buy.slice(4)}`,
      );
    }
    for (const block of this.element.querySelectorAll("[data-date]")) {
      this.updateDate(block, event);
    }
    this.checkDates(flags.selling);
    this.field("market_value").placeholder = this.plain.format(price);
    this.field("assessed_value").placeholder = this.plain.format(
      this.number("market_value") || price,
    );
    this.preview(price, loan, flags);
  }
  // A month's fields, its slider and its age say the same, whichever is used.
  updateDate(block, event) {
    const key = block.dataset.date;
    const source = event?.target;
    const slider = block.querySelector("[data-year]");
    const unit = block.contains(source) && source.dataset.unit;
    let [year, month] = this.value(key).split("-");
    if (source === slider) year = slider.value;
    if (unit === "month") month = source.value.padStart(2, "0");
    if (["year", "age"].includes(unit) && source.value) {
      const entered =
        Number(source.value) + (unit === "age" ? this.birthValue : 0);
      if (entered >= Number(slider.min) && entered <= 9999) year = entered;
    }
    if (year) this.set(key, `${year}-${month || "01"}`);

    const shown = {
      month: Number(month) || 1,
      year: year || "",
      age: year && this.birthValue ? year - this.birthValue : "",
    };
    for (const input of block.querySelectorAll("[data-unit]")) {
      if (input.dataset.unit === "age") input.disabled = !this.birthValue;
      // A year being typed is left alone until it is done.
      if (source !== input || event.type === "change")
        input.value = shown[input.dataset.unit];
    }
    slider.value = year || slider.min;
    slider.style.setProperty(
      "--slider-fill",
      `${(100 * (slider.value - slider.min)) / (slider.max - slider.min)}%`,
    );
  }
  checkDates(selling) {
    const now = new Date();
    const thisMonth = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, "0")}`;
    const buy = this.value("buy_on");
    const saved = this.field("buy_on").closest("[data-date]").dataset.saved;
    this.refuse("buy_on", buy <= thisMonth && buy !== saved, "future");
    this.refuse("sell_on", selling && this.value("sell_on") <= buy, "after");
  }
  refuse(key, refused, word) {
    this.element
      .querySelector(`#${key}_month`)
      .setCustomValidity(refused ? this.wordsValue[word] : "");
  }
  preview(price, loan, flags) {
    const money = (amount) => this.format.format(amount);
    const n = (key) => this.number(key);
    const words = this.wordsValue;
    const rate = n("apr") / 1200;
    const term = n("term") * 12;
    const factor = (months) =>
      rate ? -Math.expm1(-months * Math.log1p(rate)) / rate : months;
    const override = loan && this.value("monthly_payment");
    const payment = override
      ? Math.min(n("monthly_payment"), loan * (1 + rate))
      : loan && term
        ? loan / factor(term)
        : 0;
    const duration = !override
      ? term
      : payment <= loan * rate
        ? Number.POSITIVE_INFINITY
        : Math.ceil(
            rate
              ? -Math.log1p((-loan * rate) / payment) / Math.log1p(rate) - 1e-8
              : loan / payment,
          );
    const outstanding = (months) => {
      if (months >= duration) return 0;
      if (!override) return payment * factor(term - months);
      return (loan - payment * factor(months)) * (1 + rate) ** months;
    };
    const interest =
      duration <= 600
        ? payment * (duration - 1) +
          outstanding(duration - 1) * (1 + rate) -
          loan
        : 0;
    const initial = this.value("market_value") ? n("market_value") : price;
    const value = (years) =>
      Math.max(
        n("minimum"),
        Math.min(
          this.value("maximum") ? n("maximum") : Number.POSITIVE_INFINITY,
          initial * (1 + n("growth") / 100) ** years,
        ),
      );
    const month = (key) => {
      const [y, m] = this.value(key).split("-").map(Number);
      return y * 12 + m;
    };
    const elapsed = Math.max(0, month("sell_on") - month("buy_on")) || 0;
    const proceeds =
      value(elapsed / 12) * (1 - n("broker_fee") / 100) -
      n("selling_cost") -
      outstanding(elapsed);
    const taxes =
      ((this.value("assessed_value") ? n("assessed_value") : initial) *
        n("property_tax")) /
      100;
    const costs =
      n("annual_cost") +
      12 * n("monthly_dues") +
      (initial * (n("maintenance") + n("insurance") + n("improvement"))) / 100;
    const figures = {
      upfront: money(price - loan + n("closing_cost")),
      payment: money(payment),
      equity: money(initial - loan),
      forecast: words.forecast.replace("{value}", money(value(10))),
      payoff:
        duration <= 600
          ? words.interest
              .replace("{months}", duration)
              .replace("{value}", money(Math.max(0, interest)))
          : words.insufficient,
      proceeds: words.proceeds.replace("{value}", money(proceeds)),
    };
    this.field("monthly_payment").placeholder = this.plain.format(payment);
    figures.taxes = money(taxes) + words.year;
    figures.costs = money(costs) + words.year;
    const change =
      n("growth") < 0
        ? words.falls
        : n("growth") > 0
          ? words.rises
          : words.flat;
    const summaries = {
      purchase: price
        ? `${this.monthName("buy_on")} \u00b7 ${money(price)}`
        : words.unpriced,
      financing: !flags.financed
        ? words.cash
        : words.finance
            .replace("{apr}", n("apr"))
            .replace("{value}", money(payment)),
      usage: [
        this.field("usage")?.selectedOptions[0]?.text,
        flags.rental && n("monthly_rent")
          ? money(n("monthly_rent")) + words.month
          : "",
      ]
        .filter(Boolean)
        .join(" · "),
      change: change.replace("{rate}", Math.abs(n("growth"))),
      taxes: words.tax.replace("{rate}", n("property_tax")),
      expenses:
        n("improvement") || n("monthly_dues") || n("annual_cost")
          ? figures.costs
          : words.costs
              .replace("{insurance}", n("insurance"))
              .replace("{maintenance}", n("maintenance")),
      sale: flags.selling
        ? `${this.monthName("sell_on")} \u00b7 ${figures.proceeds}`
        : words.keep,
      recurrence: flags.repeat
        ? words.gap.replace("{years}", n("repeat_gap"))
        : words.once,
      more:
        !n("closing_cost") && !n("annual_cost")
          ? words.more
          : [
              n("closing_cost") &&
                words.closing.replace("{value}", money(n("closing_cost"))),
              n("annual_cost") && money(n("annual_cost")) + words.year,
            ]
              .filter(Boolean)
              .join(" · "),
    };
    for (const el of this.element.querySelectorAll("[data-summary]"))
      el.textContent = summaries[el.dataset.summary];
    for (const el of this.element.querySelectorAll("[data-figure]"))
      el.textContent = figures[el.dataset.figure];
  }
  monthName(key) {
    const [year, month] = this.value(key).split("-").map(Number);
    return year ? this.monthFormat.format(new Date(year, month - 1)) : "";
  }
  check(event) {
    // Typing in the field again takes this back.
    if (!this.number("price"))
      this.field("price").setCustomValidity(this.wordsValue.price);
    for (const input of this.element.querySelectorAll("[data-blank]")) {
      if (!input.value.trim()) this.put(input, input.dataset.blank);
    }
    if (!this.toggle("rent")?.checked) this.set("monthly_rent", "");
    if (this.toggle("financed").value === "cash") {
      this.set("loan", 0);
      this.set("monthly_payment", "");
    }
    if (this.toggle("selling").value === "never") {
      this.set("sell_on", "");
      this.set("selling_cost", 0);
      this.set("broker_fee", 0);
    }
    if (!this.toggle("repeat").checked) {
      this.set("repeat_gap", "");
      this.set("repeat_until", "");
      this.set("repeat_scale", 0);
    }
    const invalid = this.element.querySelector("input:invalid, select:invalid");
    if (!invalid) return;

    event.preventDefault();
    const step = this.stepTargets.findIndex((one) => one.contains(invalid));
    if (step >= 0) this.show(step);
    invalid.reportValidity();
  }
}
