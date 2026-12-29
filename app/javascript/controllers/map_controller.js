import { Controller } from "@hotwired/stimulus"
import { createMapLibreMap, buildMapStyle, getPmtilesUrl, maplibregl } from "lib/maplibre_setup"

const STOP_STATUS_LABELS = {
  pending: "Pendiente",
  delivered: "Entregado",
  no_purchase: "Visitado sin compra",
  partially_delivered: "Entrega parcial",
  not_delivered: "No entregado",
  rescheduled: "Reprogramado",
  skipped: "Omitido"
}
const ATTENDED_STOP_STATUSES = new Set(["delivered", "partially_delivered", "no_purchase"])

export default class extends Controller {
  static targets = ["canvas", "notice", "liveSync"]
  static values = { payload: Object }

  connect() {
    if (document.documentElement.hasAttribute("data-turbo-preview") || this.map) return

    this.markers = []
    this.hoveredRouteId = null
    this.handleBeforeCache = () => this.teardownMap()
    document.addEventListener("turbo:before-cache", this.handleBeforeCache)

    const payload = this.payloadValue || {}
    const center = payload.center || [-34.6037, -58.3816]

    try {
      this.map = createMapLibreMap(this.canvasTarget, {
        center: [center[1], center[0]],
        zoom: 12
      })
    } catch (err) {
      console.error(err)
      this.map = null
      this.showMapUnavailable()
      return
    }

    const map = this.map
    let mapLoaded = false
    map.once("load", () => { mapLoaded = true })
    map.on("error", () => { if (!mapLoaded) this.showMapUnavailable() })
    map.on("webglcontextlost", () => this.showMapUnavailable())
    map.on("webglcontextlost", () => {
      if (this.map === map) this.showContextLostNotice()
    })
    map.on("webglcontextrestored", () => {
      if (this.map !== map) return
      this.restoreContextNotice()
      map.once("idle", () => {
        if (this.map === map) this.renderOverlays(false)
      })
    })

    if (!getPmtilesUrl() && this.hasNoticeTarget) {
      this.noticeTarget.hidden = false
      this.noticeTarget.textContent = "Configurá PMTILES_URL en .env con la URL pública de tu bucket R2 (ej. https://pub-<id>.r2.dev/amba.pmtiles) para visualizar las calles vectoriales de AMBA."
    }

    this.map.on("load", () => this.renderOverlays(true))
    this.onThemeChanged = (e) => {
      this.map.setStyle(buildMapStyle(e.detail.theme))
      this.map.once("styledata", () => this.renderRouteLines())
    }
    window.addEventListener("rutahoy:theme-changed", this.onThemeChanged)
  }

