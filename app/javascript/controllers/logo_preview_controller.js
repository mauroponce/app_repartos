import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "image", "name"]

  connect() {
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
    if (!file) return
    this.previewUrl = URL.createObjectURL(file)
    this.imageTarget.src = this.previewUrl
  }
}
