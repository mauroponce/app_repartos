import { Controller } from "@hotwired/stimulus"
import { createMapLibreMap, getPmtilesUrl, maplibregl } from "lib/maplibre_setup"

const STOP_STATUS_LABELS = {
  pending: "Pendiente",
  delivered: "Entregado",
  no_purchase: "Visitado sin compra",
  partially_delivered: "Entrega parcial",
  not_delivered: "No entregado",
  rescheduled: "Reprogramado",
  skipped: "Omitido"
}
const ATTENDED_STOP_STATUSES = new Set(["visited", "delivered", "partially_delivered", "no_purchase"])

export default class extends Controller {
  static targets = ["canvas", "notice", "liveSync"]
  static values = { payload: Object }

  connect() {
    this.markers = []
    if (document.documentElement.hasAttribute("data-turbo-preview") || this.map) return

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
  }

  showMapUnavailable() {
    if (!this.hasNoticeTarget) return
    this.noticeTarget.hidden = false
    this.noticeTarget.textContent = "El mapa no está disponible. Usá la lista para planificar, asignar y ordenar las visitas."
    if (this.hasCanvasTarget) this.canvasTarget.hidden = true
  }

  disconnect() {
    if (this.handleBeforeCache) document.removeEventListener("turbo:before-cache", this.handleBeforeCache)
    this.teardownMap()
  }

