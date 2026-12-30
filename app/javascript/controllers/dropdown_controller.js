import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["menu", "button"]

  connect() {
    this.boundClose = this.closeOnOutsideClick.bind(this)
    this.boundKeydown = this.closeOnEscape.bind(this)
    this.close()
    document.addEventListener("click", this.boundClose)
    document.addEventListener("keydown", this.boundKeydown)
  }

  disconnect() {
    document.removeEventListener("click", this.boundClose)
    document.removeEventListener("keydown", this.boundKeydown)
  }

  toggle(event) {
    event.stopPropagation()
    const isHidden = this.menuTarget.classList.contains("hidden")
    this.closeAllOtherMenus()
    if (isHidden) {
      this.menuTarget.classList.remove("hidden")
      this.positionMenu()
      this.buttonTarget.setAttribute("aria-expanded", "true")
    } else {
      this.close()
    }
  }

  positionMenu() {
    const rect = this.buttonTarget.getBoundingClientRect()
    const menuHeight = this.menuTarget.offsetHeight
    const spaceBelow = window.innerHeight - rect.bottom

    this.menuTarget.style.right = `${window.innerWidth - rect.right}px`
    if (spaceBelow < menuHeight + 8 && rect.top > menuHeight + 8) {
      this.menuTarget.style.top = "auto"
      this.menuTarget.style.bottom = `${window.innerHeight - rect.top + 4}px`
    } else {
      this.menuTarget.style.bottom = "auto"
      this.menuTarget.style.top = `${rect.bottom + 4}px`
    }
  }

  close() {
    this.menuTarget.classList.add("hidden")
    if (this.hasButtonTarget) {
      this.buttonTarget.setAttribute("aria-expanded", "false")
    }
  }

  closeOnOutsideClick(event) {
    if (!this.element.contains(event.target)) {
      this.close()
    }
  }

  closeOnEscape(event) {
    if (event.key === "Escape") {
      this.close()
    }
  }

  closeAllOtherMenus() {
    document.querySelectorAll("[data-controller~='dropdown']").forEach((el) => {
      if (el !== this.element) {
        const menu = el.querySelector("[data-dropdown-target='menu']")
        const btn = el.querySelector("[data-dropdown-target='button']")
        if (menu) menu.classList.add("hidden")
        if (btn) btn.setAttribute("aria-expanded", "false")
      }
    })
  }
}
