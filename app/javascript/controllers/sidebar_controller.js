import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["toggleBtn"]

  connect() {
    if (localStorage.getItem("rutahoy:slim") === "1") {
      document.body.classList.add("slim")
    }
    this.#syncToggleButton()
  }

  toggle() {
    document.body.classList.toggle("slim")
    localStorage.setItem("rutahoy:slim", document.body.classList.contains("slim") ? "1" : "0")
    this.#syncToggleButton()
    window.dispatchEvent(new Event("resize"))
  }

  #syncToggleButton() {
    if (!this.hasToggleBtnTarget) return
    const slim = document.body.classList.contains("slim")
    const label = slim ? "Expandir menú" : "Contraer menú"
    this.toggleBtnTarget.title = label
    this.toggleBtnTarget.setAttribute("aria-label", label)
    const use = this.toggleBtnTarget.querySelector("use")
    if (use) {
      use.setAttribute("href", slim ? "#ic-PanelLeftOpen" : "#ic-PanelLeftClose")
    }
  }
}
