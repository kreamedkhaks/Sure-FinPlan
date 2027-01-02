import { Controller } from "@hotwired/stimulus";

// The menu that says when something is. The hidden fields hold what is chosen;
// this shows that, and writes to them. Choosing a date takes a milestone's place,
// and is written as it is picked, so whatever follows the form keeps up.
export default class extends Controller {
  static targets = [
    "anchor",
    "year",
    "month",
    "date",
    "edge",
    "offset",
    "button",
    "chosen",
    "chosenIcon",
    "aside",
    "menu",
    "picker",
    "panel",
    "search",
    "typed",
    "empty",
    "options",
    "option",
    "way",
    "rest",
    "blank",
    "calendar",
    "heading",
    "naming",
    "name",
    "yearInput",
    "yearSlider",
    "monthButton",
    "ageText",
    "ageInput",
    "ageSlider",
    "dateText",
    "error",
  ];

  static values = {
    from: String,
    to: String,
    blankMonth: Number,
    birthYear: Number,
    birthMonth: Number,
    months: Array,
    names: Array,
    words: Object,
    yearsOnly: Boolean,
    url: String,
  };

  connect() {
    this.show();
  }

  // Any of the fields was changed, here or by what else writes to them.
  show() {
    const date = this.#date;
    const option = this.#chosenOption;
    const followed = option && this.#anchor ? option : null;
    const unset = !followed && !date;

    for (const one of this.optionTargets) {
      one.ariaPressed = String(one === followed || (unset && one === option));
    }
    for (const way of this.wayTargets) {
      if (way.dataset.panel === "month") way.ariaPressed = String(!!date);
    }

    this.chosenTarget.textContent = followed
      ? this.#wordsFor(this.#slot(followed, "name").textContent)
      : date
        ? this.#words(date)
        : option
          ? this.#slot(option, "name").textContent
          : this.wordsValue.choose;
    if (this.hasAsideTarget) {
      this.asideTarget.textContent = date
        ? this.#ageWords(date)
        : option
          ? this.#slot(option, "detail").textContent
          : "";
    }
    const icon = date ? null : option && this.#slot(option, "icon");
    if (icon) {
      this.chosenIconTarget.replaceChildren(...icon.cloneNode(true).childNodes);
    } else if (this.hasCalendarTarget) {
      this.chosenIconTarget.replaceChildren(
        this.calendarTarget.content.cloneNode(true),
      );
    }
    if (date && !this.naming) this.draft = date;
    this.#showDraft();
  }

  // Opened afresh each time.
  reset() {
    if (this.hasPickerTarget) {
      const template = document.getElementById("plan-stream-picker");
      this.pickerTarget.replaceWith(template.content.cloneNode(true));
    }
    this.naming = false;
    if (this.hasSearchTarget) {
      this.searchTarget.value = "";
      this.filter();
      this.#panel("list");
    } else {
      this.#start();
    }
  }

  open({ currentTarget }) {
    const { panel } = currentTarget.dataset;
    this.naming = panel === "milestone";
    this.#start();
    this.#panel(panel === "age" ? "age" : "month");
    const field = this.naming
      ? this.nameTarget
      : panel === "age"
        ? this.ageInputTarget
        : this.yearInputTarget;
    field.focus();
    field.select();
  }

  back() {
    this.naming = false;
    this.#panel("list");
    this.searchTarget.focus();
  }

  // A name, or an age or a date typed in.
  filter() {
    const wanted = this.searchTarget.value.trim().toLowerCase();
    const date = this.#parse(wanted);
    this.found = date;
    this.typedTarget.hidden = !date;
    if (date) {
      this.#slot(this.typedTarget, "name").textContent = this.#words(date);
      this.#slot(this.typedTarget, "detail").textContent = this.#ageWords(date);
    }
    let shown = date ? 1 : 0;
    for (const option of [...this.optionTargets, ...this.wayTargets]) {
      option.hidden = !option.textContent.toLowerCase().includes(wanted);
      if (!option.hidden) shown += 1;
    }
    this.emptyTarget.hidden = shown > 0;
    this.restTarget.hidden = wanted !== "";
  }

  first() {
    const shown = [
      this.typedTarget,
      ...this.optionTargets,
      ...this.wayTargets,
    ].find((option) => !option.hidden);
    shown?.click();
  }

  choose({ currentTarget }) {
    const { anchor, year, month } = currentTarget.dataset;
    if (currentTarget === this.typedTarget) this.#write(this.found);
    else if (anchor && this.hasAnchorTarget) this.#follow(anchor);
    else if (anchor && !year) return;
    else
      this.#write(anchor ? { year: Number(year), month: Number(month) } : null);
    this.settle();
  }

  typeYear({ currentTarget }) {
    const year = Number(currentTarget.value);
    if (currentTarget.value && currentTarget.validity.valid) {
      this.#pick({ ...this.draft, year }, currentTarget);
    }
  }

  slideYear({ currentTarget }) {
    this.#pick({ ...this.draft, year: Number(currentTarget.value) });
  }

