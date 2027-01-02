import { Controller } from "@hotwired/stimulus";

const LABEL_WIDTH = 110;

// How old everyone is, and the line from today to the end of the plan, placed
// by the user's year of birth.
export default class extends Controller {
  static targets = ["birthDate", "age", "initial", "child", "line", "point"];
  static values = {
    thisYear: Number,
    endAge: Number,
    ageText: String,
    grownText: String,
    grownAge: Number,
  };

  connect() {
    this.draw();
  }

  draw() {
    for (const text of this.ageTargets) {
      const born = Number(
        text.parentElement.querySelector('[data-moment-menu-target="year"]')
          .value,
      );
      const age = Math.max(this.thisYearValue - born, 0);
      text.textContent = born ? this.ageTextValue.replace("AGE", age) : "";
    }

    for (const initial of this.initialTargets) {
      const name = initial.parentElement.querySelector("input[type=text]");
      if (!name) continue;

      const [first] = name.value.trim() || name.placeholder;
      initial.querySelector("span").textContent = first.toUpperCase();
    }

    const born = Number(
      this.birthDateTarget.querySelector('[data-moment-menu-target="year"]')
        .value,
    );
    const age = this.thisYearValue - born;
    this.lineTarget.hidden = !born || age >= this.endAgeValue;
    if (this.lineTarget.hidden) return;

    const placed = [];
    const room = LABEL_WIDTH / this.lineTarget.clientWidth;
    for (const point of this.pointTargets.toReversed()) {
      const at = this.#ageAt(point, born, age);
      const along = (at - age) / (this.endAgeValue - age);
      const first = point.dataset.at === "today";
      const last = at === this.endAgeValue;
      // Not there, behind them, or too close to another for its label to fit.
      point.hidden =
        Number.isNaN(at) ||
        (!first &&
          !last &&
          (along < 0.2 ||
            along > 0.8 ||
            placed.some((other) => Math.abs(other - along) < room)));
      if (point.hidden) continue;

      placed.push(along);
      // On the arc above: half an ellipse, as wide as the line.
      point.style.left = `${along * 100}%`;
      point.style.bottom = `${Math.sqrt(1 - (2 * along - 1) ** 2) * 100}%`;

      const label = point.querySelector("[data-label]");
      label.dataset.side = first ? "start" : last ? "end" : "middle";
      label.querySelector("[data-when]").textContent = born + at;
    }
  }

  // The user's age at a point; NaN for a child there is not.
  #ageAt(point, born, age) {
    if (point.dataset.at === "today") return age;
    if (point.dataset.at !== "grown") return Number(point.dataset.at);

    const child = this.childTargets.find(
      (card) => card.querySelector('[data-moment-menu-target="year"]').value,
    );
    if (!child) return Number.NaN;

    const name = child.querySelector("input[type=text]");
    point.querySelector("[data-what]").textContent =
      this.grownTextValue.replace("NAME", name.value || name.placeholder);
    return (
      Number(child.querySelector('[data-moment-menu-target="year"]').value) +
      this.grownAgeValue -
      born
    );
  }
}
