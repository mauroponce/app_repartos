import { Controller } from "@hotwired/stimulus"
import { createMapLibreMap, maplibregl } from "lib/maplibre_setup"

export default class extends Controller {
  static targets = ["map", "panel", "street", "streetNumber", "locality", "lat", "lon", "confirmed", "precision", "results", "mapWarning", "status"]
  static values = {
    lookupUrl: String,
    centerLat: { type: Number, default: -34.6037 },
    centerLon: { type: Number, default: -58.3816 },
    lazy: { type: Boolean, default: false }
  }

  connect() {
    this.handleBeforeCache = () => {
      this.lookupRequest?.abort()
      this.lookupRequest = null
      this.teardownMap()
    }
    document.addEventListener("turbo:before-cache", this.handleBeforeCache)
    if (document.documentElement.hasAttribute("data-turbo-preview")) return
    if (!this.lazyValue) {
      this.ensureMap()
    }
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.handleBeforeCache)
    this.lookupRequest?.abort()
    this.lookupRequest = null
    this.teardownMap()
  }

  toggleMap() {
    if (!this.hasPanelTarget) {
      this.ensureMap()
      return
    }

    const willOpen = this.panelTarget.hasAttribute("hidden")
    if (willOpen) {
      this.panelTarget.removeAttribute("hidden")
      this.ensureMap()
      requestAnimationFrame(() => this.map?.resize())
    } else {
      this.panelTarget.setAttribute("hidden", "")
      this.teardownMap()
    }
  }

  ensureMap() {
    if (this.map || this.mapFailed) return

    const initialLat = parseFloat(this.latTarget.value)
    const initialLon = parseFloat(this.lonTarget.value)
    const hasInitial = Number.isFinite(initialLat) && Number.isFinite(initialLon)

    const center = hasInitial ? [initialLon, initialLat] : [this.centerLonValue, this.centerLatValue]

    try {
      this.map = createMapLibreMap(this.mapTarget, {
        center,
        zoom: hasInitial ? 15 : 12
      })

      if (hasInitial) {
        this.placePin(initialLat, initialLon, null)
      }

      this.map.on("click", (e) => {
        this.placePin(e.lngLat.lat, e.lngLat.lng, true)
      })
      this.map.on("error", () => this.mapUnavailable())
      this.map.on("webglcontextlost", () => this.mapUnavailable())

      // Asegura resize correcto dentro de <dialog> o bloques colapsables
      requestAnimationFrame(() => this.map?.resize())
    } catch (_error) {
      this.mapUnavailable()
    }
  }

  mapUnavailable() {
    this.teardownMap()
    this.mapFailed = true
    if (this.hasMapWarningTarget) this.mapWarningTarget.hidden = false
  }

  teardownMap() {
    this.pin?.remove()
    this.pin = null
    this.map?.remove()
    this.map = null
  }

  addressKey() {
    return [this.streetTarget.value.trim(), this.hasStreetNumberTarget ? this.streetNumberTarget.value.trim() : "", this.localityTarget.value].join("|")
  }

  addressChanged() {
    this.lookupRequest?.abort()
    this.lookupRequest = null
    this.latTarget.value = ""
    this.lonTarget.value = ""
    if (this.hasPrecisionTarget) this.precisionTarget.value = ""
    if (this.hasConfirmedTarget) {
      if (this.confirmedTarget.type === "hidden") this.confirmedTarget.value = "0"
      else this.confirmedTarget.checked = false
    }
    this.pin?.remove()
    this.pin = null
    if (this.hasResultsTarget) this.resultsTarget.innerHTML = ""
    this.updateStatus()
  }

  async search() {
    this.lookupRequest?.abort()
    this.lookupRequest = null
    this.ensureMap()
    const street = this.streetTarget.value.trim()
    const streetNumber = this.hasStreetNumberTarget ? this.streetNumberTarget.value.trim() : ""
    const localityId = this.localityTarget.value

    if (!street || !localityId) {
      this.renderMessage("Completá calle y localidad antes de buscar en el mapa.")
      return
    }

    const searchedAddress = this.addressKey()
    const request = new AbortController()
    this.lookupRequest = request
    this.resultsTarget.innerHTML = ""

    try {
      const csrf = document.querySelector('meta[name="csrf-token"]')?.content
      const res = await fetch(this.lookupUrlValue, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token": csrf,
          Accept: "application/json"
        },
        signal: request.signal,
        body: JSON.stringify({ street, street_number: streetNumber, locality_id: localityId })
      })

      const data = await res.json()
      if (request.signal.aborted || this.lookupRequest !== request || !this.element.isConnected ||
        searchedAddress !== this.addressKey()) return
      if (!res.ok) {
        this.renderMessage(data.error || "No se pudo buscar el domicilio. Probá de nuevo o marcá el punto en el mapa.")
        return
      }

      const allCandidates = data.candidates || []
      // Si hay coincidencia exacta, ocultar las aproximadas
      const exact = allCandidates.filter((c) => c.location_status === "confirmed")
      const candidates = exact.length > 0 ? exact : allCandidates
      if (candidates.length === 0) {
        this.renderMessage("No encontramos ese domicilio. Si el mapa está disponible, tocá para ubicar el pin manualmente.")
        if (data.locality_center) {
          this.map?.flyTo({ center: [data.locality_center[1], data.locality_center[0]], zoom: 14 })
        }
        return
      }

      this.resultsTarget.innerHTML = ""
      candidates.forEach((cand) => {
        const btn = document.createElement("button")
        btn.type = "button"
        btn.className = "w-full text-left px-3 py-2 rounded-lg border text-[12px] cursor-pointer hover:opacity-90"
        btn.style.background = "var(--secondary)"
        btn.style.borderColor = "var(--stroke)"
        btn.innerHTML = `<div class="font-semibold">${this.escape(cand.display_name)}</div><div style="color:var(--muted);">${this.escape(cand.match_detail)}</div>`
        btn.addEventListener("click", () => {
          if (searchedAddress !== this.addressKey()) return
          this.placePin(cand.latitude, cand.longitude, false)
          if (this.hasPrecisionTarget) this.precisionTarget.value = cand.precision || "area"
          this.map?.flyTo({ center: [cand.longitude, cand.latitude], zoom: 16 })
          this.resultsTarget.innerHTML = `<div class="text-[11.5px] font-medium" style="color:var(--amber);">${cand.precise ? "Coincidencia de altura encontrada" : "Ubicación aproximada"}. Revisá el pin y confirmalo manualmente si corresponde.</div>`
        })
        this.resultsTarget.appendChild(btn)
      })

      // Mostrar el primer resultado sin modificar las coordenadas guardadas.
      const first = candidates[0]
      this.map?.flyTo({ center: [first.longitude, first.latitude], zoom: 16 })
    } catch (error) {
      if (error.name !== "AbortError" && this.lookupRequest === request && this.element.isConnected) {
        this.renderMessage("No se pudo buscar el domicilio. Si el mapa está disponible, marcá el punto directamente.")
      }
    } finally {
      if (this.lookupRequest === request) this.lookupRequest = null
    }
  }

  syncFromInputs() {
    this.ensureMap()
    const lat = parseFloat(this.latTarget.value)
    const lon = parseFloat(this.lonTarget.value)
    if (Number.isFinite(lat) && Number.isFinite(lon)) {
      this.placePin(lat, lon, true)
      this.map?.flyTo({ center: [lon, lat], zoom: 15 })
    }
  }

  placePin(lat, lon, markManual) {
    const fixedLat = Number(lat).toFixed(7)
    const fixedLon = Number(lon).toFixed(7)
    this.latTarget.value = fixedLat
    this.lonTarget.value = fixedLon

    if (markManual !== null && this.hasConfirmedTarget) {
      if (this.confirmedTarget.type === "hidden") this.confirmedTarget.value = markManual ? "1" : "0"
      else this.confirmedTarget.checked = markManual
    }
    if (markManual && this.hasPrecisionTarget) this.precisionTarget.value = "manual"
    this.updateStatus()

    if (!this.map) return

    if (!this.pin) {
      this.pin = new maplibregl.Marker({ color: "#245fd8", draggable: true })
        .setLngLat([parseFloat(fixedLon), parseFloat(fixedLat)])
        .addTo(this.map)

      this.pin.on("dragend", () => {
        const pos = this.pin.getLngLat()
        this.latTarget.value = pos.lat.toFixed(7)
        this.lonTarget.value = pos.lng.toFixed(7)
        if (this.hasConfirmedTarget) {
          if (this.confirmedTarget.type === "hidden") this.confirmedTarget.value = "1"
          else this.confirmedTarget.checked = true
        }
        if (this.hasPrecisionTarget) this.precisionTarget.value = "manual"
        this.updateStatus()
      })
    } else {
      this.pin.setLngLat([parseFloat(fixedLon), parseFloat(fixedLat)])
    }
  }

  renderMessage(text) {
    this.resultsTarget.innerHTML = `<div class="text-[12px]" style="color:var(--muted);">${this.escape(text)}</div>`
  }

  updateStatus() {
    if (!this.hasStatusTarget) return
    const located = this.latTarget.value !== "" && this.lonTarget.value !== ""
    const confirmed = this.hasConfirmedTarget && (this.confirmedTarget.type === "hidden" ? this.confirmedTarget.value === "1" : this.confirmedTarget.checked)
    this.statusTarget.textContent = !located ? "Sin ubicación" : confirmed ? "Ubicación confirmada" : "Ubicación pendiente de confirmar"
  }

  escape(text) {
    return String(text ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]))
  }
}
