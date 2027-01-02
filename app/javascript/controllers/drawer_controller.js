import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "frame", "mobileNav", "mobileNavButton"]

  connect() {
    const savedToast = sessionStorage.getItem("drawer:saved-toast")
    if (savedToast && !document.documentElement.hasAttribute("data-turbo-preview")) {
      sessionStorage.removeItem("drawer:saved-toast")
      this.showToast(savedToast)
    }
    this.beforeCache = () => {
      document.querySelectorAll("dialog[open]").forEach((dialog) => dialog.close())
      document.querySelectorAll("[popover]:popover-open").forEach((popover) => popover.hidePopover())
      document.querySelectorAll("[data-dropdown-target='menu']").forEach((menu) => menu.classList.add("hidden"))
      document.querySelectorAll("[data-dropdown-target='button']").forEach((button) => button.setAttribute("aria-expanded", "false"))
    }
    document.addEventListener("turbo:before-cache", this.beforeCache)
    this.element.dataset.drawerReady = "true"
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.beforeCache)
    delete this.element.dataset.drawerReady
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

  clickOutside(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  async beforeFetchResponse(event) {
    const response = event.detail.fetchResponse
    if (!(event.target instanceof HTMLFormElement) || !response?.redirected || !response.isHTML) return
    event.preventDefault()

    try {
      const html = await response.responseHTML
      const documentFromResponse = new DOMParser().parseFromString(html, "text/html")
      const notice = documentFromResponse.querySelector('.rh-toast[role="status"]')
      if (notice) {
        const message = notice.textContent.trim()
        this.close()
        const stage = document.querySelector('[data-controller~="repartos"]')
        const repartos = stage && this.application.getControllerForElementAndIdentifier(stage, "repartos")
        if (repartos) {
          if (await repartos.refresh(true)) {
            this.showToast(message)
            return
          }
        }
        sessionStorage.setItem("drawer:saved-toast", message)
        if (window.Turbo) {
          window.Turbo.visit(window.location.href, { action: "replace" })
        } else {
          window.location.reload()
        }
        return
      }

      const frame = documentFromResponse.getElementById("drawer")
      if (frame?.innerHTML.trim() && this.hasFrameTarget) {
        this.frameTarget.innerHTML = frame.innerHTML
        this.open()
      } else if (documentFromResponse.querySelector('.rh-toast[role="alert"]')) {
        this.showToast(documentFromResponse.querySelector('.rh-toast[role="alert"]').textContent.trim(), true)
      } else {
        this.close()
        window.Turbo.visit(response.location)
      }
    } catch (error) {
      console.error("No se pudo actualizar el panel", error)
      this.close()
      window.Turbo.visit(response.location)
    }
  }

  showToast(message, error = false) {
    const container = document.querySelector(".rh-toasts") || document.body.appendChild(document.createElement("div"))
    container.classList.add("rh-toasts")
    container.setAttribute("aria-live", "polite")
    const toast = document.createElement("div")
    toast.className = "rh-toast"
    toast.setAttribute("role", error ? "alert" : "status")
    toast.dataset.controller = "flash"
    toast.style.cssText = error ? "background:var(--amberbg);color:var(--amber);" : "background:var(--okbg);color:var(--ok);"
    toast.textContent = message
    container.append(toast)
  }
}
