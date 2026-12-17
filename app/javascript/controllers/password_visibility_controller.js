import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "checkbox"]

  connect() {
    this.sync()
  }

  toggle() {
    this.sync()
  }

  sync() {
    if (!this.hasInputTarget || !this.hasCheckboxTarget) return
    this.inputTarget.type = this.checkboxTarget.checked ? "text" : "password"
  }
}
