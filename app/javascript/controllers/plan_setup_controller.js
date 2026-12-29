import { Controller } from "@hotwired/stimulus";

// Walks through setting up a plan, a screen at a time in one form. Every
// change draws the plan again beside the questions. Answers are kept in this
// tab until the plan is made, so a reload or a visit to add an account does
// not lose them.
export default class extends Controller {
  static targets = [
    "step",
    "solo",
    "besidePlan",
    "soloFooter",
    "skipping",
    "scroller",
    "panel",
    "dots",
    "dot",
    "back",
    "skip",
    "next",
    "create",
    "birthYear",
    "workStatus",
    "workChoice",
    "forWork",
    "extra",
    "addExtra",
    "account",
    "lastAccount",
    "year",
    "estimates",
    "compact",
    "previewButton",
  ];

  static values = {
    steps: Array,
    draft: String,
    birthYear: Number,
    work: String,
  };

  connect() {
    this.index = 0;
    this.reached = 0;
    this.skipping = false;
    this.phone = window.matchMedia("(max-width: 1023px)");
    this.phone.addEventListener("change", this.#preview);

    this.#restore();
    this.#show();
  }

  disconnect() {
    this.phone.removeEventListener("change", this.#preview);
  }

  // The figures that depend on other answers arrive with each preview.
  estimatesTargetConnected(estimates) {
    for (const element of this.element.querySelectorAll("[data-estimate-of]")) {
      const name = element.dataset.estimateOf.replace(/_(\w)/g, (_, letter) =>
        letter.toUpperCase(),
      );
      element.textContent = estimates.dataset[name] ?? "";
    }
    this.#estimate("setup[tax_rate_percent]", estimates.dataset.taxRatePercent);
    this.#estimate(
      "setup[monthly_spending]",
      estimates.dataset.monthlySpending,
    );
  }

  #estimate(name, value) {
    const field = this.#field(name);
    if (!field) return;

    field
      .closest("[data-controller='DS--slider-field']")
      .setAttribute("data-DS--slider-field-estimate-value", value ?? "");
    field.dispatchEvent(new Event("change"));
  }

