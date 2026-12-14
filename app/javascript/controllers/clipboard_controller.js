import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "status", "manual" ]
  static values = { value: String, successMessage: { type: String, default: "Enlace copiado" } }

  async copy() {
    try {
      await navigator.clipboard.writeText(this.valueValue)
      this.statusTarget.textContent = this.successMessageValue
      if (this.hasManualTarget) this.manualTarget.hidden = true
    } catch {
      this.statusTarget.textContent = this.hasManualTarget ?
        "No se pudo copiar. Seleccioná el texto y copialo manualmente." :
        "No se pudo copiar. Seleccioná el enlace y copialo manualmente."
      if (this.hasManualTarget) {
        this.manualTarget.value = this.valueValue
        this.manualTarget.hidden = false
        this.manualTarget.select()
      }
    }
  }

  dismiss() {
    this.element.remove()
  }
}
