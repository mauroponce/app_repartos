import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["selector", "newName"]

  connect() { this.sync() }

  sync() {
    if (!this.hasSelectorTarget) return
    const selected = this.selectorTarget.value
    if (this.hasNewNameTarget) {
      this.newNameTarget.hidden = selected !== "__new__"
      const input = this.newNameTarget.querySelector("input")
      input.disabled = selected !== "__new__"
      input.required = selected === "__new__"
    }
  }
}
