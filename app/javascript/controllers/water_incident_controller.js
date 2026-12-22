import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["route", "stop", "cause"]

  connect() { this.filterStops() }

  filterStops() {
    const routeId = this.routeTarget.value
    for (const option of this.stopTarget.options) {
      option.hidden = option.value !== "" && option.dataset.routeId !== routeId
    }
    if (this.stopTarget.selectedOptions[0]?.hidden) this.stopTarget.value = ""
    const category = this.stopTarget.value === "" ? "route" : "visit"
    for (const option of this.causeTarget.options) {
      option.hidden = option.value !== "" && (category === "route" ? option.dataset.category !== "route" : option.dataset.category === "route")
    }
    if (this.causeTarget.selectedOptions[0]?.hidden) this.causeTarget.value = ""
  }
}
