import { Controller } from "@hotwired/stimulus";

// The line from today to the end of the plan, placed by the year of birth.
export default class extends Controller {
  static targets = ["birthYear", "age", "line", "point"];
  static values = { thisYear: Number, endAge: Number, ageText: String };

  connect() {
    this.draw();
  }

  draw() {
    const born = Number(this.birthYearTarget.value);
    const age = this.thisYearValue - born;
    this.ageTarget.textContent = born
      ? this.ageTextValue.replace("AGE", age)
      : "";
    this.lineTarget.hidden = !born || age >= this.endAgeValue;
    if (this.lineTarget.hidden) return;

    for (const point of this.pointTargets) {
      const at = point.dataset.at === "today" ? age : Number(point.dataset.at);
      const along = (at - age) / (this.endAgeValue - age);
      const last = at === this.endAgeValue;
      // Behind them, or too close to either end for its label to fit.
      point.hidden =
        point.dataset.at !== "today" && !last && (along < 0.2 || along > 0.8);

      // On the arc above: half an ellipse, as wide as the line.
      point.style.left = `${along * 100}%`;
      point.style.bottom = `${Math.sqrt(1 - (2 * along - 1) ** 2) * 100}%`;

      const label = point.querySelector("[data-label]");
      label.dataset.side = along === 0 ? "start" : last ? "end" : "middle";
      label.querySelector("[data-when]").textContent = born + at;
    }
  }
}
