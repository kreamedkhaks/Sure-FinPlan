import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = [
    "title",
    "actions",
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
    this.format = new Intl.NumberFormat(document.documentElement.lang || "en", {
      style: "currency",
      currency: this.currencyValue,
      maximumFractionDigits: 2,
    });
    this.summaryFormat = new Intl.NumberFormat(
      document.documentElement.lang || "en",
      {
        style: "currency",
        currency: this.currencyValue,
        minimumFractionDigits: 0,
        maximumFractionDigits: 2,
      },
    );
    this.element.noValidate = true;
    this.update();
    if (!this.value("name")) this.rename();
  }
  leaveActions(event) {
    if (!this.actionsTarget.contains(event.relatedTarget))
      this.actionsTarget.open = false;
  }
  rename() {
    this.actionsTarget.open = false;
    this.titleTarget.hidden = true;
    const input = this.field("name");
    input.hidden = false;
    input.focus();
    input.select();
  }
  finishRename() {
    const input = this.field("name");
    const title = this.titleTarget.querySelector("span");
    input.value = input.value.trim() || title.textContent.trim();
    title.textContent = input.value;
    this.titleTarget.hidden = false;
    input.hidden = true;
  }
  optional(event) {
    const input = this.field(event.target.dataset.optional);
    input.hidden = event.target.value === "auto";
    input.required = !input.hidden;
    if (input.hidden) input.value = "";
    else input.focus();
  }
  direction(event) {
    const multiplier = { appreciate: 1, depreciate: -1, flat: 0 }[
      event.target.value
    ];
    this.set("growth", multiplier * (Math.abs(this.number("growth")) || 1));
    this.update();
  }

  field(key) {
    return this.element.elements.namedItem(`purchase[${key}]`);
  }
  value(key) {
    return this.field(key)?.value ?? "";
  }
  number(key) {
    return Number(this.value(key)) || 0;
  }
  set(key, value) {
    const input = this.field(key);
    if (!input || input.value === String(value)) return;
    input.value = value;
    if (input.type === "hidden") input.dispatchEvent(new Event("change"));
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
    this.actionsTarget.open = false;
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
      steps[index].scrollTop = 0;
      this.headingTarget.focus({ preventScroll: true });
    }
  }
  month(event) {
    const button = event.currentTarget;
    const key = button.closest("[data-date]").dataset.date;
    const year = this.value(key).slice(0, 4);
    this.set(key, `${year}-${button.dataset.number.padStart(2, "0")}`);
    this.update();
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
        this.field(key).hidden &&
        (key === "maximum" ? growth <= 0 : growth >= 0);
    }
    this.element.elements.namedItem("direction").value =
      growth === 0 ? "flat" : growth > 0 ? "appreciate" : "depreciate";
    if (source === this.field("usage") && source.value === "rental")
      this.toggle("rent").checked = true;
    const price = this.number("price");
    const down = this.element.elements.namedItem("down");
    if (source === down) {
      this.set("loan", Math.max(0, price - Number(down.value)).toFixed(2));
    } else if (
      ["borrow", "financed"].includes(mode) &&
      financed.value === "credit" &&
      !this.number("loan")
    ) {
      this.set("loan", (price * 0.8).toFixed(2));
    }
    const loan = financed.value === "credit" ? this.number("loan") : 0;
    if (source !== down) down.value = (price - loan).toFixed(2);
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
      const key = block.dataset.date;
      const slider = block.querySelector("[data-year]");
      if (source === slider)
        this.set(key, `${slider.value}-${this.value(key).slice(5) || "01"}`);
      const unit = source?.dataset.unit;
      if (unit && block.contains(source) && source.value) {
        const selected =
          Number(source.value) + (unit === "age" ? this.birthValue : 0);
        if (selected >= Number(slider.min) && selected <= 9999)
          this.set(key, `${selected}-${this.value(key).slice(5) || "01"}`);
      }
      const year = Number(this.value(key).slice(0, 4));
      for (const input of block.querySelectorAll("[data-unit]")) {
        const age = input.dataset.unit === "age";
        input.disabled = age && !this.birthValue;
        if (source !== input || event.type === "change")
          input.value = year ? year - (age ? this.birthValue : 0) : "";
      }
      for (const button of block.querySelectorAll("[data-number]")) {
        button.setAttribute(
          "aria-pressed",
          String(
            Number(button.dataset.number) === Number(this.value(key).slice(5)),
          ),
        );
      }
      slider.value = year || slider.min;
      slider.style.setProperty(
        "--slider-fill",
        `${(100 * (slider.value - slider.min)) / (slider.max - slider.min)}%`,
      );
      block.querySelector("output").textContent =
        year && this.birthValue
          ? this.wordsValue.age.replace("{age}", year - this.birthValue)
          : "";
    }
    if (price)
      this.element.querySelector("#purchase_price").setCustomValidity("");
    this.field("market_value").placeholder = this.format.format(price);
    this.preview(price, loan, flags);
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
    this.field("monthly_payment").placeholder = figures.payment;
    figures.taxes = money(taxes) + words.year;
    figures.costs = money(costs) + words.year;
    const full = this.summaryFormat;
    const change =
      n("growth") < 0
        ? words.falls
        : n("growth") > 0
          ? words.rises
          : words.flat;
    const summaries = {
      purchase: words.bought.replace("{value}", full.format(price)),
      financing:
        !flags.financed && price
          ? words.cash
          : words.finance
              .replace("{apr}", flags.financed ? n("apr") : 0)
              .replace("{value}", full.format(payment)),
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
        ? `${this.value("sell_on")} \u00b7 ${figures.proceeds}`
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
  check(event) {
    if (!this.number("price")) {
      event.preventDefault();
      this.show(0);
      const input = this.element.querySelector("#purchase_price");
      input.setCustomValidity(this.wordsValue.price);
      input.reportValidity();
      input.addEventListener("input", () => input.setCustomValidity(""), {
        once: true,
      });
      return;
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
    this.field("sell_on").required = this.toggle("selling").value === "date";
    const invalid = this.element.querySelector("input:invalid");
    if (invalid) {
      event.preventDefault();
      this.show(this.stepTargets.findIndex((step) => step.contains(invalid)));
      if (invalid === this.field("name")) this.rename();
      invalid.reportValidity();
    }
  }
}
