import { Controller } from "@hotwired/stimulus";
import { normalizeSearch } from "utils/normalize_search";

// Narrows what can be added to a plan to what is searched for, by its name or
// its group's. A group with nothing left goes too.
export default class extends Controller {
  static targets = ["input", "group", "choice", "empty"];

  filter() {
    const query = normalizeSearch(this.inputTarget.value.trim());
    for (const choice of this.choiceTargets) {
      choice.hidden = !normalizeSearch(choice.dataset.name).includes(query);
    }
    for (const group of this.groupTargets) {
      group.hidden = !this.choiceTargets.some(
        (choice) => !choice.hidden && group.contains(choice),
      );
    }
    this.emptyTarget.hidden = this.groupTargets.some((group) => !group.hidden);
  }
}
