import { Controller } from "@hotwired/stimulus";

// Shows a form a screen at a time. A choice that is the whole answer to its
// screen moves on by itself; the other screens have a button for it.
export default class extends Controller {
  static targets = ["step", "dot", "back", "leave", "next", "finish"];

  connect() {
    this.index = 0;
    this.reached = 0;
    this.#show();
  }

  choose(event) {
    const { field, value } = event.currentTarget.dataset;
    const input = this.element.querySelector(`[name="${field}"]`);
    input.value = value;
    input.dispatchEvent(new Event("change", { bubbles: true }));
    this.#go(this.index + 1);
  }

  next() {
    const step = this.stepTargets[this.index];
    const fields = [...step.querySelectorAll("input, select")];
    if (fields.every((field) => field.reportValidity())) {
      this.#go(this.index + 1);
    }
  }

  back() {
    this.#go(this.index - 1);
  }

  goTo(event) {
    this.#go(this.dotTargets.indexOf(event.currentTarget));
  }

  // Enter moves on rather than sending a form half filled in.
  enter(event) {
    if (event.target.matches("button, a, summary") || this.#last) return;

    event.preventDefault();
    this.next();
  }

  get #last() {
    return this.index === this.stepTargets.length - 1;
  }

  #go(index) {
    this.index = index;
    this.reached = Math.max(this.reached, index);
    this.#show();
    this.stepTargets[index].querySelector("h2")?.focus();
  }

  #show() {
    this.stepTargets.forEach((step, index) => {
      step.hidden = index !== this.index;
    });
    this.dotTargets.forEach((dot, index) => {
      dot.disabled = index > this.reached;
      if (index === this.index) dot.setAttribute("aria-current", "step");
      else dot.removeAttribute("aria-current");
    });
    this.leaveTarget.hidden = this.index > 0;
    this.backTarget.hidden = this.index === 0;

    const chosen = "choice" in this.stepTargets[this.index].dataset;
    this.nextTarget.hidden = this.#last || chosen;
    if (this.hasFinishTarget) this.finishTarget.hidden = !this.#last || chosen;
  }
}
