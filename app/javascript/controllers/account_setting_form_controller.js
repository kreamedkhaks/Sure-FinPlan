import { Controller } from "@hotwired/stimulus";

// Shows only the fields the chosen access uses. The others are disabled too,
// so the browser cannot refuse the form over a field nobody can see.
export default class extends Controller {
  static targets = ["access", "aged", "penalty"];

  connect() {
    this.update();
  }

  update() {
    const access = this.accessTarget.value;
    this.#show(this.agedTarget, access === "penalty" || access === "locked");
    this.#show(this.penaltyTarget, access === "penalty");
  }

  #show(section, shown) {
    section.hidden = !shown;
    for (const field of section.querySelectorAll("input")) {
      field.disabled = !shown;
    }
  }
}
