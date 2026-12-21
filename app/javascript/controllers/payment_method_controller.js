import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "amount", "method" ]

  connect() {
    this.update()
  }

  update() {
    const positive = Number(this.amountTarget.value) > 0
    this.methodTarget.required = positive
    if (!positive) this.methodTarget.value = ""
  }
}
