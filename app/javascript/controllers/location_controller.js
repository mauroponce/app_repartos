import { Controller } from "@hotwired/stimulus"
import { photonPlaces } from "photon_places"

export default class extends Controller {
  static targets = ["map", "query", "results", "searchMessage", "positionMessage", "latitude", "longitude", "manualLatitude", "manualLongitude", "confirmed", "address", "city", "name", "point", "pointLabel", "mapButton", "panel", "review"]
  static values = { customerForm: Boolean, depot: Boolean, readonly: Boolean, latitude: String, longitude: String, photonUrl: String, tilesUrl: String }

  connect() {
    this.connection = Symbol()
    this.requestVersion = 0
    this.places = []
    this.activeIndex = -1
    this.tileErrorShown = false
    if (this.customerFormValue) {
      this.activeInput = this.queryTarget
      this.updatePoint()
      const errors = JSON.parse(this.element.dataset.locationInvalidFieldsValue || "[]")
      const field = errors.map(name => this.element.querySelector(`[name="customer[${name}]"]`)).find(Boolean)
      if (field) {
        field.closest("details")?.setAttribute("open", "")
        field.setAttribute("aria-invalid", "true")
        queueMicrotask(() => field.focus())
      } else if (errors.length) queueMicrotask(() => this.element.querySelector(".validation-errors")?.focus())
      if (!this.panelTarget.hidden) this.loadMap()
    } else {
      this.loadMap()
    }
  }

  async loadMap() {
    if (this.map || this.loadingMap) return
    this.loadingMap = true
    const connection = this.connection
    try {
      this.L = await import("leaflet")
      if (this.connection !== connection || !this.element.isConnected) return
      const [latitude, longitude] = this.currentCoordinates()
      const located = this.validCoordinates(latitude, longitude)
      this.map = this.L.map(this.mapTarget, { scrollWheelZoom: false }).setView(
        located ? [latitude, longitude] : [-34.8003128, -58.337029], located ? 16 : 12
      )
      this.L.tileLayer(this.tilesUrlValue, {
        maxZoom: 19,
        attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
      }).on("tileerror", () => {
        if (!this.connection || this.tileErrorShown) return
        this.tileErrorShown = true
        this.positionMessageTarget.textContent = "No pudimos cargar las imágenes del mapa. Podés buscar una dirección para seleccionar la ubicación."
      }).addTo(this.map)
      if (located) this.setPosition(latitude, longitude, { write: false })
      if (this.customerFormValue && this.approximate && !located) this.map.setView(this.approximate, 16, { animate: false })
      if (this.customerFormValue) {
        this.map.on("click", event => {
          const point = event.latlng.wrap()
          this.setPosition(point.lat, point.lng, { confirm: true })
        })
      }
      if (!this.readonlyValue && !this.customerFormValue) {
        this.map.on("click", event => {
          const point = event.latlng.wrap()
          this.setPosition(point.lat, point.lng, { confirm: true })
        })
      }
      this.resizeObserver = new ResizeObserver(() => {
        cancelAnimationFrame(this.resizeFrame)
        this.resizeFrame = requestAnimationFrame(() => this.map?.invalidateSize({ pan: false }))
      })
      this.resizeObserver.observe(this.mapTarget)
    } catch {
      if (this.connection === connection) this.positionMessageTarget.textContent = "No pudimos cargar el mapa. Podés buscar una dirección para seleccionar la ubicación."
    } finally {
      this.loadingMap = false
    }
  }

  disconnect() {
    this.connection = null
    this.cancelSearch()
    clearTimeout(this.dismissTimer)
    this.resizeObserver?.disconnect()
    cancelAnimationFrame(this.resizeFrame)
    this.map?.remove()
    this.map = null
    this.marker = null
  }

  currentCoordinates() {
    return [
      this.number(this.hasLatitudeTarget ? this.latitudeTarget.value : this.latitudeValue),
      this.number(this.hasLongitudeTarget ? this.longitudeTarget.value : this.longitudeValue)
    ]
  }

  number(value) {
    return value == null || String(value).trim() === "" ? NaN : Number(value)
  }

  validCoordinates(latitude, longitude) {
    return Number.isFinite(latitude) && Math.abs(latitude) <= 90 && Number.isFinite(longitude) && Math.abs(longitude) <= 180
  }