  showMapUnavailable() {
    if (!this.hasNoticeTarget) return
    this.noticeTarget.hidden = false
    this.noticeTarget.textContent = "El mapa no está disponible. Usá la lista para planificar, asignar y ordenar las visitas."
    if (this.hasCanvasTarget) this.canvasTarget.hidden = true
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.handleBeforeCache)
    this.teardownMap()
  }

  teardownMap() {
    this.clearMarkers()
    this.restoreContextNotice()
    window.removeEventListener("rutahoy:theme-changed", this.onThemeChanged)
    this.map?.remove()
    this.map = null
    this.onThemeChanged = null
  }

  showContextLostNotice() {
    if (!this.hasNoticeTarget) return
    if (!this.contextLostNoticeState) {
      this.contextLostNoticeState = {
        hidden: this.noticeTarget.hidden,
        textContent: this.noticeTarget.textContent
      }
    }
    this.noticeTarget.hidden = false
    this.noticeTarget.textContent = "Se perdió temporalmente la aceleración gráfica. El navegador está intentando recuperar el mapa."
  }

  restoreContextNotice() {
    if (!this.contextLostNoticeState || !this.hasNoticeTarget) return
    this.noticeTarget.hidden = this.contextLostNoticeState.hidden
    this.noticeTarget.textContent = this.contextLostNoticeState.textContent
    this.contextLostNoticeState = null
  }

  focusStop(event) {
    const lat = parseFloat(event.params.lat)
    const lon = parseFloat(event.params.lon)
    if (!Number.isFinite(lat) || !Number.isFinite(lon)) return
    this.map?.flyTo({ center: [lon, lat], zoom: 15, duration: 500 })
  }

  highlightRoute(event) {
    const routeId = parseInt(event.params.routeId, 10)
    if (!Number.isFinite(routeId)) return
    this.hoveredRouteId = routeId
    if (this.map && this.map.isStyleLoaded()) this.renderOverlays(false)
  }

  clearHighlight() {
    if (!this.hoveredRouteId) return
    this.hoveredRouteId = null
    if (this.map && this.map.isStyleLoaded()) this.renderOverlays(false)
  }

  liveSyncTargetConnected(el) {
    const stopId = parseInt(el.dataset.stopId, 10)
    const stopStatus = el.dataset.stopStatus
    const routeId = parseInt(el.dataset.routeId, 10)
    const routeStatus = el.dataset.routeStatus
    if (!this.payloadValue) return

    const nextPayload = JSON.parse(JSON.stringify(this.payloadValue))
    ;(nextPayload.routes || []).forEach((route) => {
      if (route.id === routeId && routeStatus) route.status = routeStatus
      ;(route.stops || []).forEach((stop) => {
        if (stop.id === stopId && stopStatus) stop.status = stopStatus
      })
    })
    this.payloadValue = nextPayload
    if (this.map && this.map.isStyleLoaded()) {
      this.renderOverlays(false)
    }
  }

  renderOverlays(fit = false) {
    this.clearMarkers()
    this.renderRouteLines()

    const payload = this.payloadValue || {}
    const bounds = new maplibregl.LngLatBounds()
    let hasPoints = false

    if (payload.depot) {
      const el = document.createElement("div")
      el.className = "rh-pin is-depot"
      el.innerHTML = "<span>D</span>"
      const m = new maplibregl.Marker({ element: el })
        .setLngLat([payload.depot.lon, payload.depot.lat])
        .setPopup(new maplibregl.Popup({ offset: 18 }).setText(payload.depot.label))
        .addTo(this.map)
      this.markers.push(m)
      bounds.extend([payload.depot.lon, payload.depot.lat])
      hasPoints = true
    }

    const activeRouteId = this.hoveredRouteId || payload.selected_route_id
    ;(payload.routes || []).forEach((route) => {
      const isSelected = !activeRouteId || activeRouteId === route.id
      ;(route.stops || []).forEach((stop, idx) => {
        const el = document.createElement("div")
        const attended = ATTENDED_STOP_STATUSES.has(stop.status)
        el.className = `rh-pin is-route${attended ? " is-attended" : ""}`
        el.style.setProperty("--route-color", route.color || "#2362d4")
        if (!isSelected) el.style.opacity = "0.55"
        el.innerHTML = `<span>${attended ? "✓" : stop.number || idx + 1}</span>`

        const statusLabel = STOP_STATUS_LABELS[stop.status] || "Pendiente"
        const popupHtml = `
          <div style="font-family:Inter,sans-serif;font-size:12.5px;line-height:1.4;color:#17233b;">
            <strong>${stop.number || idx + 1}. ${this.escape(stop.name)}</strong> · <em>${this.escape(statusLabel)}</em><br>
            <span>${this.escape(stop.address)}</span><br>
            ${stop.location_status === "needs_review" ? '<span style="color:#9a5a00;">Ubicación aproximada · revisar pin</span><br>' : ""}
            <span style="color:#56657c;">${this.escape(stop.time_window)}${stop.eta ? ` · ETA ${this.escape(stop.eta)}` : ""}</span>
          </div>
        `

        const m = new maplibregl.Marker({ element: el, anchor: "bottom" })
          .setLngLat([stop.lon, stop.lat])
          .setPopup(new maplibregl.Popup({ offset: 22 }).setHTML(popupHtml))
          .addTo(this.map)
        this.markers.push(m)
        bounds.extend([stop.lon, stop.lat])
        hasPoints = true
      })
    })

    ;(payload.unassigned || []).forEach((stop) => {
      const el = document.createElement("div")
      el.className = "rh-pin is-unassigned"
      el.innerHTML = "<span>•</span>"

      const popupHtml = `
        <div style="font-family:Inter,sans-serif;font-size:12.5px;line-height:1.4;color:#17233b;">
          <strong>${this.escape(stop.name)}</strong> (Sin asignar)<br>
          <span>${this.escape(stop.address)}</span><br>
          ${stop.location_status === "needs_review" ? '<span style="color:#9a5a00;">Ubicación aproximada · revisar pin</span><br>' : ""}
          <span style="color:#56657c;">${this.escape(stop.time_window)}</span>
        </div>
      `

      const m = new maplibregl.Marker({ element: el, anchor: "bottom" })
        .setLngLat([stop.lon, stop.lat])
        .setPopup(new maplibregl.Popup({ offset: 22 }).setHTML(popupHtml))
        .addTo(this.map)
      this.markers.push(m)
      bounds.extend([stop.lon, stop.lat])
      hasPoints = true
    })

    if (fit && hasPoints) {
      this.map.fitBounds(bounds, { padding: 64, maxZoom: 15, duration: 0 })
    }
  }

  renderRouteLines() {
    if (!this.map || !this.map.isStyleLoaded()) return
    const payload = this.payloadValue || {}
    const activeRouteId = this.hoveredRouteId || payload.selected_route_id
    const features = []

    ;(payload.routes || []).forEach((route) => {
      const coords = []
      if (route.origin_type === "depot" && payload.depot) {
        coords.push([payload.depot.lon, payload.depot.lat])
      }
      ;(route.stops || []).forEach((s) => coords.push([s.lon, s.lat]))
      if (route.return_to_depot && route.origin_type === "depot" && payload.depot && route.stops?.length) {
        coords.push([payload.depot.lon, payload.depot.lat])
      }
      if (coords.length >= 2) {
        features.push({
          type: "Feature",
          properties: {
            color: route.color || "#2362d4",
            opacity: !activeRouteId || activeRouteId === route.id ? 0.92 : 0.25
          },
          geometry: { type: "LineString", coordinates: coords }
        })
      }
    })

    const data = { type: "FeatureCollection", features }
    if (this.map.getSource("rutahoy-routes")) {
      this.map.getSource("rutahoy-routes").setData(data)
      return
    }

    this.map.addSource("rutahoy-routes", { type: "geojson", data })
    this.map.addLayer({
      id: "rutahoy-routes-casing",
      type: "line",
      source: "rutahoy-routes",
      layout: { "line-join": "round", "line-cap": "round" },
      paint: { "line-color": "#ffffff", "line-width": 6, "line-opacity": ["get", "opacity"] }
    })
    this.map.addLayer({
      id: "rutahoy-routes-line",
      type: "line",
      source: "rutahoy-routes",
      layout: { "line-join": "round", "line-cap": "round" },
      paint: {
        "line-color": ["get", "color"],
        "line-width": 3.5,
        "line-dasharray": [2, 1.5],
        "line-opacity": ["get", "opacity"]
      }
    })
  }

  clearMarkers() {
    this.markers.forEach((m) => m.remove())
    this.markers = []
  }

  escape(text) {
    return String(text ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]))
  }
}