  teardownMap() {
    this.clearMarkers()
    this.restoreContextNotice()
    this.map?.remove()
    this.map = null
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

  showStops(ids) {
    this.visibleStopIds = new Set(ids.map(Number))
    if (this.map?.isStyleLoaded() && !this.popupPinned) this.renderOverlays(false)
  }

  setPayload(payload) {
    this.payloadValue = payload
    if (this.map?.isStyleLoaded() && !this.popupPinned) this.renderOverlays(false)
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
    if (this.popupPinned) return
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
        if (this.visibleStopIds && !this.visibleStopIds.has(stop.id)) return
        const el = document.createElement("div")
        const attended = ATTENDED_STOP_STATUSES.has(stop.status)
        const outcomeClass = { not_delivered: "is-failed", rescheduled: "is-rescheduled", partially_delivered: "is-partial", no_purchase: "is-no-purchase" }[stop.status] || ""
        el.className = `rh-pin is-route${attended ? " is-attended" : ""}${stop.location_status === "needs_review" ? " is-approximate" : ""} ${outcomeClass}`
        el.style.setProperty("--route-color", route.color || "#2362d4")
        if (!isSelected) el.style.opacity = "0.55"
        el.innerHTML = `<span>${["not_delivered", "rescheduled"].includes(stop.status) ? "!" : stop.status === "partially_delivered" ? "½" : stop.status === "no_purchase" ? "×" : attended ? "✓" : stop.number || idx + 1}</span>`

        const m = new maplibregl.Marker({ element: el, anchor: "bottom" })
          .setLngLat([stop.lon, stop.lat])
          .addTo(this.map)
        this.attachStopPopup(el, stop, route.name, stop.number || idx + 1)
        this.markers.push(m)
        bounds.extend([stop.lon, stop.lat])
        hasPoints = true
      })
    })

    ;(payload.unassigned || []).forEach((stop) => {
      if (this.visibleStopIds && !this.visibleStopIds.has(stop.id)) return
      const el = document.createElement("div")
      el.className = `rh-pin is-unassigned${stop.location_status === "needs_review" ? " is-approximate" : ""}`
      el.innerHTML = "<span>•</span>"

      const m = new maplibregl.Marker({ element: el, anchor: "bottom" })
        .setLngLat([stop.lon, stop.lat])
        .addTo(this.map)
      this.attachStopPopup(el, stop, "Sin asignar")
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
      ;(route.stops || []).forEach((s) => {
        if (!this.visibleStopIds || this.visibleStopIds.has(s.id)) coords.push([s.lon, s.lat])
      })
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
    this.closeStopPopup()
    this.markers.forEach((m) => m.remove())
    this.markers = []
  }

  stopPopupHtml(stop, routeName, number, interactive = true) {
    const details = stop.details || {}
    const assignment = stop.assignment || {}
    const status = STOP_STATUS_LABELS[stop.status] || "Sin asignar"
    const row = (label, value) => value ? `<div class="rh-stop-popup-row"><span>${label}</span><strong>${this.escape(value)}</strong></div>` : ""
    const options = [{ label: "Sin asignar", value: "" }, ...(assignment.targets || [])]
    const assignmentField = interactive && assignment.editable ? `
      <form action="${this.escape(assignment.url)}" data-action="submit->repartos#assign" class="mt-2">
        ${assignment.from_tracking ? '<input type="hidden" name="from_tracking" value="1">' : ""}
        <label class="text-[12px] font-semibold">Repartidor
          <span class="inline-block w-2.5 h-2.5 rounded-full" style="background:${this.escape(assignment.color || "var(--muted)")}"></span>
          <select name="assign_target" class="rh-select" data-original="${this.escape(assignment.current)}" data-action="change->repartos#assignChanged">
            ${options.map((target) => `<option value="${this.escape(target.value)}" style="color:${this.escape(target.color || "inherit")}" ${target.value === assignment.current ? "selected" : ""}>${this.escape(target.label)}</option>`).join("")}
          </select>
        </label>
        <button type="submit" class="btn-primary mt-2" hidden>Confirmar asignación</button>
      </form>` : row("Repartidor", assignment.driver)
    return `
      <div class="rh-stop-popup-card">
        <div class="rh-stop-popup-heading"><strong>${number ? `${number}. ` : ""}${this.escape(stop.name)}</strong><span>${this.escape(status)}</span></div>
        <div class="rh-stop-popup-address">${this.escape(stop.address)}</div>
        ${assignmentField}
        ${interactive ? row("Horario preferido", stop.time_window) : ""}
        ${interactive ? row("Productos / mercadería", details.merchandise) : ""}
        ${interactive ? row("Remito", details.remito) : ""}
        ${interactive ? row("Motivo", details.failure_reason) : ""}
        ${interactive ? row("Nota", details.notes) : ""}
        ${stop.location_status === "needs_review" ? '<div class="rh-stop-popup-warning">Ubicación aproximada · navegación por domicilio escrito</div>' : ""}
        ${interactive && stop.status === "pending" ? `<a href="${this.escape(assignment.edit_url)}" data-turbo-frame="drawer" class="btn-link">Editar visita</a>` : ""}
        ${interactive && assignment.incident_url ? `<a href="${this.escape(assignment.incident_url)}" data-turbo-frame="drawer" class="btn-link">Reportar incidencia</a>` : ""}
        ${interactive && assignment.reschedule_url ? `<a href="${this.escape(assignment.reschedule_url)}" data-turbo-frame="drawer" class="btn-link">Reprogramar</a>` : ""}
        ${interactive && assignment.can_skip ? `<form action="${this.escape(assignment.skip_url)}" data-action="submit->repartos#visitAction"><button type="submit" class="btn-link">Omitir visita</button></form>` : ""}
        ${interactive && !["pending", "skipped"].includes(stop.status) ? `<a href="${this.escape(assignment.correction_url)}" data-turbo-frame="_top" class="btn-link">Corregir cierre</a>` : ""}
      </div>
    `
  }

  attachStopPopup(element, stop, routeName, number) {
    element.tabIndex = 0
    element.setAttribute("role", "button")
    element.setAttribute("aria-label", `Ver detalle de ${stop.name}`)
    element.addEventListener("pointerenter", (event) => {
      if (event.pointerType === "mouse") this.openStopPopup(stop, this.stopPopupHtml(stop, routeName, number, false), false)
    })
    element.addEventListener("pointerleave", (event) => {
      if (event.pointerType === "mouse" && !this.popupPinned && this.activeStopId === stop.id) this.closeStopPopup()
    })
    element.addEventListener("click", (event) => {
      event.stopPropagation()
      this.openStopPopup(stop, this.stopPopupHtml(stop, routeName, number, true), true)
    })
    element.addEventListener("keydown", (event) => {
      if (!["Enter", " "].includes(event.key)) return
      event.preventDefault()
      this.openStopPopup(stop, this.stopPopupHtml(stop, routeName, number, true), true)
    })
  }

  openStopPopup(stop, html, pinned) {
    if (this.activeStopId === stop.id && this.popupPinned && !pinned) return
    this.closeStopPopup()
    const popup = new maplibregl.Popup({ offset: 22, closeButton: pinned, closeOnClick: false, className: `rh-stop-popup${pinned ? "" : " is-preview"}` })
      .setLngLat([stop.lon, stop.lat])
      .setHTML(html)
      .addTo(this.map)
    this.stopPopup = popup
    this.activeStopId = stop.id
    this.popupPinned = pinned
    popup.on("close", () => {
      if (this.stopPopup === popup) {
        const wasPinned = this.popupPinned
        this.stopPopup = null
        this.activeStopId = null
        this.popupPinned = false
        if (wasPinned) requestAnimationFrame(() => { if (!this.popupPinned && this.map?.isStyleLoaded()) this.renderOverlays(false) })
      }
    })
  }

  closeStopPopup() {
    this.stopPopup?.remove()
    this.stopPopup = null
    this.activeStopId = null
    this.popupPinned = false
  }

  escape(text) {
    return String(text ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]))
  }
}
