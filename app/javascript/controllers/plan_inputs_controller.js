import { Controller } from "@hotwired/stimulus";

const RETIREMENT_AGE = "retirement_plan[retirement_age]";
const MODE = "retirement_plan[mode]";

// Changes a plan from the panel beside its chart. Every change draws the plan
// again, unsaved, until it is kept or undone. Changes stay in this tab until
// then, so a reload or a visit to another page does not lose them.
export default class extends Controller {
  static targets = [
    "form",
    "scroller",
    "previewButton",
    "putBack",
    "unsaved",
    "changes",
    "chosenAge",
    "filled",
    "handle",
    "text",
    "estimates",
  ];

  static values = { draft: String };

  connect() {
    this.#start();
  }

  // The page came back in place, as after a refused save, with the saved plan
  // in every field.
  refreshed() {
    for (const field of this.#fields())
      field.dispatchEvent(new Event("change"));
    this.#start();
  }

  #start() {
    this.keeping = false;
    this.drawing = false;
    this.saved = this.#readSaved();
    this.reset();
    this.history = [];
    this.#restoreDraft();
    this.values = this.#read();
    this.#show(this.#changed);
    if (this.changedNames.size > 0) this.#preview();
  }

  // A plan drawn again brings the wording that goes with it, and what the
  // blank fields count as.
  textTargetConnected(template) {
    for (const element of this.formTarget.querySelectorAll(
      `[data-text="${template.dataset.key}"]`,
    )) {
      element.replaceChildren(template.content.cloneNode(true));
    }
  }

  estimatesTargetConnected(estimates) {
    const fields = JSON.parse(estimates.dataset.fields);
    for (const [name, estimate] of Object.entries(fields)) {
      for (const field of this.#fields(name)) {
        const slider = field.closest("[data-controller='DS--slider-field']");
        slider?.setAttribute("data-DS--slider-field-estimate-value", estimate);
        field.dispatchEvent(new Event("change"));
      }
    }
  }

  // Dragging a slider is one step to undo, however many numbers it passes.
  changed({ target }) {
    if (!this.saved.has(target.name)) return;

    this.#write(target.name, this.#valueOf(target), target);
    this.#record(target.name);
  }

  // A date from its menu, which holds it in several fields.
  chosen({ target }) {
    const fields = this.#fields().filter((field) => target.contains(field));
    for (const field of fields) {
      this.#write(field.name, this.#valueOf(field), field);
    }
    this.#record(fields[0].name);
  }

  released() {
    this.moving = null;
  }

  // Some ways of choosing from a list say only that it changed.
  settled(event) {
    const { target } = event;
    if (
      this.saved.has(target.name) &&
      this.values.get(target.name) !== this.#valueOf(target)
    ) {
      this.changed(event);
    }
    this.moving = null;
  }

  // The panel has nothing to submit but its changes, which "Keep" does.
  enter(event) {
    if (!event.target.matches("button, a, summary")) event.preventDefault();
  }

  openTab({ currentTarget }) {
    const tab = this.formTarget.querySelector(
      `[role="tab"][data-id="${currentTarget.dataset.tab}"]`,
    );
    tab.click();
    tab.focus();
  }

  // One opened at the bottom of the panel would unfold out of sight. On a
  // phone the panel has no scroll of its own, and the chart is over the page.
  opened({ target }) {
    const scrolls = getComputedStyle(this.scrollerTarget).overflowY === "auto";
    if (target.open && scrolls) target.scrollIntoView({ block: "nearest" });
  }

  putBack({ currentTarget }) {
    const names = this.#namesOf(currentTarget);
    for (const name of names) this.#write(name, this.saved.get(name));
    this.moving = null;
    this.#record(names[0]);
    this.moving = null;
  }

  undo() {
    this.#putAll(this.history.pop() ?? this.saved);
  }

  undoAll() {
    this.history = [];
    this.#putAll(this.saved);
  }

  // A page kept for the way back is the saved one; the draft fills it in again.
  reset() {
    for (const [name, value] of this.saved) this.#write(name, value);
  }

  grab(event) {
    event.preventDefault();
    this.handleTarget.focus({ preventScroll: true });
    this.dragging = true;
    this.moving = null;
  }

  // The chart is drawn again while the handle is held, so its place is looked
  // up on every move.
  drag(event) {
    if (!this.dragging || !this.hasHandleTarget) return;

    const plot = this.handleTarget.parentElement.getBoundingClientRect();
    const { first, last } = this.#ages;
    const years = last - first + 1;
    const index = Math.floor(
      ((event.clientX - plot.left) / plot.width) * years,
    );
    this.#retireAt(first + index);
  }

  drop() {
    if (!this.dragging) return;

    this.dragging = false;
    this.moving = null;
  }

  nudge(event) {
    const { first, last, now } = this.#ages;
    const age = {
      ArrowLeft: now - 1,
      ArrowDown: now - 1,
      ArrowRight: now + 1,
      ArrowUp: now + 1,
      Home: first,
      End: last,
    }[event.key];
    if (age === undefined) return;

    event.preventDefault();
    this.#retireAt(age);
  }

  // The handle is replaced along with the chart, and keeps the focus it had.
  rememberFocus() {
    this.handleFocused =
      this.hasHandleTarget && document.activeElement === this.handleTarget;
  }

  handleTargetConnected(handle) {
    if (this.handleFocused) handle.focus({ preventScroll: true });
    this.handleFocused = false;
  }

