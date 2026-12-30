import { Controller } from "@hotwired/stimulus";

const TYPING_PAUSE = 300;

// Changes one item of the plan beside its chart. Every change draws the chart
// again, unsaved, until it is kept or undone. The item's further settings open
// a step at a time in place of its rows.
export default class extends Controller {
  static targets = [
    "form",
    "previewButton",
    "main",
    "row",
    "step",
    "unsaved",
    "undo",
    "text",
  ];

  connect() {
    if (!this.hasFormTarget) return;

    this.saved = this.#read();
    this.values = this.saved;
    this.history = [];
    this.unsaved = !this.unsavedTarget.hidden;
    this.#show();
    this.#reveal();
    // One still to be added is drawn from the start, if it says enough.
    if (this.unsavedTarget.dataset.draw === "true") {
      this.pause = setTimeout(() => this.#preview());
    }
  }

  disconnect() {
    clearTimeout(this.pause);
  }

  // The chart drawn again brings what the rows now say.
  textTargetConnected(template) {
    const text = this.element.querySelector(
      `[data-step-text="${template.dataset.step}"]`,
    );
    text?.replaceChildren(template.content.cloneNode(true));
  }

  openStep({ currentTarget }) {
    const { step } = currentTarget.dataset;
    this.opened = step;
    this.mainTarget.hidden = true;
    for (const section of this.stepTargets) {
      section.hidden = section.dataset.step !== step;
      if (!section.hidden) section.querySelector("button").focus();
    }
  }

  closeStep() {
    for (const section of this.stepTargets) section.hidden = true;
    this.mainTarget.hidden = false;
    this.rowTargets.find((row) => row.dataset.step === this.opened)?.focus();
  }

  // Typing in one field, or dragging one handle, is one step to undo.
  changed({ type, target }) {
    if (this.restoring || this.#same(this.values, this.#read())) return;

    const from = target.name || type;
    if (this.moving !== from) this.history.push(this.values);
    this.moving = from;
    this.#update(type === "input" ? TYPING_PAUSE : 0);
  }

  settled() {
    this.moving = null;
  }

  undo() {
    this.#putAll(this.history.pop() ?? this.saved);
  }

  undoAll() {
    this.history = [];
    this.#putAll(this.saved);
  }

  // A save waits for a drawing to be back. Both answers write the session, and
  // the drawing's, coming second, would take the save's notice with it.
  wait(event) {
    if (!this.drawing || event.submitter === this.previewButtonTarget) return;

    event.preventDefault();
    this.waiting = event.submitter;
  }

  // Nothing is drawn while the changes are kept: it would cancel that.
  submitting({ detail }) {
    this.keeping = detail.formSubmission.submitter !== this.previewButtonTarget;
  }

  submitted({ detail }) {
    if (detail.formSubmission.submitter !== this.previewButtonTarget) {
      this.keeping = detail.success;
      return;
    }
    this.drawing = false;
    if (this.waiting) {
      const submitter = this.waiting;
      this.waiting = null;
      this.formTarget.requestSubmit(submitter);
    } else if (this.outdated) {
      this.#preview();
    }
  }

  // On a phone the chart comes first, and would leave the item out of sight.
  #reveal() {
    const { top } = this.formTarget.getBoundingClientRect();
    if (top > window.innerHeight / 2) this.formTarget.scrollIntoView();
  }

  get #dirty() {
    return this.values !== this.saved && !this.#same(this.values, this.saved);
  }

  #update(wait = 0) {
    this.values = this.#read();
    this.#show();
    clearTimeout(this.pause);
    this.pause = setTimeout(() => this.#preview(), wait);
  }

  #show() {
    this.unsavedTarget.hidden = !this.#dirty && !this.unsaved;
    for (const button of this.undoTargets) button.hidden = !this.#dirty;
  }

  // One at a time, the next as soon as it is back: dragging changes faster than
  // the chart can be drawn, and a new request would cancel the last. A number
  // half typed waits for the rest.
  #preview() {
    this.outdated = this.drawing;
    if (this.drawing || this.keeping || !this.#drawable) return;

    this.drawing = true;
    this.formTarget.requestSubmit(this.previewButtonTarget);
  }

  get #drawable() {
    const frame = this.previewButtonTarget.dataset.turboFrame;
    return (
      document.getElementById(frame) !== null &&
      this.#fields().every(
        (field) => field.type !== "number" || field.validity.valid,
      )
    );
  }

  // The event has whatever goes with a field follow it.
  #putAll(values) {
    this.restoring = true;
    for (const field of this.#fields()) {
      const key = this.#keyOf(field);
      // Part of something added since, which its own flag takes out again.
      if (!values.has(key) && !field.name.endsWith("[_destroy]")) continue;

      const value = values.get(key) ?? "1";
      if (this.#valueOf(field) === value) continue;

      if (this.#checkable(field)) field.checked = value === "1";
      else field.value = value;
      field.dispatchEvent(new Event("change", { bubbles: true }));
    }
    this.restoring = false;
    this.moving = null;
    this.#update();
  }

  #read() {
    return new Map(
      this.#fields()
        .filter((field) => !field.closest("[data-plan-panel-gone]"))
        .map((field) => [this.#keyOf(field), this.#valueOf(field)]),
    );
  }

  // Without the hidden fields, such as the off value beside each switch, unless
  // one says it is chosen by the user. Fields that don't apply are disabled, and
  // still remembered.
  #fields() {
    return [...this.formTarget.elements].filter(
      (field) =>
        field.name.includes("[") &&
        (field.type !== "hidden" || "planPanelChosen" in field.dataset),
    );
  }

  // Checkboxes of one list share their name.
  #keyOf(field) {
    return field.id || field.name;
  }

  #valueOf(field) {
    if (this.#checkable(field)) return field.checked ? "1" : "0";
    return field.value;
  }

  #checkable(field) {
    return field.type === "checkbox" || field.type === "radio";
  }

  #same(one, other) {
    return (
      one.size === other.size &&
      [...one].every(([name, value]) => other.get(name) === value)
    );
  }
}
