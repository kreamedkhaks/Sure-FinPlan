import { Controller } from "@hotwired/stimulus";

const TYPING_PAUSE = 300;

// Changes one item of the plan beside its chart. Every change draws the chart
// again, unsaved, until it is kept or undone.
export default class extends Controller {
  static targets = ["form", "previewButton", "unsaved", "undo", "text"];

  // The list can be replaced independently of the chart. Highlight the
  // selected line in the existing bars until the first preview replaces them.
  formTargetConnected(form) {
    const { planPanelSelection, planPanelFade } = form.dataset;
    if (planPanelSelection) {
      for (const part of this.element.querySelectorAll("[data-chart-part]")) {
        // Turbo can reconnect this same chart from a history snapshot.
        part.dataset.originalOpacity ??= part.style.opacity;
        part.style.opacity =
          part.dataset.chartPart === planPanelSelection
            ? "1"
            : String(
                Number(part.dataset.originalOpacity) * Number(planPanelFade),
              );
      }
    }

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

  // Typing in one field, or dragging one handle, is one step to undo.
  changed({ type, target }) {
    if (this.restoring) return;
    const values = this.#read();
    if (this.#same(this.values, values)) return;

    const from = target.name || type;
    if (this.moving !== from) this.history.push(this.values);
    this.moving = from;
    this.#update(values, type === "input" ? TYPING_PAUSE : 0);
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

  #update(values, wait = 0) {
    this.values = values;
    this.#show();
    clearTimeout(this.pause);
    this.pause = setTimeout(() => this.#preview(), wait);
  }

  #show() {
    const dirty = this.#dirty;
    this.unsavedTarget.hidden = !dirty && !this.unsaved;
    for (const button of this.undoTargets) button.hidden = !dirty;
  }

  // One at a time, the next as soon as it is back: dragging changes faster than
  // the chart can be drawn, and a new request would cancel the last. A number
  // half typed waits for the rest, and so does a date that has to be chosen.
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
        (field) =>
          field.disabled ||
          (field.type === "hidden"
            ? !field.required || field.value !== ""
            : !this.#numeric(field) || field.validity.valid),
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
    this.#update(this.#read());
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
    return this.#numeric(field) ? field.value.replace(/,/g, "") : field.value;
  }

  // An amount is text, for its digits to be grouped as it is typed.
  #numeric(field) {
    return field.type === "number" || field.inputMode === "decimal";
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
