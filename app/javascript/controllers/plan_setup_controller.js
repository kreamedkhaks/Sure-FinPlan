import { Controller } from "@hotwired/stimulus";

const ESTIMATE = "data-DS--slider-field-estimate-value";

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
    "withPartner",
    "partnerCard",
    "partnerName",
    "addPartner",
    "childCard",
    "addChild",
    "birthDate",
    "workStatus",
    "workChoice",
    "question",
    "extra",
    "addExtra",
    "account",
    "lastAccount",
    "year",
    "realGrowth",
    "estimates",
    "beforeSpending",
    "compact",
    "previewButton",
  ];

  static values = {
    steps: Array,
    draft: String,
    filledIn: Boolean,
  };

  connect() {
    this.index = 0;
    // A plan that starts from another has an answer on every screen.
    this.reached = this.filledInValue ? this.stepsValue.length - 1 : 0;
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
    const fields = JSON.parse(estimates.dataset.fields);
    for (const [name, value] of Object.entries(fields)) {
      this.#estimate(name, value);
    }
    this.#fitQuestions();
  }

  #estimate(name, value) {
    const field = this.#field(name);
    this.#sliderOf(field).setAttribute(ESTIMATE, value ?? "");
    field.dispatchEvent(new Event("change"));
  }

  // The answer in a slider's field, or its estimate.
  #figure(name) {
    const field = this.#field(name);
    return field.value || this.#sliderOf(field).getAttribute(ESTIMATE);
  }

  #sliderOf(field) {
    return field.closest("[data-controller='DS--slider-field']");
  }

  #field(name) {
    return this.element.querySelector(`[name="${name}"]`);
  }

  next() {
    if (!this.#complete()) return;
    if (this.step === "work" && !this.#workChosen) return;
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
    if (event.defaultPrevented || event.target.matches("button, a, summary"))
      return;

    event.preventDefault();
    if (!this.skipping) this.next();
  }

  addPartner() {
    this.withPartnerTarget.value = "1";
    this.#peopleChanged(this.partnerCardTarget);
  }

  removePartner() {
    this.withPartnerTarget.value = "";
    this.#peopleChanged();
  }

  addChild() {
    const card = this.childCardTargets.find((one) => one.hidden);
    card.dataset.added = "true";
    this.#peopleChanged(card);
  }

  removeChild(event) {
    const card = event.currentTarget.closest("[data-plan-setup-target]");
    delete card.dataset.added;
    for (const field of card.querySelectorAll("input[name]")) {
      field.value = "";
      field.dispatchEvent(new Event("change"));
    }
    this.#peopleChanged();
  }

  chooseWork(event) {
    const { you, partner } = event.currentTarget.dataset;
    for (const status of this.workStatusTargets) {
      const theirs = status.dataset.person === "you" ? you : partner;
      if (theirs) status.value = theirs;
    }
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

  // Nothing is drawn from here on: a preview would cancel making the plan.
  submitting(event) {
    const { submitter } = event.detail.formSubmission;
    this.creating = submitter !== this.previewButtonTarget;
  }

  submitted(event) {
    const { success, formSubmission } = event.detail;
    if (formSubmission.submitter === this.previewButtonTarget) {
      this.drawing = false;
      if (this.outdated) this.#preview();
    } else if (success) {
      this.#store((storage) => storage.removeItem(this.draftValue));
    } else {
      this.creating = false;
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
    // Choosing a card is the answer and moves on, so there is nothing to press
    // until one was chosen on an earlier visit.
    this.soloFooterTarget.hidden =
      this.skipping || (this.step === "work" && !this.#workChosen);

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

  // Only what applies to who is in the plan and to their work, and the years
  // their ages fall in.
  #fitQuestions() {
    const two = this.withPartnerTarget.value === "1";
    const chosen = this.#chosenWork;
    // Someone who has not said counts as working.
    const work = {
      you: chosen.you || "working",
      partner: two ? chosen.partner || "working" : undefined,
    };
    const applies = ({ dataset }) => {
      if (dataset.household && (dataset.household === "two") !== two) {
        return false;
      }
      if (dataset.working) {
        const some = [work.you, work.partner].some(
          (status) => status && status !== "retired",
        );
        return some === (dataset.working === "some");
      }
      if (!dataset.person) return true;

      const statuses =
        dataset.person === "anyone"
          ? [work.you, work.partner]
          : [work[dataset.person]];
      const wanted = dataset.work?.split(" ");
      return statuses.some(
        (status) => status && (!wanted || wanted.includes(status)),
      );
    };

    this.partnerCardTarget.hidden = !two;
    this.addPartnerTarget.hidden = two;
    for (const card of this.childCardTargets) {
      card.hidden =
        card.dataset.added !== "true" &&
        !card.querySelector('[data-moment-menu-target="year"]').value;
    }
    this.addChildTarget.hidden = !this.childCardTargets.some(
      (card) => card.hidden,
    );

    for (const choice of this.workChoiceTargets) {
      const { you, partner } = choice.dataset;
      choice.setAttribute(
        "aria-pressed",
        you === chosen.you && (!partner || partner === chosen.partner),
      );
    }
    for (const question of this.questionTargets) {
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

    for (const name of this.element.querySelectorAll(
      "[data-name-of='partner']",
    )) {
      name.textContent =
        this.partnerNameTarget.value.trim() || name.dataset.fallback;
    }
    for (const year of this.yearTargets) {
      const { person, field, text } = year.dataset;
      const born = Number(this.#birthYearOf(person).value);
      const age = this.#figure(`setup[${person}][${field}]`);
      year.textContent = text.replace("YEAR", born + Number(age));
    }
    this.#showRealGrowth();
  }

  // What each growth rate leaves once prices have risen.
  #showRealGrowth() {
    const prices = 1 + Number(this.#figure("setup[inflation_percent]")) / 100;
    const percent = new Intl.NumberFormat(document.documentElement.lang || [], {
      style: "percent",
      maximumFractionDigits: 1,
    });
    for (const note of this.realGrowthTargets) {
      const { field, gain, loss, level } = note.dataset;
      const growth = 1 + Number(this.#figure(`setup[${field}]`)) / 100;
      const real = Math.round((growth / prices - 1) * 1000) / 1000;
      const text = real === 0 ? level : real > 0 ? gain : loss;
      note.textContent = text.replace("RATE", percent.format(Math.abs(real)));
    }
  }

  // What was chosen for each person; blank for one who has not been asked.
  get #chosenWork() {
    return Object.fromEntries(
      this.workStatusTargets.map((one) => [one.dataset.person, one.value]),
    );
  }

  get #workChosen() {
    const { you, partner } = this.#chosenWork;
    return (
      you !== "" && (partner !== "" || this.withPartnerTarget.value !== "1")
    );
  }

  #peopleChanged(card = null) {
    this.changed();
    this.dispatch("people");
    card?.querySelector("input[type=text]").focus();
  }

  #birthYearOf(person) {
    return this.birthDateTargets
      .find((one) => one.dataset.person === person)
      .querySelector('[data-moment-menu-target="year"]');
  }

  // One at a time, the next as soon as it is back: a slider sends changes
  // faster than they can be drawn, and a new request would cancel the last.
  #preview = () => {
    // The estimates come with the plan, and the tax screen shows one.
    if (this.besidePlanTarget.hidden && this.step !== "taxes") return;

    this.outdated = this.drawing;
    if (this.drawing || this.creating) return;

    this.drawing = true;
    // Expenses stay out of the plan until its screen for them was reached.
    this.beforeSpendingTarget.value =
      this.reached < this.stepsValue.indexOf("spending") ? "1" : "0";
    this.compactTarget.value = this.phone.matches ? "1" : "0";
    this.element.requestSubmit(this.previewButtonTarget);
  };

  // Everything has an estimate but the years of birth.
  #complete() {
    if (this.step !== "people") return true;

    const missing = this.birthDateTargets.find(
      (card) =>
        card.offsetParent &&
        !card.querySelector('[data-moment-menu-target="year"]').value,
    );
    if (!missing) return true;

    missing.querySelector('[data-moment-menu-target="button"]').click();
    return false;
  }

  // Without the off value beside each switch, which shares its name, and what
  // cannot be changed here.
  get #answers() {
    const fields = [...this.element.querySelectorAll("[name^='setup[']")];
    const switches = new Set(
      fields.filter((one) => one.type === "checkbox").map((one) => one.name),
    );
    return fields.filter(
      (field) =>
        !field.disabled &&
        (field.type !== "hidden" || !switches.has(field.name)),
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
    for (const person of ["you", "partner"]) {
      const prefix = `setup[${person}]`;
      if (
        answers.get(`${prefix}[bonus]`) &&
        !answers.has(`${prefix}[bonus_kind]`)
      ) {
        answers.set(`${prefix}[bonus_kind]`, "amount");
      }
    }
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
