import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  open(event) {
    if (event.target.closest("a, button, input, label, select, textarea")) return
    this.element.querySelector("a[data-turbo-frame='drawer']")?.click()
  }
}