  // Only what was changed, once for a field that is on two tabs.
  sendChanges({ formData }) {
    for (const name of this.saved.keys()) {
      if (this.changedNames.has(name))
        formData.set(name, this.values.get(name));
      else formData.delete(name);
    }

    // A refused save shows the page again, on the same tab.
    const tab = new URLSearchParams(window.location.search).get("tab");
    if (tab) formData.set("tab", tab);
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
    if (detail.formSubmission.submitter === this.previewButtonTarget) {
      this.drawing = false;
      if (this.waiting) {
        const submitter = this.waiting;
        this.waiting = null;
        this.formTarget.requestSubmit(submitter);
      } else if (this.outdated) {
        this.#preview();
      }
    } else if (detail.success) {
      this.#store((storage) => storage.removeItem(this.draftValue));
    } else {
      this.keeping = false;
    }
  }

  get #ages() {
    const { ariaValueMin, ariaValueMax, ariaValueNow } = this.handleTarget;
    return {
      first: Number(ariaValueMin),
      last: Number(ariaValueMax),
      now: Number(ariaValueNow),
    };
  }

  // Moves the handle at once, ahead of the plan drawn for it.
  #retireAt(wanted) {
    const { first, last, now } = this.#ages;
    const age = Math.min(Math.max(wanted, first), last);
    if (age === now) return;

    const handle = this.handleTarget;
    handle.ariaValueNow = age;
    handle.style.left = `${((age - first + 0.5) / (last - first + 1)) * 100}%`;
    this.#write(RETIREMENT_AGE, String(age));
    this.#record(RETIREMENT_AGE);
  }

  #record(name) {
    if (this.moving !== name) this.history.push(this.values);
    this.moving = name;
    this.#update();
  }

  #putAll(values) {
    for (const [name, value] of values) this.#write(name, value);
    this.moving = null;
    this.#update();
  }

  #update() {
    this.values = this.#read();
    this.#show(this.#changed, this.changedNames);
    this.#saveDraft();
    this.#preview();
  }

  #show(names, previous) {
    this.changedNames = new Set(names);
    // A slider can move many times without changing which fields need undo.
    if (
      previous?.size !== names.length ||
      names.some((n) => !previous.has(n))
    ) {
      this.#showChanges();
    }
    for (const element of this.filledTargets) {
      element.hidden = !this.values.get(element.dataset.name);
    }
    if (this.hasChosenAgeTarget) {
      this.chosenAgeTarget.hidden = this.values.get(MODE) === "fire";
    }
  }

  #showChanges() {
    const changed = this.changedNames;
    const labels = new Map();
    for (const button of this.putBackTargets) {
      const names = this.#namesOf(button);
      button.hidden = !names.some((name) => changed.has(name));
      if (!button.hidden) labels.set(names[0], button.dataset.label);
    }
    for (const element of this.unsavedTargets) {
      element.hidden = changed.size === 0;
    }
    this.changesTarget.textContent = [...labels.values()].join(", ");
  }

  get #changed() {
    return [...this.values.keys()].filter(
      (name) => !this.#same(this.values.get(name), this.saved.get(name)),
    );
  }

  #same(one, other) {
    if (one === other) return true;
    return one !== "" && other !== "" && Number(one) === Number(other);
  }

  #namesOf(button) {
    return JSON.parse(button.dataset.names);
  }

  // Without the off value beside each switch, which shares its name.
  #fields(name = null) {
    const named = name
      ? `[name="${CSS.escape(name)}"]`
      : "[name^='retirement_plan['], [name^='streams[']";
    return [...this.formTarget.querySelectorAll(named)].filter(
      (field) =>
        field.type !== "hidden" ||
        field.nextElementSibling?.type !== "checkbox",
    );
  }

  #valueOf(field) {
    if (field.type === "checkbox") return field.checked ? "1" : "0";
    return field.value;
  }

  #read() {
    return new Map(
      this.#fields().map((field) => [field.name, this.#valueOf(field)]),
    );
  }

  // As the server wrote them, whatever a field holds by now: a refresh in
  // place can leave what was chosen, and a browser fills forms in on a reload.
  // A slider's own field is hidden, and those are always as they were written.
  #readSaved() {
    return new Map(
      this.#fields().map((field) => {
        if (field.type === "checkbox") {
          return [field.name, field.defaultChecked ? "1" : "0"];
        }
        if (field.type === "select-one") {
          const options = [...field.options];
          const chosen = options.find((option) => option.defaultSelected);
          return [field.name, (chosen ?? options[0]).value];
        }
        return [field.name, field.defaultValue];
      }),
    );
  }

  // To every field of that name but the one it came from. The event tells a
  // slider, or a list that depends on this one, to follow.
  #write(name, value, source = null) {
    for (const field of this.#fields(name)) {
      if (field === source || this.#valueOf(field) === value) continue;

      if (field.type === "checkbox") field.checked = value === "1";
      else field.value = value;
      field.dispatchEvent(new Event("change"));
    }
  }

  // One at a time, the next as soon as it is back: a slider sends changes
  // faster than they can be drawn, and a new request would cancel the last.
  #preview() {
    this.outdated = this.drawing;
    if (this.drawing || this.keeping) return;

    this.drawing = true;
    this.formTarget.requestSubmit(this.previewButtonTarget);
  }

  #saveDraft() {
    const changes = Array.from(this.changedNames, (name) => [
      name,
      this.values.get(name),
    ]);
    this.#store((storage) => {
      if (changes.length === 0) storage.removeItem(this.draftValue);
      else storage.setItem(this.draftValue, JSON.stringify(changes));
    });
  }

  #restoreDraft() {
    const draft = this.#store((storage) =>
      JSON.parse(storage.getItem(this.draftValue)),
    );
    for (const [name, value] of draft ?? []) {
      if (this.saved.has(name)) this.#write(name, value);
    }
  }

  // Storage can be blocked, or hold something unreadable; the panel works
  // without it.
  #store(use) {
    try {
      return use(window.sessionStorage);
    } catch {
      return null;
    }
  }
}
