import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["query", "select", "status"]
  static values = { url: String, kind: String }

  disconnect() { clearTimeout(this.timer); this.request?.abort() }

  search() {
    clearTimeout(this.timer); this.request?.abort()
    const query = this.queryTarget.value.trim()
    if (query.length < 2) { this.statusTarget.textContent = "Escribí al menos dos caracteres."; return }
    this.statusTarget.textContent = "Buscando…"
    this.timer = setTimeout(() => this.load(query), 220)
  }

  async load(query) {
    const request = new AbortController(); this.request = request
    try {
      const url = new URL(this.urlValue, window.location.origin)
      url.searchParams.set("q", query)
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", signal: request.signal })
      if (!response.ok) throw new Error("La búsqueda no está disponible")
      const rows = await response.json()
      if (this.queryTarget.value.trim() !== query) return
      const previous = this.selectTarget.selectedOptions[0]?.cloneNode(true)
      const placeholder = new Option(this.kindValue === "customer" ? "Elegí un cliente" : "Ítem manual", "")
      this.selectTarget.replaceChildren(placeholder)
      if (previous?.value && !rows.some(row => String(row.id) === previous.value)) this.selectTarget.add(previous)
      rows.forEach(row => {
        const label = this.kindValue === "customer" ? `${row.name} · ${row.address}, ${row.city}${row.active ? "" : " · inactivo"}` : `${row.name}${row.sku ? ` · ${row.sku}` : ""}`
        const option = new Option(label, String(row.id))
        if (this.kindValue === "customer") {
          option.disabled = !row.active
          option.dataset.usualPreferredTime = row.usual_preferred_time || ""
          option.dataset.usualWindowStart = row.usual_window_start || ""
          option.dataset.usualWindowEnd = row.usual_window_end || ""
        } else { option.dataset.description = row.name; option.dataset.unit = row.unit }
        this.selectTarget.add(option)
      })
      if (previous?.value) this.selectTarget.value = previous.value
      this.statusTarget.textContent = rows.length ? `${rows.length} resultados. Elegí uno en la lista.` : "Sin resultados. Podés crear un ítem manual si es un producto eventual."
    } catch (error) { if (error.name !== "AbortError") this.statusTarget.textContent = "No se pudo buscar. Reintentá con conexión." }
  }

  keydown(event) {
    if (event.key === "ArrowDown") { event.preventDefault(); this.selectTarget.focus() }
  }

  clear() {
    this.request?.abort()
    this.queryTarget.value = ""
    this.selectTarget.value = ""
    this.selectTarget.dispatchEvent(new Event("change", { bubbles: true }))
    this.statusTarget.textContent = "Selección borrada. Buscá nuevamente."
    this.queryTarget.focus()
  }

  choose() {
    if (this.kindValue !== "customer") return
    const option = this.selectTarget.selectedOptions[0]
    if (!option?.value) return
    const form = this.element.closest("form")
    const fields = { preferred_time: option.dataset.usualPreferredTime, window_start: option.dataset.usualWindowStart, window_end: option.dataset.usualWindowEnd }
    if (Object.keys(fields).every(field => !form.querySelector(`[name='delivery_order[${field}]']`)?.value)) {
      Object.entries(fields).forEach(([field, value]) => {
        const input = form.querySelector(`[name='delivery_order[${field}]']`)
        if (input) input.value = value || ""
      })
    }
  }
}
