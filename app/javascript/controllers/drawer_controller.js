import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "frame", "mobileNav", "mobileNavButton"]

  connect() {
    this.beforeCache = () => {
      document.querySelectorAll("dialog[open]").forEach((dialog) => dialog.close())
      document.querySelectorAll("[popover]:popover-open").forEach((popover) => popover.hidePopover())
      document.querySelectorAll("[data-dropdown-target='menu']").forEach((menu) => menu.classList.add("hidden"))
      document.querySelectorAll("[data-dropdown-target='button']").forEach((button) => button.setAttribute("aria-expanded", "false"))
    }
    document.addEventListener("turbo:before-cache", this.beforeCache)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.beforeCache)
  }

  toggleMobileNav() {
    if (!this.hasMobileNavTarget) return
    const isHidden = this.mobileNavTarget.classList.toggle("hidden")
    if (this.hasMobileNavButtonTarget) {
      this.mobileNavButtonTarget.setAttribute("aria-expanded", String(!isHidden))
    }
  }

  open() {
    if (this.hasFrameTarget && this.frameTarget.innerHTML.trim() === "") return
    if (this.hasDialogTarget && !this.dialogTarget.open) {
      this.dialogTarget.showModal()
      if (this.hasFrameTarget) this.frameTarget.querySelector('[data-drawer-autofocus="true"]')?.focus()
    }
  }

  close() {
    if (this.hasDialogTarget && this.dialogTarget.open) {
      this.dialogTarget.close()
    }
    if (this.hasFrameTarget) {
      this.frameTarget.innerHTML = ""
    }
  }

  submitEnd(event) {
    const response = event.detail.fetchResponse
    if (!event.detail.success || !response?.redirected) return

    this.close()
    if (window.Turbo) {
      window.Turbo.visit(response.location)
    } else {
      window.location.assign(response.location)
    }
  }
}
