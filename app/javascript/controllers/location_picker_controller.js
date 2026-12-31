import { Controller } from "@hotwired/stimulus"
import { createMapLibreMap, maplibregl } from "lib/maplibre_setup"

export default class extends Controller {
  static targets = ["map", "panel", "street", "streetNumber", "locality", "lat", "lon", "confirmed", "manual", "precision", "token", "results", "mapWarning", "status", "retry", "mapToggle", "withoutNumber"]
  static values = {
    lookupUrl: String,
    centerLat: { type: Number, default: -34.6037 },
    centerLon: { type: Number, default: -58.3816 },
    lazy: { type: Boolean, default: false },
    companyId: Number,
    userId: Number,
    newRecord: Boolean
  }

  connect() {
    if (this.newRecordValue && this.hasCompanyIdValue && this.hasUserIdValue) {
      try {
        const preferred = localStorage.getItem(`rutahoy:locality:${this.companyIdValue}:${this.userIdValue}`)
        if (preferred && [...this.localityTarget.options].some((option) => option.value === preferred)) this.localityTarget.value = preferred
      } catch (_error) { /* El navegador puede restringir el almacenamiento. */ }
    }
    this.initialKey = this.addressKey()
    this.lastResultKey = this.latTarget.value && this.lonTarget.value ? this.initialKey : null
    this.lookupGeneration = 0
    this.updateStatus()
    this.updateWithoutNumber()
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
    clearTimeout(this.searchTimer)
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
    return ["Argentina", this.localityTarget.value, this.streetTarget.value, this.hasStreetNumberTarget ? this.streetNumberTarget.value : ""]
      .map((value) => String(value).trim().toLocaleLowerCase("es-AR").replace(/\s+/g, " ")).join("|")
  }

  addressChanged() {
    clearTimeout(this.searchTimer)
    this.lookupGeneration += 1
    this.lookupRequest?.abort()
    this.lookupRequest = null
    this.pendingKey = null
    if (this.hasStreetNumberTarget && this.streetNumberTarget.value.trim()) this.withoutNumber = false
    this.updateWithoutNumber()
    if (this.addressKey() === this.initialKey && this.lastResultKey === this.initialKey) return
    this.lastResultKey = null
    this.autoPrecise = false
    this.latTarget.value = ""
    this.lonTarget.value = ""
    if (this.hasTokenTarget) this.tokenTarget.value = ""
    if (this.hasPrecisionTarget) this.precisionTarget.value = ""
    if (this.hasConfirmedTarget) {
      if (this.confirmedTarget.type === "hidden") this.confirmedTarget.value = "0"
      else this.confirmedTarget.checked = false
    }
    if (this.hasManualTarget) this.manualTarget.value = "0"
    this.pin?.remove()
    this.pin = null
    if (this.hasResultsTarget) this.resultsTarget.innerHTML = ""
    this.updateStatus()
    if (this.hasRetryTarget) this.retryTarget.hidden = true
  }

  addressCompleted() {
    clearTimeout(this.searchTimer)
    if (!this.addressReady()) return
    this.searchTimer = setTimeout(() => this.search(), 350)
  }

  addressReady() {
    return !!(this.streetTarget.value.trim() && this.localityTarget.value && !this.localityTarget.disabled &&
      (!this.hasStreetNumberTarget || this.streetNumberTarget.value.trim() || this.withoutNumber))
  }

  searchWithoutNumber() {
    this.withoutNumber = true
    this.search()
  }

  updateWithoutNumber() {
    if (this.hasWithoutNumberTarget) this.withoutNumberTarget.hidden = !this.hasStreetNumberTarget ||
      !this.streetTarget.value.trim() || !!this.streetNumberTarget.value.trim() || !this.localityTarget.value
  }

  rememberLocality() {
    if (!this.hasCompanyIdValue || !this.hasUserIdValue || !this.localityTarget.value) return
    try { localStorage.setItem(`rutahoy:locality:${this.companyIdValue}:${this.userIdValue}`, this.localityTarget.value) } catch (_error) { /* Preferencia opcional. */ }
  }

