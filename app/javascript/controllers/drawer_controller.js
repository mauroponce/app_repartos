import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "frame", "mobileNav", "mobileNavButton"]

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
