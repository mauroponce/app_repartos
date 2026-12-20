import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { delay: { type: Number, default: 5000 } }

  connect() {
    this.timeout = setTimeout(() => {
      this.element.classList.add("is-leaving")
      this.removalTimeout = setTimeout(() => this.element.remove(), 260)
    }, this.delayValue)
  }

  disconnect() {
    clearTimeout(this.timeout)
    clearTimeout(this.removalTimeout)
  }
}
