import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  // "account" is the checkbox that picks the account, where the form has one.
  // A form that only adds one kind of account passes it as `type` and has no
  // type field.
  static targets = ["subtypeContainer", "account"]
  static values = { accountId: String, type: String }

  connect() {
    // Show initial subtype dropdown based on current selection
    this.updateSubtype()
  }

  updateSubtype() {
    const selectedType = this.selectedType

    this.subtypeContainerTarget.querySelectorAll('.subtype-select').forEach((wrapper) => {
      const shown = wrapper.dataset.type === selectedType
      wrapper.classList.toggle('hidden', !shown)
      wrapper.style.removeProperty('display')

      const field = wrapper.querySelector('select, input[type="hidden"]')
      if (!field) return

      // Only the shown field is submitted, and only it can block the form
      if (shown) {
        if (!field.name) field.setAttribute('name', field.dataset.fieldName || `account_subtypes[${this.accountIdValue}]`)
      } else {
        if (field.name) field.dataset.fieldName = field.name
        field.removeAttribute('name')
      }
      if (field.dataset.requiredSubtype) field.required = shown && this.accountPicked
    })
  }

  get selectedType() {
    const field = this.element.querySelector('select[name^="account_types"], input[name^="account_types"], select[data-account-type]')
    return field ? field.value : this.typeValue
  }

  get accountPicked() {
    return !this.hasAccountTarget || this.accountTarget.checked
  }

  clearWarning(event) {
    // When user selects a subtype value, clear all warning styling
    const select = event.target
    if (select.value) {
      // Clear the subtype dropdown warning
      const warningContainer = select.closest('.ring-2')
      if (warningContainer) {
        warningContainer.classList.remove('ring-2', 'ring-warning/50', 'rounded-md', 'p-2', '-m-2')
        const warningText = warningContainer.querySelector('.text-warning')
        if (warningText) {
          warningText.remove()
        }
      }

      // Clear the parent card's warning border
      const card = this.element.closest('.border-2.border-warning')
      if (card) {
        card.classList.remove('border-2', 'border-warning', 'bg-warning/5')
        card.classList.add('border', 'border-primary')
      }
    }
  }
}
