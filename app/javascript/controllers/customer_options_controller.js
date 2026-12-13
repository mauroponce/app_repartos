import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["summary", "mode", "preferred", "window"]

  connect() {
    this.openInvalid = event => { event.target.closest("details").open = true }
    this.element.addEventListener("invalid", this.openInvalid, true)
    this.change()
  }

  disconnect() {
    this.element.removeEventListener("invalid", this.openInvalid, true)
  }

  change() {
    for (const [mode, group] of [["preferred", this.preferredTarget], ["window", this.windowTarget]]) {
      group.hidden = this.modeTarget.value !== mode
      for (const field of group.querySelectorAll("input[type=time]")) {
        // Keep blank fields enabled so switching modes clears the previous value on the server.
        if (group.hidden && field.value) {
          field.dataset.previous = field.value
          field.value = ""
        } else if (!group.hidden && !field.value && field.dataset.previous) {
          field.value = field.dataset.previous
          delete field.dataset.previous
        }
        field.required = !group.hidden
      }
    }
    this.refresh()
  }

  refresh() {
    const preferred = this.preferredTarget.querySelector("input").value
    const [start, end] = this.windowTarget.querySelectorAll("input")
    end.setCustomValidity(start.value && end.value && end.value <= start.value ? "La hora de fin debe ser posterior al inicio." : "")
    this.summaryTarget.textContent = preferred ? `Preferida · ${preferred}` :
      start.value && end.value ? `${start.value} – ${end.value}` :
      this.modeTarget.selectedOptions[0].textContent
  }
}
