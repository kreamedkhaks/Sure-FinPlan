import { Controller } from "@hotwired/stimulus";

const SNAP_PIXELS = 10;
const OFFSET_LIMIT = 30;

// When an item starts and ends: the handles of its timeline, and a menu for each
// end. The fields in the menus hold both; this shows that and writes to them.
//
// Places are 1 January of a year, and twelfths of one past it for the months, so
// an item that lasts through 2040 ends at 2041, which is also where one that ends
// just before a milestone in 2041 does.
export default class extends Controller {
  static targets = [
    "line",
    "span",
    "handle",
    "pin",
    "frequency",
    "when",
    "chosen",
    "chosenIcon",
    "dateIcon",
    "options",
    "option",
    "age",
  ];

  static values = {
    first: Number,
    last: Number,
    birthYear: Number,
    birthMonth: Number,
    marks: Array,
    text: String,
    months: Array,
    never: String,
    words: Object,
    milestonesUrl: String,
  };

  connect() {
    this.show();
  }

  // Any field that decides either end was changed.
  show() {
    const start = this.#place("start");
    const end = this.#ends ? this.#place("end") : null;

    for (const handle of this.handleTargets) {
      const place = handle.dataset.side === "start" ? start : end;
      handle.hidden = place === null;
      if (place === null) continue;

      handle.style.left = `${this.#percent(place)}%`;
      handle.ariaValueNow = this.#date(handle.dataset.side, place).year;
      handle.ariaValueText = this.#words(handle.dataset.side, place);
    }
    if (this.hasSpanTarget) {
      const from = start === null ? 0 : this.#percent(start);
      this.spanTarget.style.left = `${from}%`;
      this.spanTarget.style.width =
        start === null || end === null
          ? "0"
          : `${Math.max(0, this.#percent(end) - from)}%`;
    }
    for (const text of this.whenTargets) {
      const { side } = text.dataset;
      const place = side === "start" ? start : end;
      if (place !== null) text.textContent = this.#words(side, place);
      else text.textContent = side === "start" ? this.neverValue : "";
    }
    this.#showChosen("start", start);
    this.#showChosen("end", end);
  }

  // From an end's menu: a milestone, or without one now or the end of the plan.
  choose({ currentTarget }) {
    this.#follow(currentTarget.dataset.side, currentTarget.dataset.anchor);
  }

  // A year typed in takes the milestone's place.
  dated({ currentTarget }) {
    if (!currentTarget.value) return;

    this.#write(this.#fields(currentTarget.dataset.side).anchor, "");
  }

