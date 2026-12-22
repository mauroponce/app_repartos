import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["type", "water"]

  connect() { this.toggle() }

  toggle() {
    this.waterTarget.hidden = this.typeTarget.value !== "water_delivery"
  }
}
