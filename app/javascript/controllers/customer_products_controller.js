import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["usualRows", "usualTemplate", "priceRows", "priceTemplate"]

  addUsual() { this.usualRowsTarget.append(this.usualTemplateTarget.content.cloneNode(true)) }
  addPrice() { this.priceRowsTarget.append(this.priceTemplateTarget.content.cloneNode(true)) }
  remove(event) { event.currentTarget.closest('[data-customer-products-target="row"]').remove() }

  updatePrice(event) {
    const row = event.currentTarget.closest('[data-customer-products-target="row"]')
    const general = row.querySelector('[data-customer-products-target="generalPrice"]')
    if (general) general.textContent = event.currentTarget.selectedOptions[0]?.dataset.price || "Sin configurar"
    const input = row.querySelector('input[type="number"]')
    if (input) input.readOnly = false
  }
}
