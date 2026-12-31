import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = [
    "switch",
    "simple",
    "editor",
    "chart",
    "stocks",
    "invested",
    "error",
  ];

  connect() {
    this.draw();
  }

  draw() {
    const active = this.switchTarget.checked;
    this.simpleTarget.hidden = active;
    this.editorTarget.hidden = !active;
    if (!active) return;

    const values = {};
    for (const input of this.editorTarget.querySelectorAll(
      "[data-allocation]",
    )) {
      values[input.dataset.allocation] = input.valueAsNumber;
    }
    const number = new Intl.NumberFormat(
      document.documentElement.lang || undefined,
      {
        style: "percent",
        maximumFractionDigits: 2,
      },
    );
    const points = [];
    for (const key of ["start", "middle", "end"]) {
      const age = values[`${key}_age`];
      const stocks = values[`${key}_stocks`];
      const bonds = values[`${key}_bonds`];
      const cash = 100 - stocks - bonds;
      const output = this.editorTarget.querySelector(`[data-cash="${key}"]`);
      output.textContent =
        cash >= -1e-8 ? number.format(Math.max(0, cash) / 100) : "—";
      if (key === "middle" && [age, stocks, bonds].every(Number.isNaN))
        continue;
      points.push({ key, age, stocks, bonds, cash });
    }

    const equity = values.stock_growth + values.dividend;
    const fixed = values.bond_growth + values.yield_rate;
    const valid =
      points.every(
        (p, i) =>
          Number.isInteger(p.age) &&
          p.age >= 0 &&
          p.age <= 120 &&
          (!i || p.age > points[i - 1].age) &&
          p.stocks >= 0 &&
          p.bonds >= 0 &&
          p.cash >= -1e-8,
      ) &&
      equity <= 100 &&
      fixed <= 100 &&
      values.stock_growth >= -99 &&
      values.bond_growth >= -99 &&
      values.dividend >= 0 &&
      values.dividend <= 100 &&
      values.yield_rate >= 0 &&
      values.yield_rate <= 100 &&
      values.cash_rate >= 0 &&
      values.cash_rate <= 100;
    this.errorTarget.hidden = valid;
    this.chartTarget.hidden = !valid;
    if (!valid) return;

    const first = points[0];
    const last = points.at(-1);
    const polygon = (height) => {
      const line = points.map((p) => {
        const x = (p.age - first.age) / (last.age - first.age);
        return `${x * 100}% ${100 - height(p)}%`;
      });
      return `polygon(0 100%, ${line.join(", ")}, 100% 100%)`;
    };
    this.stocksTarget.style.clipPath = polygon((p) => p.stocks);
    this.investedTarget.style.clipPath = polygon((p) => p.stocks + p.bonds);
    for (const p of [first, last]) {
      const rate =
        (p.stocks * equity + p.bonds * fixed + p.cash * values.cash_rate) /
        10000;
      this.chartTarget.querySelector(`[data-age="${p.key}"]`).textContent =
        p.age;
      this.chartTarget.querySelector(`[data-return="${p.key}"]`).textContent =
        number.format(rate);
    }
  }
}
