import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { stateKey: String }

  connect() {
    try { this.element.classList.toggle("collapsed", sessionStorage.getItem(this.stateKeyValue) === "collapsed") } catch { /* Storage is optional. */ }
    this.updateToggle()
  }
  reset() { this.element.classList.remove("menu-open") }
  toggle() {
    const collapsed = this.element.classList.toggle("collapsed")
    try { sessionStorage.setItem(this.stateKeyValue, collapsed ? "collapsed" : "expanded") } catch { /* Storage is optional. */ }
    this.updateToggle()
  }
  mobile() { this.element.classList.toggle("menu-open") }
  updateToggle() {
    const button = this.element.querySelector(".sidebar .collapse")
    if (!button) return
    const collapsed = this.element.classList.contains("collapsed")
    button.setAttribute("aria-label", collapsed ? "Expandir menú" : "Contraer menú")
    button.setAttribute("aria-expanded", String(!collapsed))
    button.title = collapsed ? "Expandir menú" : "Contraer menú"
    button.querySelector("use")?.setAttribute("href", collapsed ? "#ic-PanelLeftOpen" : "#ic-PanelLeftClose")
  }
}
