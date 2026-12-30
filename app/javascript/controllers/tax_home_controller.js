import { Controller } from "@hotwired/stimulus";

// Offers the cities and counties of the state someone lives in, where any can
// tax them, and asks for the rate of one that isn't listed.
export default class extends Controller {
  static targets = ["state", "local", "place", "note", "rate"];

  connect() {
    this.places = [...this.placeTarget.options];
    this.update();
  }

  // The list is whole again for the next visit to a cached page.
  disconnect() {
    const chosen = this.placeTarget.value;
    this.placeTarget.replaceChildren(...this.places);
    this.placeTarget.value = chosen;
  }

  update() {
    if (!this.places) return;

    const state = this.stateTarget.value;
    const chosen = this.placeTarget.value;
    const offered = this.places.filter(
      ({ dataset }) => !dataset.state || dataset.state === state,
    );
    this.placeTarget.replaceChildren(...offered);
    this.placeTarget.value = offered.some(({ value }) => value === chosen)
      ? chosen
      : "";

    this.localTarget.hidden = offered.length < 2;
    for (const note of this.noteTargets) {
      note.hidden = note.dataset.state !== state;
    }
    this.rateTarget.hidden = !this.placeTarget.value.endsWith("/elsewhere");
  }
}
