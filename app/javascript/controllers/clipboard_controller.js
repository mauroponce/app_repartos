import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "status" ]
  static values = { value: String }

  async copy() {
    try {
      await navigator.clipboard.writeText(this.valueValue)
      this.statusTarget.textContent = "Enlace copiado"
    } catch {
      this.statusTarget.textContent = "No se pudo copiar. Seleccioná el enlace y copialo manualmente."
    }
  }
}
