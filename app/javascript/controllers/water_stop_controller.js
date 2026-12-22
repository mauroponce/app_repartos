import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["customer", "planned20", "planned12"]

  customerChanged() {
    const selected = this.customerTarget.selectedOptions[0]
    if (this.hasPlanned20Target) this.planned20Target.value = selected?.dataset.water20l || 0
    if (this.hasPlanned12Target) this.planned12Target.value = selected?.dataset.water12l || 0
  }
}
