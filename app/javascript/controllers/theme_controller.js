import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["label"]

  connect() {
    this.syncLabel()
  }

  toggle() {
    const next = document.documentElement.dataset.theme === "dark" ? "light" : "dark"
    document.documentElement.dataset.theme = next
    localStorage.setItem("rutahoy:theme", next)
    this.syncLabel()
    window.dispatchEvent(new CustomEvent("rutahoy:theme-changed", { detail: { theme: next } }))
  }

  syncLabel() {
    if (!this.hasLabelTarget) return
    const dark = document.documentElement.dataset.theme === "dark"
    this.labelTarget.textContent = dark ? "Modo claro" : "Modo oscuro"
  }
}
