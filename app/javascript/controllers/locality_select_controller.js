import { Controller } from "@hotwired/stimulus"

// Recarga las localidades del <select> según la provincia elegida (catálogo Georef en DB).
export default class extends Controller {
  static targets = ["province", "locality"]
  static values = { url: String, blank: { type: String, default: "Elegir localidad…" } }

  async reload() {
    const province = this.provinceTarget.value
    const previous = this.localityTarget.value
    this.localityTarget.disabled = true

    try {
      const res = await fetch(`${this.urlValue}?province=${encodeURIComponent(province)}`, {
        headers: { Accept: "application/json" }
      })
      if (!res.ok) throw new Error(res.statusText)
      const localities = await res.json()
      this.render(localities, previous)
    } catch (_err) {
      this.render([], "")
    } finally {
      this.localityTarget.disabled = false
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
