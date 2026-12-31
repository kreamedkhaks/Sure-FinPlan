import { Controller } from "@hotwired/stimulus";

// Asks the turbo frame it is in for its next part as soon as it arrives, for an
// answer that takes a server several requests.
export default class extends Controller {
  static values = { url: String };

  connect() {
    const frame = this.element.closest("turbo-frame");
    if (frame.src === new URL(this.urlValue, document.baseURI).href) {
      frame.reload();
    } else {
      frame.src = this.urlValue;
    }
  }
}
