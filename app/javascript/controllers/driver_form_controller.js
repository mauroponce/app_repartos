import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "password", "confirmation", "reveal", "submit" ]

  connect() {
    this.submitting = false
    const firstError = this.element.querySelector('[aria-invalid="true"]') || this.element.querySelector(".validation-errors")
    if (firstError) requestAnimationFrame(() => firstError.focus())
  }

  submit(event) {
    if (this.submitting) {
      event.preventDefault()
      return
    }
    this.submitting = true
    this.submitTarget.disabled = true
    this.submitTarget.textContent = this.submitTarget.dataset.turboSubmitsWith
  }

  submitted(event) {
    if (!event.detail.success) {
      this.submitting = false
      this.submitTarget.disabled = false
    }
  }

  togglePassword() {
    const visible = this.passwordTarget.type === "password"
    this.passwordTarget.type = visible ? "text" : "password"
    this.revealTarget.textContent = visible ? "Ocultar" : "Mostrar"
    this.revealTarget.setAttribute("aria-label", visible ? "Ocultar contraseña" : "Mostrar contraseña")
  }

  passwordSection(event) {
    if (!event.target.open) this.clear()
  }

  clear() {
    if (this.hasPasswordTarget) this.passwordTarget.value = ""
    if (this.hasConfirmationTarget) this.confirmationTarget.value = ""
    if (this.hasRevealTarget && this.hasPasswordTarget) {
      this.passwordTarget.type = "password"
      this.revealTarget.textContent = "Mostrar"
      this.revealTarget.setAttribute("aria-label", "Mostrar contraseña")
    }
  }
}