  #field(name) {
    return this.element.querySelector(`[name="${name}"]`);
  }

  next() {
    if (!this.#complete()) return;
    if (this.index === this.stepsValue.length - 1) return this.finish();

    this.#go(this.index + 1);
  }

  back() {
    if (this.skipping) {
      this.skipping = false;
      return this.#show(true);
    }
    this.#go(this.index - 1);
  }

  goTo(event) {
    const index = this.dotTargets.indexOf(event.currentTarget);
    if (index > this.index && !this.#complete()) return;

    this.#go(index);
  }

  skip() {
    if (!this.#complete()) return;

    this.skipping = true;
    this.#show(true);
  }

  finish() {
    this.element.requestSubmit(this.createTarget);
  }

  // Enter moves on a screen rather than making a plan half filled in.
  enter(event) {
    if (event.target.matches("button, a, summary")) return;

    event.preventDefault();
    if (!this.skipping) this.next();
  }

  chooseWork(event) {
    this.workStatusTarget.value = event.currentTarget.dataset.status;
    this.changed();
    this.next();
  }

  addExtra(event) {
    const name = event.currentTarget.dataset.extra;
    const extra = this.extraTargets.find((one) => one.dataset.extra === name);
    extra.dataset.added = "true";
    this.#fitQuestions();
    extra.querySelector("input[type=text]").focus();
  }

  // A plan has to draw on something, so the last switch stays on.
  keepOneAccount(event) {
    const none = this.accountTargets.every((account) => !account.checked);
    if (none) event.currentTarget.checked = true;
    this.lastAccountTarget.hidden = !none;
  }

  changed() {
    this.#fitQuestions();
    this.#save();
    this.#preview();
  }

  submitted(event) {
    const { success, formSubmission } = event.detail;
    if (formSubmission.submitter === this.previewButtonTarget) {
      this.drawing = false;
      if (this.outdated) this.#preview();
    } else if (success) {
      this.#store((storage) => storage.removeItem(this.draftValue));
    }
  }

  get step() {
    return this.stepsValue[this.index];
  }

  #go(index) {
    this.skipping = false;
    this.index = index;
    this.reached = Math.max(this.reached, index);
    this.#save();
    this.#show(true);
  }

  #show(moved = false) {
    const current = this.stepTargets.find(
      (step) => step.dataset.step === this.step,
    );
    const alone = this.skipping || this.soloTarget.contains(current);

    for (const step of this.stepTargets) {
      step.hidden = this.skipping || step !== current;
    }
    this.skippingTarget.hidden = !this.skipping;
    this.soloTarget.hidden = !alone;
    this.besidePlanTarget.hidden = alone;
    // Choosing a card is the answer there, so there is nothing to press.
    this.soloFooterTarget.hidden = this.skipping || this.step === "work";

    const last = this.index === this.stepsValue.length - 1;
    this.nextTarget.hidden = last;
    this.createTarget.hidden = !last;
    this.backTarget.hidden = this.index === 0 && !this.skipping;
    this.skipTarget.hidden = this.skipping;
    this.dotsTarget.hidden = this.skipping;
    this.dotTargets.forEach((dot, index) => {
      dot.disabled = index > this.reached;
      if (index === this.index) dot.setAttribute("aria-current", "step");
      else dot.removeAttribute("aria-current");
    });

    this.#fitQuestions();
    this.#preview();
    if (!moved) return;

    this.scrollerTarget.scrollTop = 0;
    this.panelTarget.scrollTop = 0;
    const shown = this.skipping ? this.skippingTarget : current;
    [...shown.querySelectorAll("h1")]
      .find((heading) => heading.offsetParent)
      ?.focus({ preventScroll: true });
  }

  // Only what applies to someone's work, and the years their ages fall in.
  #fitQuestions() {
    const work = this.hasWorkStatusTarget
      ? this.workStatusTarget.value
      : this.workValue;
    const applies = (element) => element.dataset.work.split(" ").includes(work);

    for (const choice of this.workChoiceTargets) {
      choice.setAttribute("aria-pressed", choice.dataset.status === work);
    }
    for (const question of this.forWorkTargets) {
      question.hidden = !applies(question);
    }
    for (const extra of this.extraTargets) {
      const added =
        extra.dataset.added === "true" ||
        Number(extra.querySelector("input[type=hidden]").value) > 0;
      extra.hidden = !applies(extra) || !added;
      const button = this.addExtraTargets.find(
        (one) => one.dataset.extra === extra.dataset.extra,
      );
      button.hidden = !applies(extra) || added;
    }

    const born = this.hasBirthYearTarget
      ? Number(this.birthYearTarget.value)
      : this.birthYearValue;
    for (const year of this.yearTargets) {
      const age = this.element.elements[`setup[${year.dataset.field}]`].value;
      year.textContent = year.dataset.text.replace("YEAR", born + Number(age));
    }
  }

  // One at a time, the next as soon as it is back: a slider sends changes
  // faster than they can be drawn, and a new request would cancel the last.
  #preview = () => {
    // The estimates come with the plan, and the tax screen shows one.
    if (this.besidePlanTarget.hidden && this.step !== "taxes") return;

    this.outdated = this.drawing;
    if (this.drawing) return;

    this.drawing = true;
    this.compactTarget.value = this.phone.matches ? "1" : "0";
    this.element.requestSubmit(this.previewButtonTarget);
  };

  // Everything has an estimate but the year of birth.
  #complete() {
    return this.step !== "people" || this.birthYearTarget.reportValidity();
  }

  // Without the off value beside each switch, which shares its name.
  get #answers() {
    return [...this.element.querySelectorAll("[name^='setup[']")].filter(
      (field) => field.type !== "hidden" || !field.name.includes("[accounts]"),
    );
  }

  #save() {
    const answers = this.#answers.map((field) => [
      field.name,
      field.type === "checkbox" ? field.checked : field.value,
    ]);
    const draft = { step: this.step, reached: this.reached, answers };
    this.#store((storage) =>
      storage.setItem(this.draftValue, JSON.stringify(draft)),
    );
  }

  #restore() {
    const draft = this.#store((storage) =>
      JSON.parse(storage.getItem(this.draftValue)),
    );
    if (!draft) return;

    const answers = new Map(draft.answers);
    for (const field of this.#answers) {
      if (!answers.has(field.name)) continue;

      const answer = answers.get(field.name);
      if (field.type === "checkbox") field.checked = answer;
      else field.value = answer;
      field.dispatchEvent(new Event("change"));
    }
    this.index = Math.max(this.stepsValue.indexOf(draft.step), 0);
    this.reached = Math.min(draft.reached, this.stepsValue.length - 1);
  }

  // Storage can be blocked, or hold something unreadable; the setup works
  // without it.
  #store(use) {
    try {
      return use(window.sessionStorage);
    } catch {
      return null;
    }
  }
}