  aged({ currentTarget }) {
    if (!currentTarget.value || !currentTarget.validity.valid) return;

    const { anchor, year, month } = this.#fields(currentTarget.dataset.side);
    this.#write(anchor, "");
    this.#write(
      year,
      String(this.birthYearValue + Number(currentTarget.value)),
    );
    const born = this.birthMonthValue;
    this.#write(month, born > 1 ? String(born) : "");
    this.#changed();
    this.dispatch("settled");
  }

  // Saved at once, as the plan's own, and then followed.
  async addMilestone({ currentTarget }) {
    const form = currentTarget.closest("[data-new-milestone]");
    const field = (name) => form.querySelector(`[data-new="${name}"]`);
    if (this.adding) return;

    this.adding = true;
    try {
      const response = await fetch(this.milestonesUrlValue, {
        method: "POST",
        headers: {
          Accept: "application/json",
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector("[name='csrf-token']")
            ?.content,
        },
        body: JSON.stringify({
          milestone: {
            name: field("name").value,
            criteria_attributes: [
              {
                subject: "year",
                operator: "in",
                year: field("year").value,
                month: field("month").value,
              },
            ],
          },
        }),
      });
      const { mark, icon, error } = await response.json();
      field("error").textContent = error ?? "";
      if (!mark) return;

      this.#include(mark, icon);
      field("name").value = field("year").value = "";
      form.open = false;
      this.#follow(form.dataset.newMilestone, mark.id);
      this.application
        .getControllerForElementAndIdentifier(
          form.closest("[data-controller~='DS--popover']"),
          "DS--popover",
        )
        .close({});
    } finally {
      this.adding = false;
    }
  }

  grab(event) {
    event.preventDefault();
    this.held = event.currentTarget;
    this.held.focus({ preventScroll: true });
    this.held.setPointerCapture(event.pointerId);
  }

  drag(event) {
    if (!this.held) return;

    const box = this.lineTarget.getBoundingClientRect();
    const pixels = event.clientX - box.left;
    const near = this.#reached
      .map((mark) => ({
        mark,
        away: Math.abs((this.#percent(mark.from) / 100) * box.width - pixels),
      }))
      .filter(({ away }) => away <= SNAP_PIXELS)
      .sort((one, other) => one.away - other.away)[0];
    const place = Math.round(
      this.firstValue + (pixels / box.width) * this.#years,
    );

    this.#move(this.held.dataset.side, place, near?.mark);
  }

  drop() {
    if (!this.held) return;

    this.held = null;
    this.dispatch("settled");
  }

  // Beside a milestone, an arrow moves it by whole years from there.
  nudge(event) {
    const by = { ArrowLeft: -1, ArrowDown: -1, ArrowRight: 1, ArrowUp: 1 }[
      event.key
    ];
    if (!by) return;

    event.preventDefault();
    const { side } = event.currentTarget.dataset;
    const { anchor, offset } = this.#fields(side);
    if (anchor.value) {
      const moved = Number(offset.value) + by;
      if (Math.abs(moved) > OFFSET_LIMIT) return;

      this.#write(offset, String(moved));
      this.#changed();
    } else {
      this.#move(side, this.#place(side) + by);
    }
  }

  get #reached() {
    return this.marksValue.filter((mark) => mark.from !== null);
  }

  get #years() {
    return this.lastValue + 1 - this.firstValue;
  }

  // Whether it ends at all: a one-off is over at once, unless it comes round.
  get #ends() {
    return this.frequencyTarget.value !== "once";
  }

  #move(side, wanted, mark = null) {
    const first = this.firstValue;
    const end = this.lastValue + 1;
    const other = this.#ends
      ? this.#place(side === "start" ? "end" : "start")
      : null;
    // It keeps a year between its ends, or what it has when that is less.
    const gap =
      other === null ? 1 : Math.min(1, Math.abs(other - this.#place(side)));
    let place = mark ? mark.from : Math.min(Math.max(wanted, first), end);
    if (side === "start") place = Math.min(place, (other ?? end) - gap);
    else place = Math.max(place, (other ?? first) + gap);

    const tied = mark && place === mark.from;
    const { anchor, edge, offset, year, month } = this.#fields(side);
    const open = side === "start" ? place <= first : place >= end;
    const date = open ? { year: "", month: "" } : this.#date(side, place);
    const wrote = [
      this.#write(anchor, tied ? mark.id : ""),
      tied
        ? this.#write(edge, side === "start" ? "from" : "until")
        : this.#write(year, String(date.year)),
      this.#write(month, tied ? "" : String(date.month)),
      tied && this.#write(year, ""),
      tied && this.#write(offset, "0"),
    ];
    if (wrote.some(Boolean)) this.#changed();
  }

  #changed() {
    this.show();
    this.dispatch("changed");
  }

  // The plan's own milestones, by the id the field holds. Null when it waits on
  // one the plan never reaches; an end that does runs on.
  #place(side) {
    const { anchor, edge, offset, year, month } = this.#fields(side);
    if (!anchor.value) {
      const isStart = side === "start";
      if (!Number(year.value))
        return isStart ? this.firstValue : this.lastValue + 1;

      const months = isStart
        ? (Number(month.value) || 1) - 1
        : Number(month.value) || 12;
      return Number(year.value) + months / 12;
    }

    const mark = this.#reached.find(({ id }) => id === anchor.value);
    if (!mark) return side === "start" ? null : this.lastValue + 1;

    const from = { after: mark.from + 1, through: mark.year + 1 }[edge.value];
    return (from ?? mark.from) + Number(offset.value);
  }

  // What an end's button says, and which of its menu's choices that is.
  #showChosen(side, place) {
    const { anchor, edge, offset, year, month } = this.#fields(side);
    const mark = this.marksValue.find(({ id }) => id === anchor.value);
    const dated = !mark && year.value !== "";
    const option = this.optionTargets.find(
      ({ dataset }) => dataset.side === side && dataset.anchor === anchor.value,
    );
    for (const one of this.optionTargets) {
      if (one.dataset.side === side) {
        one.ariaPressed = String(one === option && !dated);
      }
    }

    const button = this.chosenTargets.find((one) => one.dataset.side === side);
    const words = this.wordsValue;
    if (mark) {
      const years = Number(offset.value) + (edge.value === "after" ? 1 : 0);
      const [one, other] = years < 0 ? words.before : words.after;
      const count = Math.abs(years);
      const moment = count
        ? (count === 1 ? one : other).replace("COUNT", count)
        : "NAME";
      button.textContent = (edge.value === "through" ? words.through : "MOMENT")
        .replace("MOMENT", moment)
        .replace("NAME", mark.name);
    } else if (dated) {
      button.textContent = month.value
        ? this.monthsValue[month.value - 1].replace("YEAR", year.value)
        : year.value;
    } else {
      button.textContent = words[side];
    }

    const icon = this.chosenIconTargets.find(
      (one) => one.dataset.side === side,
    );
    const from = dated
      ? this.dateIconTargets[0]
      : option?.querySelector("[data-slot=icon]");
    if (from) icon.replaceChildren(...from.cloneNode(true).childNodes);

    for (const field of this.ageTargets) {
      if (field.dataset.side !== side || field === document.activeElement) {
        continue;
      }
      field.value =
        place === null
          ? ""
          : this.#date(side, place).year - this.birthYearValue;
    }
  }

  #follow(side, milestone) {
    const { anchor, edge, offset, year, month } = this.#fields(side);
    this.#write(anchor, milestone);
    this.#write(edge, side === "start" ? "from" : "until");
    this.#write(offset, "0");
    this.#write(year, "");
    this.#write(month, "");
    this.#changed();
    this.dispatch("settled");
  }

  // A milestone added just now, in both menus and on the line. Its icon is the
  // server's own markup.
  #include(mark, icon) {
    this.marksValue = [...this.marksValue, mark];
    for (const list of this.optionsTargets) {
      const option = list.lastElementChild.cloneNode(true);
      option.dataset.anchor = mark.id;
      const slot = (name) => option.querySelector(`[data-slot=${name}]`);
      slot("icon").innerHTML = icon;
      slot("icon").classList.replace("bg-success", "bg-planning");
      slot("name").textContent = mark.name;
      slot("date").textContent = this.#monthOf(mark);
      list.append(option);
    }
    if (!this.hasPinTarget || mark.from === null) return;

    const pin = this.pinTarget.content.firstElementChild.cloneNode(true);
    pin.style.left = `${this.#percent(mark.from)}%`;
    pin.title = `${mark.name}, ${this.#monthOf(mark)}`;
    pin.querySelector("[data-slot=icon]").innerHTML = icon;
    this.lineTarget.insertBefore(pin, this.pinTarget);
  }

  #monthOf({ year, month }) {
    if (!year) return this.wordsValue.never;

    return month > 1
      ? this.monthsValue[month - 1].replace("YEAR", year)
      : String(year);
  }

  #percent(place) {
    const share = ((place - this.firstValue) / this.#years) * 100;
    return Math.min(Math.max(share, 0), 100);
  }

  // The year it starts in at a place, or the last it is in for one that ends
  // there. The month is blank for the first of a year to start in, and for the
  // last to end in.
  #date(side, place) {
    const count = Math.round(place * 12) - (side === "start" ? 0 : 1);
    const month = (count % 12) + 1;
    return {
      year: Math.floor(count / 12),
      month: month === (side === "start" ? 1 : 12) ? "" : month,
    };
  }

  #words(side, place) {
    const { year, month } = this.#date(side, place);
    const date = month ? this.monthsValue[month - 1] : "YEAR";
    return this.textValue
      .replace("YEAR", date.replace("YEAR", year))
      .replace("AGE", year - this.birthYearValue);
  }

  #fields(side) {
    const named = (name) =>
      this.element.querySelector(
        `[name="retirement_plan_stream[${side}_${name}]"]`,
      );
    return {
      anchor: named("anchor"),
      edge: named("edge"),
      offset: named("offset_years"),
      year: named("year"),
      month: named("month"),
    };
  }

  // The event has the fields that go with this one shown or hidden.
  #write(field, value) {
    if (field.value === value) return false;

    field.value = value;
    field.dispatchEvent(new Event("change"));
    return true;
  }
}
