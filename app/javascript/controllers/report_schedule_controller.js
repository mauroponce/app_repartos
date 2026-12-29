import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["day"]

  frequencyChanged(event) {
    if (event.target.value !== "weekly") return
    const selected = this.dayTargets.filter((day) => day.checked)
    selected.slice(1).forEach((day) => { day.checked = false })
  }
}
