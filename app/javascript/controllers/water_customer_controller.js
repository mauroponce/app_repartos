import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["existing", "amount"]

  connect() { this.sync() }

  sync() {
    if (!this.hasExistingTarget) return
    const existing = this.element.querySelector('input[name="water_incorporation"]:checked')?.value === "existing"
    const account = ["debt", "credit"].includes(this.element.querySelector('[name="water_account_status"]')?.value)
    this.existingTarget.hidden = !existing
    this.amountTarget.hidden = !(existing && account)
    this.amountTarget.querySelectorAll("input").forEach(input => {
      input.disabled = !(existing && account)
      input.required = existing && account
    })
  }
}