  pickMonth({ currentTarget }) {
    this.#pick({ ...this.draft, month: Number(currentTarget.dataset.month) });
    this.settle();
  }

  typeAge({ currentTarget }) {
    if (currentTarget.value && currentTarget.validity.valid) {
      this.#pick(this.#atAge(Number(currentTarget.value)), currentTarget);
    }
  }

  slideAge({ currentTarget }) {
    this.#pick(this.#atAge(Number(currentTarget.value)));
  }

  // A number typed in is done with: one out of range goes back.
  commit() {
    this.typing = null;
    this.#showDraft();
    this.settle();
  }

  settle() {
    this.dispatch("settled");
  }

  async done() {
    if (this.naming) {
      if (!(await this.#addMilestone())) return;
    } else {
      this.#write(this.draft);
    }
    this.settle();
    this.application
      .getControllerForElementAndIdentifier(
        this.buttonTarget.closest("[data-controller~='DS--popover']"),
        "DS--popover",
      )
      .close({});
  }

  // A milestone added from any menu is a choice in all of them. Its icon is the
  // server's own markup.
  include({ detail: { mark, icon } }) {
    if (!this.hasOptionsTarget) return;

    const option = this.blankTarget.content.firstElementChild.cloneNode(true);
    option.dataset.anchor = mark.id;
    if (mark.year) {
      option.dataset.year = mark.year;
      option.dataset.month = mark.month ?? 1;
    }
    this.#slot(option, "icon").innerHTML = icon;
    this.#slot(option, "name").textContent = mark.name;
    this.#slot(option, "detail").textContent = mark.year
      ? this.#words({ year: mark.year, month: mark.month ?? 1 })
      : this.wordsValue.never;
    this.optionsTarget.append(option);
  }

  async #addMilestone() {
    if (this.adding) return false;

    this.adding = true;
    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          Accept: "application/json",
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector("[name='csrf-token']")
            ?.content,
        },
        body: JSON.stringify({
          milestone: {
            name: this.nameTarget.value,
            criteria_attributes: [
              { subject: "year", operator: "in", ...this.draft },
            ],
          },
        }),
      });
      const { mark, icon, error } = await response.json();
      this.errorTarget.textContent = error ?? "";
      if (!mark) return false;

      this.naming = false;
      this.nameTarget.value = "";
      this.dispatch("added", { target: window, detail: { mark, icon } });
      if (this.hasAnchorTarget) this.#follow(mark.id);
      else if (mark.year) {
        this.#write({ year: mark.year, month: mark.month ?? 1 });
      }
      return true;
    } finally {
      this.adding = false;
    }
  }

  // A new milestone's date is its own, and changes nothing in the form.
  #pick(date, typing = null) {
    this.typing = typing;
    this.draft = this.#within(date);
    if (this.naming) this.#showDraft();
    else this.#write(this.draft);
  }

  #start() {
    this.typing = null;
    const option = this.#chosenOption;
    const { year, month } = option?.dataset ?? {};
    const now = new Date();
    this.draft = this.#within(
      this.#date ??
        (year
          ? { year: Number(year), month: Number(month) }
          : {
              year: now.getFullYear(),
              month: this.blankMonthValue || now.getMonth() + 1,
            }),
    );
    if (this.hasErrorTarget) this.errorTarget.textContent = "";
    this.#showDraft();
  }

  #panel(name) {
    for (const panel of this.panelTargets) {
      panel.hidden = panel.dataset.panel !== name;
    }
    if (this.hasNamingTarget) this.namingTarget.hidden = !this.naming;
    this.headingTarget.textContent =
      this.headingTarget.dataset[this.naming ? "milestone" : "month"];
    this.menuTarget.scrollTop = 0;
  }

  // A number being typed is left alone until it is done.
  #showDraft() {
    if (!this.draft || this.hasPickerTarget) return;

    const { year, month } = this.draft;
    const put = (input, value) => {
      if (input !== this.typing) input.value = value;
    };
    const slide = (slider, value) => {
      put(slider, value);
      const share = (slider.value - slider.min) / (slider.max - slider.min);
      slider.style.setProperty("--slider-fill", `${100 * share}%`);
    };
    put(this.yearInputTarget, year);
    slide(this.yearSliderTarget, year);
    for (const button of this.monthButtonTargets) {
      const number = Number(button.dataset.month);
      const count = this.#count({ year, month: number });
      button.ariaPressed = String(number === month);
      button.disabled =
        count < this.#parts(this.fromValue) ||
        count > this.#parts(this.toValue);
    }
    if (!this.birthYearValue) return;

    this.ageTextTarget.textContent = this.#ageWords(this.draft);
    if (!this.hasAgeInputTarget) return;

    this.dateTextTarget.textContent = this.#words(this.draft);
    put(this.ageInputTarget, year - this.birthYearValue);
    slide(this.ageSliderTarget, year - this.birthYearValue);
  }

  #follow(anchor) {
    const wrote = [
      this.#put(this.anchorTarget, anchor),
      this.hasEdgeTarget &&
        this.#put(
          this.edgeTarget,
          this.blankMonthValue === 12 ? "until" : "from",
        ),
      this.hasOffsetTarget && this.#put(this.offsetTarget, "0"),
      this.#putDate(null),
    ];
    this.#changed(wrote);
  }

  #write(date) {
    const wrote = [
      this.hasAnchorTarget && this.#put(this.anchorTarget, ""),
      this.#putDate(date && this.#within(date)),
    ];
    this.#changed(wrote);
  }

  #changed(wrote) {
    this.show();
    if (wrote.some(Boolean)) this.dispatch("changed");
  }

  // The month a year alone stands for is left out.
  #putDate(date) {
    if (this.hasDateTarget) {
      const text = date
        ? `${date.year}-${String(date.month).padStart(2, "0")}`
        : "";
      return this.#put(this.dateTarget, text);
    }
    const month =
      date && date.month !== this.blankMonthValue ? String(date.month) : "";
    return [
      this.#put(this.yearTarget, date ? String(date.year) : ""),
      this.hasMonthTarget && this.#put(this.monthTarget, month),
    ].some(Boolean);
  }

  // The event has the fields that go with this one follow it. One for each
  // choice, rather than each field, goes on to the form.
  #put(field, value) {
    if (field.value === value) return false;

    field.value = value;
    field.dispatchEvent(new Event("change"));
    return true;
  }

  get #anchor() {
    return this.hasAnchorTarget ? this.anchorTarget.value : "";
  }

  get #chosenOption() {
    return this.optionTargets.find(
      ({ dataset }) => dataset.anchor === this.#anchor,
    );
  }

  get #date() {
    if (this.#anchor) return null;
    if (this.hasDateTarget) {
      const [year, month] = this.dateTarget.value.split("-").map(Number);
      return year ? { year, month } : null;
    }
    const year = Number(this.yearTarget.value);
    if (!year) return null;

    const month = this.hasMonthTarget ? Number(this.monthTarget.value) : 0;
    return { year, month: month || this.blankMonthValue || 1 };
  }

  #atAge(age) {
    return {
      year: this.birthYearValue + age,
      month:
        this.birthMonthValue > 1
          ? this.birthMonthValue
          : this.blankMonthValue || 1,
    };
  }

  #count({ year, month }) {
    return year * 12 + month - 1;
  }

  #parts(text) {
    const [year, month] = text.split("-").map(Number);
    return this.#count({ year, month });
  }

  #within(date) {
    const first = this.#parts(this.fromValue);
    const last = this.#parts(this.toValue);
    const count = Math.min(Math.max(this.#count(date), first), last);
    return { year: Math.floor(count / 12), month: (count % 12) + 1 };
  }

  // "52" is an age, "2040" a year, and "Mar 2040", "3/2040" and "2040-03" months.
  #parse(text) {
    let date = null;
    const number = Number(text);
    if (/^\d{1,3}$/.test(text)) {
      if (this.birthYearValue && number <= 120) date = this.#atAge(number);
    } else if (/^\d{4}$/.test(text)) {
      date = { year: number, month: this.blankMonthValue || 1 };
    } else {
      const numbers = text.match(/^(\d{1,2})[/.-](\d{4})$/);
      const iso = text.match(/^(\d{4})[/.-](\d{1,2})$/);
      const named = text.match(/^(\p{L}{3,})\.?,?\s+(\d{4})$/u);
      if (numbers)
        date = { year: Number(numbers[2]), month: Number(numbers[1]) };
      else if (iso) date = { year: Number(iso[1]), month: Number(iso[2]) };
      else if (named) {
        const month = this.namesValue.findIndex((name) =>
          name.toLowerCase().startsWith(named[1]),
        );
        date = { year: Number(named[2]), month: month + 1 };
      }
    }
    if (!date || date.month < 1 || date.month > 12) return null;

    // One that can't be chosen isn't offered.
    return this.#count(date) === this.#count(this.#within(date)) ? date : null;
  }

  #words({ year, month }) {
    if (this.yearsOnlyValue) return String(year);

    return this.monthsValue[month - 1].replace("YEAR", year);
  }

  #ageWords({ year }) {
    if (!this.birthYearValue) return "";

    return this.wordsValue.age.replace("AGE", year - this.birthYearValue);
  }

  // A milestone, and the years from it.
  #wordsFor(name) {
    if (!this.hasEdgeTarget) return name;

    const { before, after, through } = this.wordsValue;
    const edge = this.edgeTarget.value;
    const years = Number(this.offsetTarget.value) + (edge === "after" ? 1 : 0);
    const [one, other] = years < 0 ? before : after;
    const count = Math.abs(years);
    const moment = count
      ? (count === 1 ? one : other).replace("COUNT", count)
      : "NAME";
    return (edge === "through" ? through : "MOMENT")
      .replace("MOMENT", moment)
      .replace("NAME", name);
  }

  #slot(option, name) {
    return option.querySelector(`[data-slot=${name}]`);
  }
}