  setPosition(latitude, longitude, { write = true, confirm = false, pan = false } = {}) {
    if (!this.validCoordinates(latitude, longitude)) return
    if (this.map) {
      if (this.marker) {
        this.marker.setLatLng([latitude, longitude])
      } else {
        this.marker = this.L.marker([latitude, longitude], {
          draggable: !this.readonlyValue,
          title: this.depotValue ? "Depósito: arrastrá para ajustar" : this.readonlyValue ? "Ubicación del cliente" : "Punto de entrega: arrastrá para ajustar",
          icon: this.L.divIcon({ className: "customer-map-pin", html: '<span aria-hidden="true"></span>', iconSize: [28, 28], iconAnchor: [14, 14] })
        }).addTo(this.map)
        if (!this.readonlyValue) this.marker.on("dragend", () => {
          const point = this.marker.getLatLng().wrap()
          this.setPosition(point.lat, point.lng, { confirm: true })
        })
      }
      if (pan) this.map.setView([latitude, longitude], 16, { animate: false })
    }
    if (write && this.hasLatitudeTarget) {
      this.latitudeTarget.value = latitude.toFixed(7)
      this.longitudeTarget.value = longitude.toFixed(7)
    }
    if (this.hasManualLatitudeTarget) {
      this.manualLatitudeTarget.value = latitude.toFixed(7)
      this.manualLongitudeTarget.value = longitude.toFixed(7)
    }
    if (confirm && this.hasConfirmedTarget) this.confirmedTarget.value = "true"
    if (this.customerFormValue) {
      if (confirm) this.searchMessageTarget.textContent = ""
      this.updatePoint()
    } else {
      this.positionMessageTarget.textContent = this.depotValue ? "Depósito seleccionado." : this.readonlyValue ? "Punto de entrega guardado." : "Punto de entrega seleccionado."
    }
  }

  coordinatesChanged() {
    const [latitude, longitude] = this.currentCoordinates()
    if (this.validCoordinates(latitude, longitude)) {
      this.setPosition(latitude, longitude, { write: false, confirm: true, pan: true })
    } else {
      this.marker?.remove()
      this.marker = null
      if (this.hasConfirmedTarget) this.confirmedTarget.value = "false"
      this.positionMessageTarget.textContent = "Completá una latitud entre -90 y 90 y una longitud entre -180 y 180."
    }
  }

  clearPosition() {
    if (!this.hasLatitudeTarget || !this.hasLongitudeTarget) return
    this.latitudeTarget.value = ""
    this.longitudeTarget.value = ""
    if (this.hasManualLatitudeTarget) {
      this.manualLatitudeTarget.value = ""
      this.manualLongitudeTarget.value = ""
    }
    this.marker?.remove()
    this.marker = null
    if (this.customerFormValue) this.updatePoint()
    else this.positionMessageTarget.textContent = this.depotValue ? "Depósito quitado. Guardá los cambios para confirmar." : "Ubicación quitada."
  }

  updatePoint() {
    if (!this.customerFormValue) return
    const located = this.validCoordinates(...this.currentCoordinates())
    const ready = this.addressTarget.value.trim() && this.cityTarget.value.trim()
    this.pointTarget.hidden = false
    this.pointLabelTarget.dataset.selected = String(located && this.confirmedTarget.value === "true")
    this.pointLabelTarget.textContent = located ?
      (this.confirmedTarget.value === "true" ? "Punto seleccionado" : this.pointTarget.dataset.reviewNeeded === "true" ? "Punto pendiente de revisión" : "Punto guardado") :
      "Ubicación pendiente. Podés guardar y marcarla después."
    this.mapButtonTarget.textContent = this.panelTarget.hidden ? (located ? "Ver o ajustar en el mapa" : "Marcar en el mapa") : "Ocultar mapa"
    if (!this.tileErrorShown) this.positionMessageTarget.textContent = located ? "Arrastrá el marcador o tocá otro punto." : "Tocá el mapa para marcar el punto de entrega."
  }

  toggleMap() {
    this.panelTarget.hidden = !this.panelTarget.hidden
    this.mapButtonTarget.setAttribute("aria-expanded", String(!this.panelTarget.hidden))
    this.updatePoint()
    if (!this.panelTarget.hidden) {
      this.loadMap()
      requestAnimationFrame(() => this.map?.invalidateSize())
    }
  }

  useCenter() {
    if (!this.map || this.tileErrorShown) return
    const point = this.map.getCenter().wrap()
    this.setPosition(point.lat, point.lng, { confirm: true })
    this.mapTarget.focus({ preventScroll: true })
  }

