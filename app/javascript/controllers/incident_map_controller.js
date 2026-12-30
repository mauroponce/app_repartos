import { Controller } from "@hotwired/stimulus"
import { createMapLibreMap, maplibregl } from "lib/maplibre_setup"

export default class extends Controller {
  static targets = ["canvas"]
  static values = {
    lat: Number,
    lon: Number,
    color: { type: String, default: "#2362d4" }
  }

  connect() {
    this.handleBeforeCache = () => {
      this.map?.remove()
      this.map = null
    }
    document.addEventListener("turbo:before-cache", this.handleBeforeCache)
    if (document.documentElement.hasAttribute("data-turbo-preview")) return
    if (!Number.isFinite(this.latValue) || !Number.isFinite(this.lonValue)) return

    try {
      this.map = createMapLibreMap(this.canvasTarget, {
        center: [this.lonValue, this.latValue],
        zoom: 15
      })
      let loaded = false
      this.map.once("load", () => { loaded = true })
      this.map.on("error", () => { if (!loaded) this.mapUnavailable() })
      this.map.on("webglcontextlost", () => this.mapUnavailable())
      new maplibregl.Marker({ color: this.colorValue })
        .setLngLat([this.lonValue, this.latValue])
        .addTo(this.map)
      requestAnimationFrame(() => this.map?.resize())
    } catch (err) {
      console.warn("MapLibre no disponible en el detalle de incidencia", err)
      this.mapUnavailable()
    }
  }

  mapUnavailable() {
    this.map?.remove()
    this.map = null
    this.canvasTarget.textContent = "El mapa no está disponible. Consultá el domicilio escrito."
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.handleBeforeCache)
    this.map?.remove()
    this.map = null
  }
}
