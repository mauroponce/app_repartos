import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["bar", "count", "checkbox", "inputs"]

  toggle() {
    const selected = this.checkboxTargets.filter((cb) => cb.checked)
    if (!this.hasBarTarget) return

    this.barTarget.hidden = selected.length === 0
    if (this.hasCountTarget) {
      this.countTarget.textContent = `${selected.length} sel.`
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
