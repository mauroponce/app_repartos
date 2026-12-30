import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["bar", "count", "checkbox", "inputs", "all"]

  toggleAll(event) {
    this.checkboxTargets.forEach((checkbox) => {
      if (!checkbox.closest("tr")?.hidden) checkbox.checked = event.target.checked
    })
    this.toggle()
  }

  toggle() {
    const selected = this.checkboxTargets.filter((cb) => {
      if (cb.closest("tr")?.hidden) cb.checked = false
      return cb.checked
    })
    if (!this.hasBarTarget) return

    this.barTarget.hidden = selected.length === 0
    if (this.hasCountTarget) {
      this.countTarget.textContent = `${selected.length} ${selected.length === 1 ? "visita" : "visitas"}`
    }
    if (this.hasAllTarget) {
      const visible = this.checkboxTargets.filter((cb) => !cb.closest("tr")?.hidden)
      this.allTarget.checked = visible.length > 0 && visible.every((cb) => cb.checked)
      this.allTarget.indeterminate = selected.length > 0 && !this.allTarget.checked
    }
    if (this.hasInputsTarget) {
      this.inputsTarget.innerHTML = ""
      selected.forEach((cb) => {
        const input = document.createElement("input")
        input.type = "hidden"
        input.name = "stop_ids[]"
        input.value = cb.value
        this.inputsTarget.appendChild(input)
      })
    }
  }

  clear() {
    this.checkboxTargets.forEach((cb) => { cb.checked = false })
    this.toggle()
  }
}
