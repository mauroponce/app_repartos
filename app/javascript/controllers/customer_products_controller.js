import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["usualRows", "usualTemplate"]

  addUsual() { this.usualRowsTarget.append(this.usualTemplateTarget.content.cloneNode(true)) }
  remove(event) { event.currentTarget.closest('[data-customer-products-target="row"]').remove() }

  updateQuantity(event) {
    const row = event.currentTarget.closest('[data-customer-products-target="row"]')
    const input = row.querySelector('input[type="number"]')
    if (input) input.readOnly = false
  }
}
