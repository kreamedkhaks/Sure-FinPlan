import { Controller } from "@hotwired/stimulus";

// Parts of a form that only go with some answers. A part names the answer it
// depends on, and either the value it is for (`when`) or the one it isn't
// (`unless`). A hidden part's fields are not sent.
export default class extends Controller {
  static targets = ["answer", "part"];

  connect() {
    this.show();
  }

  show() {
    for (const part of this.partTargets) {
      const { answer, when, unless } = part.dataset;
      const value = this.#valueOf(answer);
      part.hidden = when === undefined ? value === unless : value !== when;
    }
    // Once all are settled, as one part can be inside another.
    for (const part of this.partTargets) {
      for (const field of part.querySelectorAll("input, select")) {
        field.disabled =
          field.closest("[data-form-parts-target='part'][hidden]") !== null;
      }
    }
  }

  #valueOf(name) {
    const field = this.answerTargets.find((one) => one.dataset.answer === name);
    return field.type === "checkbox" ? String(field.checked) : field.value;
  }
}
