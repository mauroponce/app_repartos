import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { createRouteMap, numberedIcon, validLineGeometry, validPoint } from "route_map"

export default class extends Controller {
  static targets = ["board", "status", "map", "mapStatus", "detail", "date", "driverFilter", "statusFilter", "zoneFilter", "riskFilter", "locationFilter", "unassignedToggle"]
  static values = { url: String, mapUrl: String, tiles: String }

  connect() {
    this.connected = true
    this.runLayers = new Map()
    this.selectedRunId = null
    this.selectedStopId = null
    this.boardSeenAt = performance.now()
    this.timer = setInterval(() => this.refresh(), 15000)
    this.initMap()
    this.renderStatus()
    if (window.location.hash === "#operations-close") queueMicrotask(() => this.showClosure())
    if (window.location.hash === "#operations-history") queueMicrotask(() => { const section = this.boardTarget.querySelector("#operations-history"); if (section) { section.open = true; section.scrollIntoView({ block: "start" }) } })
  }
  disconnect() {
    this.connected = false
    clearInterval(this.timer); clearTimeout(this.debounce); clearTimeout(this.locationExpiry)
    this.request?.abort(); this.mapRequest?.abort(); this.routeMap?.destroy()
  }
  boardTargetConnected() { this.boardSeenAt = performance.now(); this.expireLocations(); if (this.connected) this.renderStatus() }
  renderStatus() { if (this.hasBoardTarget) this.statusTarget.textContent = `Actualizado ${this.boardTarget.dataset.updatedAt}. Consulta de respaldo cada 15 segundos.` }
  schedule() { clearTimeout(this.debounce); this.debounce = setTimeout(() => this.refresh(), 250) }
  dateChanged() {
    this.selectedRunId = null; this.selectedStopId = null; this.fitted = false
    this.mapEtag = null; this.snapshotData = null
    this.zoneFilterTarget.replaceChildren(new Option("Todas", ""))
    this.request?.abort(); this.mapRequest?.abort(); this.loading = false
    this.runLayers.forEach(row => { row.line?.remove(); row.markers.forEach(marker => marker.remove()) })
    this.runLayers.clear(); this.stopsLayer?.clearLayers(); this.depotLayer?.clearLayers()
    this.unassignedLayer?.clearLayers(); this.locationsLayer?.clearLayers()
    this.mapStatusTarget.textContent = "Cargando rutas de la fecha elegida…"
    this.refresh()
  }
  guardUpdate(event) {
    if (!["operations-board", "operations-stats"].includes(event.target.getAttribute("target"))) return
    const render = event.detail.render
    event.detail.render = async element => {
      if (this.element.querySelector("dialog[open]")) { this.statusTarget.textContent = "Los cambios se aplicarán al cerrar la edición."; return }
      await render(element)
    }
  }
  async refresh() {
    if (!this.connected || this.loading || document.visibilityState === "hidden") return
    if (this.element.querySelector("dialog[open]")) { this.statusTarget.textContent = "Los cambios se aplicarán al cerrar la edición."; return }
    this.loading = true
    const request = new AbortController()
    this.request = request
    const url = new URL(this.urlValue, window.location.origin)
    url.searchParams.set("date", this.dateTarget.value)
    const requestedDate = this.dateTarget.value
    try {
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", redirect: "error", signal: AbortSignal.any([request.signal, AbortSignal.timeout(12000)]), headers: { Accept: "text/vnd.turbo-stream.html" } })
      if (!response.ok || !response.headers.get("content-type")?.includes("turbo-stream")) throw new Error("No se pudo verificar el estado")
      const html = await response.text()
      if (!this.connected || requestedDate !== this.dateTarget.value) return
      if (!this.element.querySelector("dialog[open]")) { Turbo.renderStreamMessage(html); await this.fetchMapData() }
    } catch (error) { if (this.connected && error.name !== "AbortError" && requestedDate === this.dateTarget.value) this.statusTarget.textContent = "Sin actualización del servidor. Se conserva el último estado; reintentando…" }
    finally { if (this.request === request) this.loading = false }
  }
  openDispatch(event) { if (window.innerWidth <= 820) this.showTab("routes"); document.getElementById(event.currentTarget.dataset.dialogId)?.showModal() }
  closeDispatch(event) { event.currentTarget.closest("dialog").close() }
  showPending() { this.showTab("routes"); this.boardTarget.querySelector("#operations-pending")?.scrollIntoView({ block: "start" }) }
  showClosure() {
    this.showTab("routes")
    const section = this.boardTarget.querySelector(".operations-close")
    if (section) { section.open = true; section.scrollIntoView({ block: "start" }) }
  }
  async initMap() {
    try {
      this.routeMap = await createRouteMap(this.mapTarget, { tilesUrl: this.tilesValue,
        tileError: () => { this.tileFailed = true; this.mapStatusTarget.textContent = "No se pudieron cargar las teselas. Las rutas y listas siguen disponibles." } })
      if (!this.routeMap || !this.connected) return
      this.L = this.routeMap.L; this.map = this.routeMap.map
      this.depotLayer = this.L.layerGroup().addTo(this.map)
      this.routesLayer = this.L.layerGroup().addTo(this.map)
      this.stopsLayer = this.L.layerGroup().addTo(this.map)
      this.unassignedLayer = this.L.layerGroup().addTo(this.map)
      this.locationsLayer = this.L.layerGroup().addTo(this.map)
      this.map.on("zoomend", () => this.renderClusters())
      await this.fetchMapData()
    } catch { if (this.connected) this.mapStatusTarget.textContent = "Mapa no disponible. Las hojas y entregas siguen operativas." }
  }
  async fetchMapData() {
    if (!this.connected || !this.map) return
    this.mapRequest?.abort(); this.mapRequest = new AbortController()
    const url = new URL(this.mapUrlValue, window.location.origin)
    url.searchParams.set("date", this.dateTarget.value)
    try {
      const headers = { Accept: "application/json" }
      if (this.mapEtag) headers["If-None-Match"] = this.mapEtag
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", signal: this.mapRequest.signal, headers })
      if (response.status === 304) return
      if (!response.ok) throw new Error("Mapa sin actualizar")
      const data = await response.json()
      if (!this.connected || data.date !== this.dateTarget.value) return
      this.mapEtag = response.headers.get("ETag")
      this.snapshotData = data; this.updateZones(); this.renderMap()
    } catch (error) {
      if (this.connected && error.name !== "AbortError") {
        console.error("Operations map update failed", error)
        this.mapStatusTarget.textContent = "Mapa sin actualizar. Conservamos el último estado; reintentá."
      }
    }
  }
  updateZones() {
    const current = this.zoneFilterTarget.value
    const zones = [...new Set(this.snapshotData.runs.flatMap(run => run.zones))].sort()
    this.zoneFilterTarget.replaceChildren(new Option("Todas", ""), ...zones.map(zone => new Option(zone, zone)))
    this.zoneFilterTarget.value = zones.includes(current) ? current : ""
    if (!this.snapshotData.runs.some(run => run.id === this.selectedRunId)) {
      this.selectedRunId = null; this.selectedStopId = null
    }
  }
  stopLabel(stop) {
    if (stop.outcome === "no_merchandise") return "visita realizada sin mercadería"
    if (stop.outcome === "partial") return "visita realizada, entrega parcial"
    if (stop.outcome === "attention" && stop.status === "completed") return "visita realizada, requiere revisión"
    return stop.status
  }
  renderMap() {
    if (!this.snapshotData || !this.map) return
    const active = new Set(this.snapshotData.runs.map(run => run.id))
    for (const [id, row] of this.runLayers) {
      if (active.has(id)) continue
      row.line?.remove(); row.markers.forEach(marker => marker.remove()); this.runLayers.delete(id)
    }
    const bounds = []
    this.snapshotData.runs.forEach(run => {
      const fingerprint = JSON.stringify(run)
      let row = this.runLayers.get(run.id)
      if (!row || row.fingerprint !== fingerprint) {
        row?.line?.remove(); row?.markers.forEach(marker => marker.remove())
        row = { fingerprint, markers: [] }
        if (validLineGeometry(run.geometry)) {
          row.line = this.L.geoJSON(run.geometry, { style: { color: run.color, weight: 4 } }).addTo(this.routesLayer)
          row.line.eachLayer(line => line.on("click", () => this.chooseRun(run.id, true)))
        }
        run.stops.forEach(stop => {
          if (!validPoint(stop.latitude, stop.longitude)) return
          const marker = this.L.marker([stop.latitude, stop.longitude], { icon: numberedIcon(this.L, stop.position, `ops-stop-pin ${stop.outcome || stop.status}`), title: `${stop.position}. ${stop.name} · ${this.stopLabel(stop)}` })
          marker.runId = run.id
          const tip = document.createElement("span")
          tip.textContent = `${stop.position}. ${stop.name} · ${this.stopLabel(stop)}${stop.deadline_at ? ` · límite ${this.clock(stop.deadline_at)}` : ""}${stop.routing_coverage === "fuera_de_cobertura" ? " · fuera de cobertura OSRM" : ""}`
          marker.bindTooltip(tip).on("click", () => this.chooseStop(run.id, stop.id))
          row.markers.push(marker)
        })
        this.runLayers.set(run.id, row)
      }
      row.markers.forEach(marker => bounds.push(marker.getLatLng()))
      if (row.line) bounds.push(row.line.getBounds().getNorthWest(), row.line.getBounds().getSouthEast())
    })
    this.depotLayer.clearLayers()
    if (this.snapshotData.depot && validPoint(this.snapshotData.depot.latitude, this.snapshotData.depot.longitude)) {
      const depot = this.snapshotData.depot
      this.L.marker([depot.latitude, depot.longitude], { icon: numberedIcon(this.L, "D", "depot"), title: "Depósito" }).addTo(this.depotLayer)
      bounds.push([depot.latitude, depot.longitude])
    }
    this.unassignedLayer.clearLayers()
    this.snapshotData.unassigned.forEach(order => {
      if (!validPoint(order.latitude, order.longitude)) return
      const tip = document.createElement("span"); tip.textContent = `#${order.id} · ${order.name}`
      this.L.circleMarker([order.latitude, order.longitude], { radius: 5, color: "#756b7a", fillOpacity: .6 }).bindTooltip(tip).addTo(this.unassignedLayer)
    })
    this.locationsLayer.clearLayers()
    this.snapshotData.locations.forEach(point => {
      if (!validPoint(point.latitude, point.longitude)) return
      const recent = point.fresh && performance.now() - this.boardSeenAt < point.fresh_for_ms
      const label = document.createElement("span")
      label.textContent = `${point.name} · ${point.captured_at} · ±${Math.round(point.accuracy)} m · ${recent ? "reciente" : "sin actualizar"}`
      this.L.circleMarker([point.latitude, point.longitude], { color: recent ? "#7552b4" : "#777", radius: 10, fillOpacity: .8 }).bindTooltip(label).addTo(this.locationsLayer)
    })
    if (!this.fitted && bounds.length) { this.map.fitBounds(bounds, { padding: [35, 35], maxZoom: 13 }); this.fitted = true }
    this.applyFilters(); this.renderDetail()
    this.mapStatusTarget.textContent = `${this.snapshotData.runs.length} hojas · ${this.snapshotData.runs.reduce((sum, run) => sum + run.stops.length, 0)} paradas · ${this.snapshotData.locations.length} repartidores con última ubicación conocida.${!this.snapshotData.depot ? " Depósito sin configurar." : ""}${this.tileFailed ? " No se pudieron cargar las teselas; las listas siguen disponibles." : ""}`
  }
  clock(value) { return new Date(value).toLocaleTimeString("es-AR", { hour: "2-digit", minute: "2-digit", timeZone: this.snapshotData?.time_zone || "America/Argentina/Buenos_Aires" }) }
  expireLocations() {
    if (!this.hasBoardTarget) return
    clearTimeout(this.locationExpiry)
    const elapsed = performance.now() - this.boardSeenAt
    const remaining = []
    this.boardTarget.querySelectorAll("[data-location-fresh-ms]").forEach(label => {
      const left = Number(label.dataset.locationFreshMs) - elapsed
      if (left <= 0) label.textContent = label.textContent.replace("Ubicación reciente", "Ubicación sin actualizar")
      else remaining.push(left)
    })
    if (this.snapshotData) this.renderMap()
    if (remaining.length) this.locationExpiry = setTimeout(() => this.expireLocations(), Math.min(...remaining) + 10)
  }
  filter() { this.applyFilters() }
  applyFilters() {
    if (!this.snapshotData) return
    const visible = new Set(this.snapshotData.runs.filter(run =>
      (!this.driverFilterTarget.value || String(run.driver_id) === this.driverFilterTarget.value) &&
      (!this.statusFilterTarget.value || run.status === this.statusFilterTarget.value) &&
      (!this.zoneFilterTarget.value || run.zones.includes(this.zoneFilterTarget.value)) &&
      (!this.riskFilterTarget.checked || ["En riesgo", "Fuera de horario"].includes(run.risk)) &&
      (!this.locationFilterTarget.checked || !this.snapshotData.locations.some(location => location.id === run.driver_id && location.fresh))
    ).map(run => run.id))
    this.boardTarget.querySelectorAll(".operations-run[data-run-id]").forEach(card => { card.hidden = !visible.has(Number(card.dataset.runId)) })
    this.runLayers.forEach((row, id) => {
      const show = visible.has(id)
      if (row.line) {
        if (show) row.line.addTo(this.routesLayer); else row.line.remove()
        row.line.setStyle({ opacity: this.selectedRunId && this.selectedRunId !== id ? .22 : 1, weight: this.selectedRunId === id ? 6 : 4 })
      }
      row.visible = show
    })
    this.renderClusters()
    if (this.unassignedToggleTarget.checked) this.unassignedLayer.addTo(this.map); else this.unassignedLayer.remove()
  }
  renderClusters() {
    if (!this.stopsLayer || !this.map) return
    this.stopsLayer.clearLayers()
    const cells = new Map()
    this.runLayers.forEach(row => {
      if (!row.visible) return
      row.markers.forEach(marker => {
        const point = this.map.project(marker.getLatLng(), this.map.getZoom())
        const key = `${Math.floor(point.x / 32)}:${Math.floor(point.y / 32)}`
        if (!cells.has(key)) cells.set(key, [])
        cells.get(key).push(marker)
      })
    })
    cells.forEach(markers => {
      if (markers.length === 1) { markers[0].addTo(this.stopsLayer); return }
      const latitude = markers.reduce((sum, marker) => sum + marker.getLatLng().lat, 0) / markers.length
      const longitude = markers.reduce((sum, marker) => sum + marker.getLatLng().lng, 0) / markers.length
      const label = document.createElement("span")
      label.textContent = `${markers.length} paradas cercanas. Ampliá el mapa para separarlas.`
      this.L.marker([latitude, longitude], { icon: numberedIcon(this.L, markers.length, "ops-cluster"), title: label.textContent })
        .bindTooltip(label).on("click", () => {
          if (this.map.getZoom() < 18) this.map.setView([latitude, longitude], this.map.getZoom() + 2)
          else this.chooseRun(markers[0].runId)
        }).addTo(this.stopsLayer)
    })
  }
  selectRun(event) { this.chooseRun(Number(event.currentTarget.dataset.runId), true) }
  chooseRun(id, focus = false) {
    this.selectedRunId = id; this.selectedStopId = null; this.applyFilters(); this.renderDetail()
    this.boardTarget.querySelectorAll("[data-run-id]").forEach(card => card.classList.toggle("selected", Number(card.dataset.runId) === id))
    const row = this.runLayers.get(id)
    if (focus && row) {
      const points = row.markers.map(marker => marker.getLatLng())
      const padding = window.innerWidth > 820 ? { paddingTopLeft: [45, 45], paddingBottomRight: [340, 45] } : { padding: [45, 45] }
      if (row.line) this.map.fitBounds(row.line.getBounds(), { ...padding, maxZoom: 14 })
      else if (points.length) this.map.fitBounds(points, { ...padding, maxZoom: 14 })
    }
    if (window.innerWidth <= 820) this.showTab("detail")
  }
  chooseStop(runId, stopId) {
    this.chooseRun(runId); this.selectedStopId = stopId; this.renderDetail()
    const stop = this.snapshotData.runs.find(run => run.id === runId)?.stops.find(row => row.id === stopId)
    if (stop && validPoint(stop.latitude, stop.longitude)) {
      this.map.setView([stop.latitude, stop.longitude], Math.max(this.map.getZoom(), 17))
      if (window.innerWidth > 820) this.map.panBy([Math.min(140, this.map.getSize().x * .22), 0], { animate: false })
    }
    this.detailTarget.querySelector(".ops-stop-detail")?.scrollIntoView({ block: "nearest" })
  }
  focusStop(event) { this.chooseStop(Number(event.currentTarget.dataset.runId), Number(event.currentTarget.dataset.stopId)); if (window.innerWidth <= 820) this.showTab("map") }
  fitVisible() {
    const points = [...this.runLayers.values()].flatMap(row => row.visible ? row.markers.map(marker => marker.getLatLng()) : [])
    if (points.length) this.map.fitBounds(points, { padding: [35, 35], maxZoom: 13 })
  }
  toggleLayer(event) {
    const layer = this[`${event.currentTarget.dataset.layer}Layer`]
    if (!layer) return
    if (this.map.hasLayer(layer)) layer.remove(); else layer.addTo(this.map)
    event.currentTarget.setAttribute("aria-pressed", String(this.map.hasLayer(layer)))
  }
  showTab(tab) { this.element.dataset.mobileTab = tab; this.map?.invalidateSize({ pan: false }) }
  tab(event) { this.showTab(event.currentTarget.dataset.tab) }
  closeDetail() { this.selectedRunId = null; this.selectedStopId = null; this.renderDetail(); this.applyFilters(); if (window.innerWidth <= 820) this.showTab("map") }
  renderDetail() {
    if (!this.hasDetailTarget) return
    const run = this.snapshotData?.runs.find(row => row.id === this.selectedRunId)
    this.element.dataset.detailOpen = String(!!run)
    if (!run) { this.detailTarget.replaceChildren(); this.detailTarget.textContent = "Elegí una hoja o una parada para ver el detalle."; return }
    const close = document.createElement("button"); close.type = "button"; close.className = "text-action ops-detail-close"; close.dataset.action = "operations#closeDetail"; close.textContent = "Cerrar detalle"
    const heading = document.createElement("h2"); heading.textContent = run.name
    const summary = document.createElement("p"); summary.textContent = `${run.driver || "Sin repartidor"} · ${run.confirmed_stops}/${run.total_stops} con resultado · ${run.completed_stops} realizadas · ${run.failed_stops} intentadas sin éxito · ${run.pending_stops} sin confirmar · ${run.risk}${run.finish_at ? ` · fin estimado con GPS ${this.clock(run.finish_at)}` : run.planned_finish_at ? ` · fin planificado ${this.clock(run.planned_finish_at)} (sin GPS reciente)` : ""}${run.remaining_seconds != null ? ` · trabajo restante mínimo ${Math.ceil(run.remaining_seconds / 60)} min` : ""}`
    const riskDetail = document.createElement("p"); riskDetail.textContent = run.risk_detail
    const link = document.createElement("a"); link.href = `/admin/repartos/${run.id}`; link.className = "btn btn-secondary"; link.textContent = "Abrir hoja"
    const driverButton = document.createElement("button")
    driverButton.type = "button"; driverButton.className = "btn btn-secondary"
    driverButton.dataset.action = "operations#openDispatch"; driverButton.dataset.dialogId = `driver-${run.id}`
    driverButton.textContent = "Cambiar repartidor"
    const list = document.createElement("ol"); list.className = "ops-detail-stops"
    run.stops.forEach(stop => {
      const item = document.createElement("li"); item.dataset.stopId = stop.id
      const button = document.createElement("button")
      button.type = "button"; button.dataset.action = "operations#focusStop"; button.dataset.runId = run.id; button.dataset.stopId = stop.id
      button.textContent = `${stop.position}. ${stop.name} · ${this.stopLabel(stop)} · ${stop.order_count} ${stop.order_count === 1 ? "pedido" : "pedidos"}${stop.deadline_at ? ` · límite ${this.clock(stop.deadline_at)}` : ""}${stop.arrival_at ? ` · ETA ${this.clock(stop.arrival_at)}` : stop.planned_arrival_at ? ` · llegada planificada ${this.clock(stop.planned_arrival_at)}` : ""}${!validPoint(stop.latitude, stop.longitude) ? " · ubicación pendiente" : ""}${stop.routing_coverage === "fuera_de_cobertura" ? " · fuera de cobertura OSRM" : ""}`
      item.append(button); if (stop.id === this.selectedStopId) item.classList.add("selected"); list.append(item)
    })
    const elements = [close, heading, summary, riskDetail, link]
    if (document.getElementById(`driver-${run.id}`)) elements.push(driverButton)
    const selected = run.stops.find(stop => stop.id === this.selectedStopId)
    if (selected) {
      const card = document.createElement("section"); card.className = "ops-stop-detail"
      const name = document.createElement("h3"); name.textContent = `${selected.position}. ${selected.name}`
      const address = document.createElement("p"); address.textContent = selected.address
      const state = document.createElement("p")
      state.textContent = `${this.stopLabel(selected)} · ${selected.order_count} ${selected.order_count === 1 ? "pedido" : "pedidos"}${selected.deadline_at ? ` · límite ${this.clock(selected.deadline_at)}` : ""}${selected.arrival_at ? ` · ETA con GPS ${this.clock(selected.arrival_at)}` : selected.planned_arrival_at ? ` · llegada planificada ${this.clock(selected.planned_arrival_at)} (sin GPS reciente)` : " · ETA no disponible"}`
      card.append(name, address, state)
      selected.order_ids.forEach(id => {
        const order = document.createElement("a"); order.href = `/admin/entregas/${id}`; order.className = "text-action"; order.textContent = `Pedido #${id}`
        card.append(order)
        if (document.getElementById(`dispatch-${id}`)) {
          const transfer = document.createElement("button"); transfer.type = "button"; transfer.className = "text-action"
          transfer.dataset.action = "operations#openDispatch"; transfer.dataset.dialogId = `dispatch-${id}`
          transfer.textContent = `Transferir #${id}`; card.append(transfer)
        }
      })
      elements.push(card)
    }
    elements.push(list)
    this.detailTarget.replaceChildren(...elements)
  }
}
