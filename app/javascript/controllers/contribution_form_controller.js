import { Controller } from "@hotwired/stimulus";

// Adds and removes what goes from an income into retirement accounts, and shows
// only what each one's account and limit use.
export default class extends Controller {
  static targets = ["list", "template", "contribution"];

  // `rules` is the kind of U.S. limit by account id, and `roth` the kinds of
  // account that the Roth choices are for.
  static values = { rules: Object, roth: Array };

  connect() {
    this.update();
  }

  add({ params }) {
    this.sequence = (this.sequence ?? 0) + 1;
    const html = this.templateTarget.innerHTML.replaceAll(
      "NEW_INDEX",
      Date.now() * 100 + this.sequence,
    );
    this.listTarget.insertAdjacentHTML("beforeend", html);

    const added = this.contributionTargets.at(-1);
    this.#field(added, "account").value = params.account;
    const limit = this.#field(added, "limit");
    limit.value = this.rulesValue[params.account] ? "us" : "none";
    this.update();
    this.dispatch("changed");
    added.scrollIntoView({ block: "nearest" });
  }

  // Kept in the form, hidden: a saved contribution is deleted by its flag.
  remove(event) {
    const contribution = event.target.closest(
      "[data-contribution-form-target='contribution']",
    );
    this.#field(contribution, "destroy").value = "1";
    this.update();
    this.dispatch("changed");
  }

  update() {
    for (const contribution of this.contributionTargets) {
      const gone = this.#field(contribution, "destroy").value === "1";
      contribution.hidden = gone;
      contribution.toggleAttribute(
        "data-plan-panel-gone",
        gone && contribution.dataset.added === "true",
      );
      this.#show(contribution);
    }
  }

  #show(contribution) {
    const rule = this.rulesValue[this.#field(contribution, "account").value];
    const limit = this.#field(contribution, "limit");
    const us = limit.querySelector("[value='us']");
    if (us) {
      us.disabled = !rule;
      us.hidden = !rule;
      if (!rule && limit.value === "us") limit.value = "none";
    }

    this.#field(contribution, "customLimit").hidden = limit.value !== "custom";
    for (const text of contribution.querySelectorAll("[data-limit-rule]")) {
      text.hidden = limit.value !== "us" || text.dataset.limitRule !== rule;
    }
    this.#field(contribution, "mechanics").hidden =
      !this.rothValue.includes(rule);

    const funding = this.#field(contribution, "funding");
    this.#field(contribution, "fundingHint").textContent =
      funding.selectedOptions[0].dataset.hint;
  }

  #field(contribution, name) {
    return contribution.querySelector(`[data-field='${name}']`);
  }
}
