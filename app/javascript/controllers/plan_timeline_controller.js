import { Controller } from "@hotwired/stimulus";

const SNAP_PIXELS = 10;
const OFFSET_LIMIT = 30;

// When an item starts and ends, as the handles of its timeline. The fields in the
// menu of each end hold both; this shows that and writes to them.
//
// Places are 1 January of a year, and twelfths of one past it for the months, so
// an item that lasts through 2040 ends at 2041, which is also where one that ends
// just before a milestone in 2041 does.
export default class extends Controller {
  static targets = ["line", "span", "handle", "pin", "frequency", "when"];

  static values = {
    first: Number,
    last: Number,
    birthYear: Number,
    marks: Array,
    text: String,
    months: Array,
    never: String,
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
  }

  // A milestone added just now, on the line. Its icon is the server's own markup.
  include({ detail: { mark, icon } }) {
    this.marksValue = [...this.marksValue, mark];
    if (!this.hasPinTarget || mark.from === null) return;

    const pin = this.pinTarget.content.firstElementChild.cloneNode(true);
    pin.style.left = `${this.#percent(mark.from)}%`;
    pin.title = `${mark.name}, ${this.#monthOf(mark)}`;
    pin.querySelector("[data-slot=icon]").innerHTML = icon;
    this.lineTarget.insertBefore(pin, this.pinTarget);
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

  #monthOf({ year, month }) {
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
