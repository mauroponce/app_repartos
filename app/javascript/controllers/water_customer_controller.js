import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["existing", "containers", "amount"]

  connect() { this.sync() }

  sync() {
    if (!this.hasExistingTarget) return
    const existing = this.element.querySelector('input[name="water_incorporation"]:checked')?.value === "existing"
    const containers = this.element.querySelector('[name="water_containers_status"]')?.value === "known"
    const account = ["debt", "credit"].includes(this.element.querySelector('[name="water_account_status"]')?.value)
    this.existingTarget.hidden = !existing
    this.containersTarget.hidden = !(existing && containers)
    this.amountTarget.hidden = !(existing && account)
    this.containersTarget.querySelectorAll("input").forEach(input => input.disabled = !(existing && containers))
    this.amountTarget.querySelectorAll("input").forEach(input => {
      input.disabled = !(existing && account)
      input.required = existing && account
    })
  }

  increment(event) { this.changeCounter(event, 1) }
  decrement(event) { this.changeCounter(event, -1) }

  changeCounter(event, delta) {
    const input = event.currentTarget.parentElement.querySelector("input[data-water-counter]")
    input.value = Math.max(0, (parseInt(input.value, 10) || 0) + delta)
    input.dispatchEvent(new Event("input", { bubbles: true }))
  }
}