  applyManualCoordinates() {
    const latitude = this.number(this.manualLatitudeTarget.value)
    const longitude = this.number(this.manualLongitudeTarget.value)
    if (this.validCoordinates(latitude, longitude)) {
      this.setPosition(latitude, longitude, { confirm: true, pan: true })
    } else {
      this.positionMessageTarget.textContent = "Completá una latitud entre -90 y 90 y una longitud entre -180 y 180."
    }
  }

  addressChanged(event) {
    clearTimeout(this.dismissTimer)
    this.activeInput = event.currentTarget
    this.cancelSearch()
    this.hideResults()
    this.approximate = null
    this.clearPosition()
    this.confirmedTarget.value = "false"
    if (this.hasReviewTarget) this.reviewTarget.hidden = true
    this.updatePoint()
    this.scheduleSearch()
  }

  dismissSuggestions() {
    // Delay blur so a mouse click or touch on a suggestion can select it.
    clearTimeout(this.dismissTimer)
    this.dismissTimer = setTimeout(() => {
      this.cancelSearch()
      this.hideResults()
    }, 150)
  }

  submit() {
    this.cancelSearch()
    this.hideResults()
  }

  cancelSearch() {
    clearTimeout(this.searchTimer)
    clearTimeout(this.requestTimeout)
    this.abortController?.abort()
    this.requestVersion = (this.requestVersion || 0) + 1
  }

  scheduleSearch() {
    this.cancelSearch()
    this.hideResults()
    this.searchMessageTarget.textContent = ""
    if (this.queryTarget.value.trim().length >= 3) this.searchTimer = setTimeout(() => this.search(), 350)
  }

