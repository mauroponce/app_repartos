import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["enabled", "options"]

  connect() { this.toggle() }

  toggle() {
    const enabled = this.enabledTarget.checked
    this.optionsTarget.hidden = !enabled
    this.optionsTarget.querySelectorAll("input").forEach((input) => { input.disabled = !enabled })
  }
}
