import { Controller } from "@hotwired/stimulus"

// Recarga las localidades del <select> según la provincia elegida (catálogo Georef en DB).
export default class extends Controller {
  static targets = ["province", "locality"]
  static values = { url: String, blank: { type: String, default: "Elegir localidad…" } }

  connect() {
    this.localityTarget.disabled = false
  }

  disconnect() {
    this.request?.abort()
    this.request = null
  }

  async reload() {
    this.request?.abort()
    const request = new AbortController()
    this.request = request
    const province = this.provinceTarget.value
    const previous = this.localityTarget.value
    this.localityTarget.disabled = true
    this.localityTarget.value = ""
    this.localityTarget.dispatchEvent(new Event("change", { bubbles: true }))

    try {
      const res = await fetch(`${this.urlValue}?province=${encodeURIComponent(province)}`, {
        headers: { Accept: "application/json" },
        signal: request.signal
      })
      if (!res.ok) throw new Error(res.statusText)
      const localities = await res.json()
      if (this.request !== request || !this.element.isConnected || province !== this.provinceTarget.value) return
      this.render(localities, previous)
    } catch (error) {
      if (error.name !== "AbortError" && this.request === request && this.element.isConnected) this.render([], "")
    } finally {
      if (this.request === request && this.element.isConnected) {
        this.localityTarget.disabled = false
        this.request = null
      }
    }
  }

  render(localities, previous) {
    const select = this.localityTarget
    select.innerHTML = ""
    select.add(new Option(this.blankValue, ""))
    localities.forEach((loc) => select.add(new Option(loc.label, loc.id)))

    const stillValid = localities.some((loc) => String(loc.id) === previous)
    select.value = stillValid ? previous : ""
    if (!stillValid) select.dispatchEvent(new Event("change", { bubbles: true }))
  }
}