  async search() {
    this.cancelSearch()
    this.hideResults()
    let query = this.queryTarget.value.trim().slice(0, 255)
    if (this.customerFormValue && this.cityTarget.value.trim()) query = [query, this.cityTarget.value.trim()].join(", ").slice(0, 255)
    if (query.length < 3) {
      this.searchMessageTarget.textContent = "Escribí al menos 3 caracteres para buscar."
      return
    }
    const version = this.requestVersion
    const controller = new AbortController()
    this.abortController = controller
    this.requestTimeout = setTimeout(() => controller.abort(), 8000)
    this.searchMessageTarget.textContent = "Buscando direcciones…"
    try {
      const url = new URL(this.photonUrlValue, window.location.origin)
      const center = this.map?.getCenter().wrap() || { lat: -34.8003128, lng: -58.337029 }
      url.search = new URLSearchParams({ q: query, limit: "8", lat: center.lat, lon: center.lng }).toString()
      url.searchParams.append("countrycode", "ar")
      url.searchParams.append("countrycode", "uy")
      const response = await fetch(url, { signal: controller.signal, credentials: "omit", headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error("Photon unavailable")
      const data = await response.json()
      if (version !== this.requestVersion || !this.element.isConnected) return
      if (!Array.isArray(data.features)) throw new Error("Invalid Photon response")
      this.places = photonPlaces(data.features)
      this.renderResults()
      this.searchMessageTarget.textContent = this.places.length ? "Elegí una dirección de la lista." : this.customerFormValue ? "Sin coincidencias. Podés completar la dirección a mano." : "No encontramos direcciones. Agregá la ciudad a la búsqueda."
    } catch {
      if (version === this.requestVersion && this.element.isConnected) {
        this.searchMessageTarget.textContent = this.customerFormValue ? "La búsqueda no está disponible. Podés completar la dirección a mano." : "No pudimos buscar direcciones. Intentá nuevamente."
      }
    } finally {
      if (version === this.requestVersion) clearTimeout(this.requestTimeout)
    }
  }

  renderResults() {
    this.resultsTarget.replaceChildren()
    this.activeIndex = -1
    this.places.forEach((place, index) => {
      const item = document.createElement("li")
      item.role = "presentation"
      const option = document.createElement("button")
      option.type = "button"
      option.role = "option"
      option.id = `customer-location-result-${index}`
      option.tabIndex = -1
      option.setAttribute("aria-selected", "false")
      const title = document.createElement("span")
      title.className = "location-result-title"
      const name = document.createElement("strong")
      name.textContent = place.title
      const category = document.createElement("span")
      category.className = "location-result-type"
      category.textContent = place.category
      title.append(name, category)
      const description = document.createElement("span")
      description.className = "location-result-description"
      description.textContent = place.description
      option.append(title, description)
      if (!place.completeAddress) {
        const warning = document.createElement("span")
        warning.className = "location-result-warning"
        warning.textContent = "Dirección incompleta · Revisá calle, altura y punto de entrega."
        option.append(warning)
      }
      if (this.customerFormValue) option.addEventListener("pointerdown", event => event.preventDefault())
      option.addEventListener("click", () => this.selectPlace(index))
      item.append(option)
      this.resultsTarget.append(item)
    })
    this.resultsTarget.hidden = this.places.length === 0
    this.searchInput.setAttribute("aria-expanded", String(this.places.length > 0))
  }

  hideResults() {
    if (!this.hasResultsTarget) return
    this.resultsTarget.hidden = true
    this.resultsTarget.replaceChildren()
    const inputs = this.customerFormValue ? [this.queryTarget, this.cityTarget] : [this.queryTarget]
    inputs.forEach(input => {
      input.setAttribute("aria-expanded", "false")
      input.removeAttribute("aria-activedescendant")
    })
    this.activeIndex = -1
    this.places = []
  }

  keydown(event) {
    if (event.key === "Escape" && !this.resultsTarget.hidden) {
      event.preventDefault()
      event.stopPropagation()
      this.cancelSearch()
      this.hideResults()
    } else if (["ArrowDown", "ArrowUp"].includes(event.key) && this.places.length) {
      event.preventDefault()
      this.activeIndex = this.activeIndex < 0 ?
        (event.key === "ArrowDown" ? 0 : this.places.length - 1) :
        (this.activeIndex + (event.key === "ArrowDown" ? 1 : -1) + this.places.length) % this.places.length
      const options = this.resultsTarget.querySelectorAll("[role=option]")
      options.forEach((option, index) => option.setAttribute("aria-selected", String(index === this.activeIndex)))
      this.searchInput.setAttribute("aria-activedescendant", options[this.activeIndex].id)
      options[this.activeIndex].scrollIntoView({ block: "nearest" })
    } else if (event.key === "Enter" && !event.isComposing) {
      event.preventDefault()
      if (this.activeIndex >= 0) this.selectPlace(this.activeIndex)
      else if (this.customerFormValue) this.dismissSuggestions()
      else this.search()
    }
  }

  selectCandidate(event) {
    const { latitude, longitude, address, city } = event.currentTarget.dataset
    if (address && this.hasAddressTarget) this.addressTarget.value = address
    if (city && this.hasCityTarget) this.cityTarget.value = city
    this.setPosition(Number(latitude), Number(longitude), { confirm: true, pan: true })
    if (this.customerFormValue && this.panelTarget.hidden) this.toggleMap()
  }

  selectPlace(index) {
    const place = this.places[index]
    if (!place) return
    this.cancelSearch()
    this.hideResults()
    if (this.customerFormValue) {
      if (place.completeAddress && place.city) {
        this.addressTarget.value = place.address
        this.cityTarget.value = place.city
        this.setPosition(place.latitude, place.longitude, { confirm: true, pan: true })
        this.searchMessageTarget.textContent = ""
      } else {
        if (place.kind === "street" && !/\d/.test(this.addressTarget.value)) this.addressTarget.value = place.address
        if (place.city) this.cityTarget.value = place.city
        this.clearPosition()
        this.confirmedTarget.value = "false"
        this.approximate = [place.latitude, place.longitude]
        this.map?.setView(this.approximate, 16, { animate: false })
        this.searchMessageTarget.textContent = "Dirección incompleta. Revisá calle, altura y localidad."
      }
      this.updatePoint()
      this.searchInput.focus({ preventScroll: true })
      return
    }
    this.queryTarget.value = place.label
    if (this.hasAddressTarget) this.addressTarget.value = place.address
    if (this.hasCityTarget) this.cityTarget.value = place.city
    if (this.hasNameTarget && !this.nameTarget.value.trim() && place.name) this.nameTarget.value = place.name
    this.setPosition(place.latitude, place.longitude, { confirm: true, pan: true })
    this.searchMessageTarget.textContent = place.completeAddress ?
      "Dirección seleccionada. Revisá los datos y ajustá el punto si hace falta." :
      "Ubicación seleccionada con dirección incompleta. Revisá calle y altura y confirmá el punto de entrega en el mapa."
    this.queryTarget.focus({ preventScroll: true })
  }

  get searchInput() {
    return this.activeInput || this.queryTarget
  }
}
