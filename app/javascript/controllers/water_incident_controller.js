import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["route", "stop", "cause", "photoInput", "photoPreview"]

  connect() { if (this.hasRouteTarget && this.hasStopTarget) this.filterStops() }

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

  photoChanged() {
    const file = this.photoInputTarget.files?.[0]
    this.photoPreviewTarget.replaceChildren()
    this.photoPreviewTarget.hidden = !file
    if (!file) return

    const url = URL.createObjectURL(file)
    const image = document.createElement("img")
    image.src = url
    image.alt = "Vista previa de la foto"
    image.className = "ix-photo mt-2"
    image.onload = () => URL.revokeObjectURL(url)
    this.photoPreviewTarget.appendChild(image)
  }
}
