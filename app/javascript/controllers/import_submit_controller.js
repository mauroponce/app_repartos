import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  submit(event) {
    if (this.submitted) {
      event.preventDefault()
      return
    }
    this.submitted = true
    const button = this.element.querySelector('button[type="submit"], input[type="submit"]')
    if (button) {
      button.disabled = true
      if (button.tagName === "BUTTON") button.textContent = "Confirmando…"
      else button.value = "Confirmando…"
    }
  }
}