  async search(event) {
    clearTimeout(this.searchTimer)
    const searchedAddress = this.addressKey()
    if ((!event && this.lastResultKey === searchedAddress) || this.pendingKey === searchedAddress || this.manualSelected() || !this.addressReady()) return
    this.lookupRequest?.abort()
    this.lookupRequest = null
    const street = this.streetTarget.value.trim()
    const streetNumber = this.hasStreetNumberTarget ? this.streetNumberTarget.value.trim() : ""
    const localityId = this.localityTarget.value

    if (!street || !localityId) {
      return
    }

    const request = new AbortController()
    this.lookupRequest = request
    this.pendingKey = searchedAddress
    const generation = ++this.lookupGeneration
    this.setStatus("Buscando dirección…")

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
      if (request.signal.aborted || this.lookupRequest !== request || generation !== this.lookupGeneration || !this.element.isConnected ||
        searchedAddress !== this.addressKey()) return
      if (!res.ok) {
        this.setStatus("No pudimos buscar la dirección")
        return
      }

      const allCandidates = data.candidates || []
      // Si hay coincidencia exacta, ocultar las aproximadas
      const exact = allCandidates.filter((c) => c.location_status === "confirmed" && c.precise)
      const candidates = exact.length > 0 ? exact : allCandidates
      if (candidates.length === 0) {
        this.lastResultKey = searchedAddress
        this.setStatus("Ubicación no encontrada")
        return
      }

      this.resultsTarget.innerHTML = ""
      if (candidates.length === 1) {
        this.applyCandidate(candidates[0])
        this.lastResultKey = searchedAddress
        return
      }
      this.setStatus("Varias ubicaciones posibles")
      candidates.forEach((cand) => {
        const btn = document.createElement("button")
        btn.type = "button"
        btn.className = "w-full text-left px-3 py-2 rounded-lg border text-[12px] cursor-pointer hover:opacity-90"
        btn.style.background = "var(--secondary)"
        btn.style.borderColor = "var(--stroke)"
        btn.innerHTML = `<div class="font-semibold">${this.escape(cand.display_name)}</div><div style="color:var(--muted);">${this.escape(cand.match_detail)}</div>`
        btn.addEventListener("click", () => {
          if (searchedAddress !== this.addressKey()) return
          this.applyCandidate(cand)
          this.lastResultKey = searchedAddress
          this.map?.flyTo({ center: [cand.longitude, cand.latitude], zoom: 16 })
          this.resultsTarget.innerHTML = ""
        })
        this.resultsTarget.appendChild(btn)
      })

    } catch (error) {
      if (error.name !== "AbortError" && this.lookupRequest === request && this.element.isConnected) {
        this.setStatus("No pudimos buscar la dirección")
      }
    } finally {
      if (this.lookupRequest === request) {
        this.lookupRequest = null
        this.pendingKey = null
      }
    }
  }

  applyCandidate(candidate) {
    this.placePin(candidate.latitude, candidate.longitude, false)
    this.autoPrecise = !!candidate.precise
    if (this.hasPrecisionTarget) this.precisionTarget.value = candidate.precision || "area"
    if (!this.hasPrecisionTarget && this.hasConfirmedTarget) {
      if (this.confirmedTarget.type === "hidden") this.confirmedTarget.value = candidate.precise ? "1" : "0"
      else this.confirmedTarget.checked = false
    }
    if (this.hasManualTarget) this.manualTarget.value = "0"
    if (this.hasTokenTarget) this.tokenTarget.value = candidate.token || ""
    this.updateStatus()
    if (this.hasRetryTarget) this.retryTarget.hidden = true
  }

  setStatus(message) {
    if (this.hasStatusTarget) {
      this.statusTarget.textContent = message
      this.statusTarget.classList.toggle("animate-pulse", message.startsWith("Buscando"))
      this.statusTarget.style.color = "var(--muted)"
    }
    if (this.hasRetryTarget) this.retryTarget.hidden = !/no encontrada|No pudimos/i.test(message)
  }

  manualSelected() {
    if (this.hasManualTarget) return this.manualTarget.value === "1"
    return this.hasConfirmedTarget && (this.confirmedTarget.type === "hidden" ? this.confirmedTarget.value === "1" : this.confirmedTarget.checked)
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
    if (markManual) {
      this.autoPrecise = false
      this.lookupGeneration += 1
      this.lookupRequest?.abort()
      if (this.hasTokenTarget) this.tokenTarget.value = ""
    }
    const fixedLat = Number(lat).toFixed(7)
    const fixedLon = Number(lon).toFixed(7)
    this.latTarget.value = fixedLat
    this.lonTarget.value = fixedLon

    if (markManual !== null && this.hasConfirmedTarget) {
      if (this.confirmedTarget.type === "hidden") this.confirmedTarget.value = markManual ? "1" : "0"
      else this.confirmedTarget.checked = markManual
    }
    if (markManual !== null && this.hasManualTarget) this.manualTarget.value = markManual ? "1" : "0"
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
        if (this.hasManualTarget) this.manualTarget.value = "1"
        if (this.hasPrecisionTarget) this.precisionTarget.value = "manual"
        this.autoPrecise = false
        if (this.hasTokenTarget) this.tokenTarget.value = ""
        this.lookupGeneration += 1
        this.lookupRequest?.abort()
        this.updateStatus()
      })
    } else {
      this.pin.setLngLat([parseFloat(fixedLon), parseFloat(fixedLat)])
    }
  }

  updateStatus() {
    if (!this.hasStatusTarget) return
    const located = this.latTarget.value !== "" && this.lonTarget.value !== ""
    const confirmed = this.manualSelected()
    const exact = this.hasPrecisionTarget && this.precisionTarget.value === "house_number"
    const reliable = confirmed || exact || this.autoPrecise || (this.hasManualTarget && this.confirmedTarget.value === "1")
    this.statusTarget.textContent = !located ? "" : confirmed ? "✓ Ubicación ajustada" : reliable ? "✓ Dirección encontrada" : "Ubicación aproximada"
    this.statusTarget.style.color = reliable ? "var(--ok)" : "var(--muted)"
    this.statusTarget.title = located && !reliable ? "La navegación usará el domicilio escrito" : ""
    this.statusTarget.classList.remove("animate-pulse")
    if (this.hasMapToggleTarget) this.mapToggleTarget.textContent = !located ? "Ubicar manualmente" : reliable && !confirmed ? "Ver mapa" : "Ajustar pin"
  }

  escape(text) {
    return String(text ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]))
  }
}
