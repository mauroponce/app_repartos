import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "image", "name", "remove"]
  static values = { defaultLogo: String }

  connect() {
    this.savedLogoUrl = this.imageTarget.src
    this.nameInput = this.element.closest("form")?.querySelector("#company_name")
    this.onName = () => { this.nameTarget.textContent = this.nameInput.value || "RutaHoy" }
    this.nameInput?.addEventListener("input", this.onName)
  }

  disconnect() {
    this.nameInput?.removeEventListener("input", this.onName)
    if (this.previewUrl) URL.revokeObjectURL(this.previewUrl)
  }

  change() {
    if (this.previewUrl) URL.revokeObjectURL(this.previewUrl)
    const file = this.inputTarget.files[0]
    if (!file) {
      this.imageTarget.src = this.hasRemoveTarget && this.removeTarget.checked ? this.defaultLogoValue : this.savedLogoUrl
      return
    }
    if (this.hasRemoveTarget) this.removeTarget.checked = false
    this.previewUrl = URL.createObjectURL(file)
    this.imageTarget.src = this.previewUrl
  }

  removeChanged() {
    if (this.removeTarget.checked) this.inputTarget.value = ""
    this.change()
  }
}
