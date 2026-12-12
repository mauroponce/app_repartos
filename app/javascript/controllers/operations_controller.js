import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { createRouteMap, numberedIcon, validLineGeometry, validPoint } from "route_map"

export default class extends Controller {
  static targets = ["board", "status", "map", "mapStatus", "detail", "date", "driverFilter", "vehicleFilter", "statusFilter", "zoneFilter", "riskFilter", "locationFilter", "unassignedToggle"]
  static values = { url: String, mapUrl: String, orderDetailUrl: String, tiles: String }

  connect() {
    this.connected = true
    this.currentDate = this.dateTarget.value
    this.restoreView()
    this.runLayers = new Map()
    this.unassignedMarkers = new Map()
    this.selectedRunId = Number(new URLSearchParams(window.location.search).get("run_id")) || null
    this.selectedStopId = null
    this.selectedOrderId = null
    this.orderDetails = new Map()
    this.pendingDetails = new Set()
    this.detailAbort = new AbortController()
    this.boardSeenAt = performance.now()
    this.timer = setInterval(() => this.refresh(), 15000)
    this.initMap()
    this.renderStatus()
    if (window.location.hash === "#operations-close") queueMicrotask(() => this.showClosure())
  }
  disconnect() {
    this.saveView()
    this.connected = false
    clearInterval(this.timer); clearTimeout(this.debounce); clearTimeout(this.locationExpiry)
    this.request?.abort(); this.mapRequest?.abort(); this.detailAbort.abort(); this.routeMap?.destroy()
  }
  boardTargetConnected() {
    this.boardSeenAt = performance.now(); this.expireLocations()
    this.boardTarget.querySelectorAll(".operations-run[data-run-id]").forEach(card => card.classList.toggle("selected", Number(card.dataset.runId) === this.selectedRunId))
    if (this.connected) this.renderStatus()
  }
  renderStatus() { if (this.hasBoardTarget) this.statusTarget.textContent = `${this.confirmationMessage ? `${this.confirmationMessage} ` : ""}Última actualización confirmada: ${this.boardTarget.dataset.updatedAt}.` }
  stateKey(date = this.dateTarget.value) { return `follow-up:${this.element.dataset.companyId}:${this.element.dataset.userId}:${date}` }
  saveView(date = this.dateTarget.value) {
    try { sessionStorage.setItem(this.stateKey(date), JSON.stringify({
      driver: this.driverFilterTarget.value, vehicle: this.vehicleFilterTarget.value,
      status: this.statusFilterTarget.value, zone: this.zoneFilterTarget.value,
      risk: this.riskFilterTarget.checked, location: this.locationFilterTarget.checked,
      mobileTab: this.element.dataset.mobileTab
    })) } catch { /* Session storage is optional. */ }
  }
  restoreView() {
    try {
      const saved = JSON.parse(sessionStorage.getItem(this.stateKey()) || "null")
      if (!saved) return
      this.driverFilterTarget.value = saved.driver || ""
      this.vehicleFilterTarget.value = saved.vehicle || ""
      this.statusFilterTarget.value = saved.status || ""
      this.riskFilterTarget.checked = saved.risk === true
      this.locationFilterTarget.checked = saved.location === true
      this.savedZone = saved.zone || ""
      this.element.dataset.mobileTab = saved.mobileTab || "map"
    } catch { /* Ignore unavailable or stale browser state. */ }
  }
  schedule() { clearTimeout(this.debounce); this.debounce = setTimeout(() => this.refresh(), 250) }
  dateChanged() {
    if ((this.editing || this.hasActiveTransfer() || this.element.querySelector("dialog[open]")) && !window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y cambiar de fecha?")) {
      this.dateTarget.value = this.currentDate
      return
    }
    this.saveView(this.currentDate)
    this.currentDate = this.dateTarget.value
    this.editing = false
    this.element.querySelectorAll("dialog[open]").forEach(dialog => dialog.close())
    this.confirmationMessage = null
    this.selectedRunId = null; this.selectedStopId = null; this.selectedOrderId = null; this.fitted = false
    this.detailAbort.abort(); this.detailAbort = new AbortController(); this.orderDetails.clear(); this.pendingDetails.clear()
    this.mapEtag = null; this.snapshotData = null
    this.zoneFilterTarget.replaceChildren(new Option("Todas", ""))
    this.request?.abort(); this.mapRequest?.abort(); this.loading = false
    this.runLayers.forEach(row => { row.line?.remove(); row.markers.forEach(marker => marker.remove()) })
    this.runLayers.clear(); this.stopsLayer?.clearLayers(); this.depotLayer?.clearLayers()
    this.unassignedLayer?.clearLayers(); this.unassignedMarkers.clear(); this.locationsLayer?.clearLayers()
    this.mapStatusTarget.textContent = "Cargando rutas de la fecha elegida…"
    this.refresh()
  }
  guardUpdate(event) {
    if (!["operations-board", "operations-stats"].includes(event.target.getAttribute("target"))) return
    const render = event.detail.render
    const targetId = event.target.getAttribute("target")
    const container = this.element.querySelector(`#${targetId}`)
    const open = container ? [...container.querySelectorAll("details[open]")].map(row => row.id || row.className) : []
    event.detail.render = async element => {
      if (this.editing || this.hasActiveTransfer() || this.element.querySelector("dialog[open]")) { if (!this.confirmationMessage) this.statusTarget.textContent = "Hay datos nuevos. Terminá o cancelá la edición para actualizar."; return }
      await render(element)
      open.forEach(identifier => {
        const row = [...this.element.querySelectorAll(`#${targetId} details`)].find(item => item.id === identifier || item.className === identifier)
        if (row) row.open = true
      })
    }
  }
  async refresh() {
    if (!this.connected || this.loading || document.visibilityState === "hidden") return
    if (this.editing || this.hasActiveTransfer() || this.element.querySelector("dialog[open]")) { if (!this.confirmationMessage) this.statusTarget.textContent = "Hay datos nuevos. Terminá o cancelá la edición para actualizar."; return }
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
      if (!this.editing && !this.hasActiveTransfer() && !this.element.querySelector("dialog[open]")) { Turbo.renderStreamMessage(html); await this.fetchMapData() }
    } catch (error) { if (this.connected && error.name !== "AbortError" && requestedDate === this.dateTarget.value) this.statusTarget.textContent = "Sin actualización del servidor. Se conserva el último estado; reintentando…" }
    finally { if (this.request === request) this.loading = false }
  }
  openDispatch(event) { if (window.innerWidth <= 820) this.showTab("routes"); document.getElementById(event.currentTarget.dataset.dialogId)?.showModal() }
  closeDispatch(event) { event.currentTarget.closest("dialog").close() }
  showPending() { this.showTab("routes"); const section = this.boardTarget.querySelector("#operations-pending"); if (section) { section.open = true; section.scrollIntoView({ block: "start" }) } }
  showIncidents(event) {
    event.preventDefault()
    const runId = Number(event.currentTarget.dataset.runId), stopId = Number(event.currentTarget.dataset.stopId)
    if (runId && stopId && this.snapshotData?.runs.some(run => run.id === runId)) { this.chooseStop(runId, stopId); return }
    this.showTab("routes")
    const section = this.boardTarget.querySelector("#operations-incidents")
    if (section) { section.open = true; section.scrollIntoView({ block: "start" }) }
  }
  bulkDestinationChanged(event) { this.element.querySelector("[data-bulk-revision]").value = event.currentTarget.selectedOptions[0]?.dataset.revision || "" }
  hasActiveTransfer() {
    const form = this.element.querySelector("#operations-bulk-transfer-form")
    return !!form && (this.element.querySelector('input[form="operations-bulk-transfer-form"]:checked') || form.querySelector("textarea")?.value.trim() || form.querySelector("select")?.value)
  }
  allRoutes() {
    this.closeDetail()
    for (const select of [this.driverFilterTarget, this.vehicleFilterTarget, this.statusFilterTarget, this.zoneFilterTarget]) select.value = ""
    this.riskFilterTarget.checked = false; this.locationFilterTarget.checked = false
    this.applyFilters(); this.fitVisible(); this.saveView()
  }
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
      this.detailAbort.abort(); this.detailAbort = new AbortController(); this.pendingDetails.clear(); this.orderDetails.clear()
      this.snapshotData = data; this.updateZones(); this.renderMap(); this.loadSelectedDetails()
      if (this.selectedRunId && !this.initialRunFocused) { this.initialRunFocused = true; this.chooseRun(this.selectedRunId, true) }
    } catch (error) {
      if (this.connected && error.name !== "AbortError") {
        console.error("Operations map update failed", error)
        this.mapStatusTarget.textContent = "Mapa sin actualizar. Conservamos el último estado; reintentá."
      }
    }
  }
  updateZones() {
    const current = this.savedZone || this.zoneFilterTarget.value
    const zones = [...new Set(this.snapshotData.runs.flatMap(run => run.zones))].sort()
    this.zoneFilterTarget.replaceChildren(new Option("Todas", ""), ...zones.map(zone => new Option(zone, zone)))
    this.zoneFilterTarget.value = zones.includes(current) ? current : ""
    this.savedZone = null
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
    const activeOrders = new Set(this.snapshotData.unassigned.map(order => order.id))
    for (const [id, row] of this.unassignedMarkers) {
      if (!activeOrders.has(id)) { row.marker.remove(); this.unassignedMarkers.delete(id) }
    }
    this.snapshotData.unassigned.forEach(order => {
      const fingerprint = JSON.stringify([order.latitude, order.longitude, order.name])
      const previous = this.unassignedMarkers.get(order.id)
      if (previous?.fingerprint === fingerprint) { bounds.push(previous.marker.getLatLng()); return }
      previous?.marker.remove(); this.unassignedMarkers.delete(order.id)
      if (!validPoint(order.latitude, order.longitude)) return
      const tip = document.createElement("span"); tip.textContent = `#${order.id} · ${order.name}`
      const marker = this.L.circleMarker([order.latitude, order.longitude], { radius: 7, color: "#535D72", fillOpacity: .7, className: "ops-unassigned-marker" })
        .bindTooltip(tip).on("click", () => this.chooseOrder(order.id, true)).addTo(this.unassignedLayer)
      this.unassignedMarkers.set(order.id, { marker, fingerprint })
      bounds.push(marker.getLatLng())
    })
    this.locationsLayer.clearLayers()
    this.snapshotData.locations.forEach(point => {
      if (!validPoint(point.latitude, point.longitude)) return
      const recent = point.fresh && performance.now() - this.boardSeenAt < point.fresh_for_ms
      const label = document.createElement("span")
      label.textContent = `${point.name} · ${point.captured_at} · ±${Math.round(point.accuracy)} m · ${recent ? "reciente" : "sin actualizar"}`
      this.L.circleMarker([point.latitude, point.longitude], { color: recent ? "#3B82F6" : "#717A8D", radius: 10, fillOpacity: .8 }).bindTooltip(label).addTo(this.locationsLayer)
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
  filter() { this.applyFilters(); this.saveView() }
  applyFilters() {
    if (!this.snapshotData) return
    const visible = new Set(this.snapshotData.runs.filter(run =>
      (!this.driverFilterTarget.value || String(run.driver_id) === this.driverFilterTarget.value) &&
      (!this.vehicleFilterTarget.value || String(run.vehicle_id) === this.vehicleFilterTarget.value) &&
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
    this.selectedRunId = id; this.selectedStopId = null; this.selectedOrderId = null; this.applyFilters(); this.renderDetail()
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
    this.loadSelectedDetails()
    const stop = this.snapshotData.runs.find(run => run.id === runId)?.stops.find(row => row.id === stopId)
    if (stop && validPoint(stop.latitude, stop.longitude)) {
      this.map.setView([stop.latitude, stop.longitude], Math.max(this.map.getZoom(), 17))
      if (window.innerWidth > 820) this.map.panBy([Math.min(140, this.map.getSize().x * .22), 0], { animate: false })
    }
    this.detailTarget.querySelector(".ops-stop-detail")?.scrollIntoView({ block: "nearest" })
  }
  focusStop(event) { this.chooseStop(Number(event.currentTarget.dataset.runId), Number(event.currentTarget.dataset.stopId)) }
  selectOrder(event) { this.chooseOrder(Number(event.currentTarget.dataset.orderId), true) }
  chooseOrder(id, focus = false) {
    const order = this.snapshotData?.unassigned.find(row => row.id === id)
    if (!order) return
    this.selectedOrderId = id; this.selectedRunId = null; this.selectedStopId = null
    this.renderDetail(); this.applyFilters()
    this.loadSelectedDetails()
    this.boardTarget.querySelectorAll(".operations-order[data-order-id]").forEach(row => row.classList.toggle("selected", Number(row.dataset.orderId) === id))
    const marker = this.unassignedMarkers.get(id)?.marker
    if (focus && marker) { this.fitted = true; this.map.setView(marker.getLatLng(), Math.max(this.map.getZoom(), 16)) }
    if (window.innerWidth <= 820) this.showTab("detail")
  }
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
  showTab(tab) { this.element.dataset.mobileTab = tab; this.map?.invalidateSize({ pan: false }); this.saveView() }
  tab(event) { this.showTab(event.currentTarget.dataset.tab) }
  closeDetail() { this.selectedRunId = null; this.selectedStopId = null; this.selectedOrderId = null; this.renderDetail(); this.applyFilters(); if (window.innerWidth <= 820) this.showTab("map") }
  loadSelectedDetails() {
    const unassigned = this.snapshotData?.unassigned.find(row => row.id === this.selectedOrderId)
    const stop = this.snapshotData?.runs.find(row => row.id === this.selectedRunId)?.stops.find(row => row.id === this.selectedStopId)
    const ids = unassigned ? [unassigned.id] : (stop?.orders || []).map(row => row.id)
    ids.forEach(id => this.fetchOrderDetail(id))
  }
  async fetchOrderDetail(id) {
    if (this.orderDetails.has(id) || this.pendingDetails.has(id)) return
    this.pendingDetails.add(id)
    const signal = this.detailAbort.signal
    try {
      const url = this.orderDetailUrlValue.replace(":id", encodeURIComponent(id))
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", redirect: "error", signal, headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error("No se pudo consultar el detalle")
      const data = await response.json()
      if (data.id !== id) throw new Error("Detalle inesperado")
      if (signal.aborted) return
      this.orderDetails.set(id, data)
      if (this.connected && !this.editing && (this.selectedOrderId === id || this.selectedStopId)) this.renderDetail()
    } catch (error) {
      if (this.connected && error.name !== "AbortError") this.statusTarget.textContent = "El detalle de la entrega no se pudo actualizar. Elegí la parada nuevamente para reintentar."
    } finally { if (!signal.aborted) this.pendingDetails.delete(id) }
  }
  markEditing() { this.editing = true; this.confirmationMessage = null; this.statusTarget.textContent = "Edición en curso; los cambios nuevos se mostrarán al guardar o cancelar." }
  cancelEditing() { this.editing = false; this.renderDetail(); this.refresh() }
  editor(kind, action, fields, submitLabel) {
    const form = document.createElement("form")
    form.method = "post"; form.action = action; form.dataset.operationsEdit = kind
    form.dataset.action = "input->operations#markEditing change->operations#markEditing submit->operations#submitInline"
    const viewDate = document.createElement("input"); viewDate.type = "hidden"; viewDate.name = "view_date"; viewDate.value = this.dateTarget.value; form.append(viewDate)
    fields.forEach(({ label, name, value, choices, required = true }) => {
      const row = document.createElement("label"); row.className = "ops-edit-field"; row.textContent = label
      let input
      if (choices) {
        input = document.createElement("select")
        choices.forEach(([text, id]) => input.add(new Option(text, String(id))))
        input.value = value == null ? "" : String(value)
      } else {
        input = document.createElement(name.endsWith("[reason]") ? "textarea" : "input")
        if (input.tagName === "INPUT") { input.type = name.endsWith("[date]") ? "date" : "hidden"; input.value = value == null ? "" : String(value) }
        else input.maxLength = 500
      }
      input.name = name; input.required = required
      row.append(input); form.append(row)
    })
    const actions = document.createElement("div"); actions.className = "heading-actions"
    const submit = document.createElement("button"); submit.type = "submit"; submit.className = "btn btn-dark btn-sm"; submit.textContent = submitLabel
    const cancel = document.createElement("button"); cancel.type = "button"; cancel.className = "btn btn-white btn-sm"; cancel.dataset.action = "operations#cancelEditing"; cancel.textContent = "Cancelar"
    actions.append(submit, cancel); form.append(actions)
    const message = document.createElement("p"); message.setAttribute("role", "alert"); form.append(message)
    return form
  }
  dispatchEditor(order, sourceRunId = null) {
    const form = this.editor("dispatch", `/admin/operaciones/entregas/${order.id}/despachar`, [
      { label: "Motivo", name: "dispatch[reason]" },
      { label: "", name: "dispatch[revision]", value: order.revision, required: false }
    ], "Confirmar cambio")
    const modeRow = document.createElement("label"); modeRow.className = "ops-edit-field"; modeRow.textContent = "Operación"
    const mode = document.createElement("select")
    mode.add(new Option(sourceRunId ? "Transferir a otra hoja" : "Agregar a una hoja", "transfer"))
    mode.add(new Option("Reprogramar para otro día", "reschedule"))
    modeRow.append(mode)
    const dateRow = document.createElement("label"); dateRow.className = "ops-edit-field"; dateRow.textContent = "Fecha de la entrega"
    const date = document.createElement("input"); date.type = "date"; date.name = "dispatch[date]"; date.required = true
    date.min = this.snapshotData.current_date; date.value = order.date
    dateRow.append(date)
    const destinationRow = document.createElement("label"); destinationRow.className = "ops-edit-field"; destinationRow.textContent = "Hoja destino"
    const destination = document.createElement("select"); destination.name = "dispatch[target_run_id]"
    destinationRow.append(destination)
    const info = document.createElement("p"); info.className = "ops-dispatch-info"
    const available = this.snapshotData.destinations.filter(row => row.id !== sourceRunId)
    const updateInfo = () => {
      const target = available.find(row => String(row.id) === destination.value)
      if (mode.value === "transfer") info.textContent = target?.status === "draft" ? `La entrega pasará al ${target.date} y quedará en un borrador. El repartidor la recibirá solo después de publicarlo.` : target?.status === "in_progress" ? `La hoja del ${target.date} ya está en recorrido. Solo podés mover una entrega pendiente; el cambio llegará a la PWA al sincronizar.` : target ? `La entrega pasará al ${target.date}. El cambio llegará a la PWA al sincronizar.` : "Elegí una hoja compatible para continuar."
      else info.textContent = target?.status === "draft" ? "La entrega quedará en un borrador hasta su publicación." : "Elegí una nueva fecha. Podés dejar la entrega sin hoja o asignarla a una hoja de ese día."
    }
    const updateOptions = () => {
      const previous = destination.value
      const options = mode.value === "transfer" ? available : available.filter(row => row.date === date.value)
      destination.replaceChildren()
      destination.add(new Option(mode.value === "transfer" ? "Elegir hoja" : "Dejar sin asignar", ""))
      options.forEach(row => destination.add(new Option(`${row.date} · ${row.name} · ${row.published ? "Publicada" : "Borrador o publicación por resolver"} · ${row.driver || "Sin repartidor"} · ${row.vehicle || "Sin vehículo"}`, String(row.id))))
      if (options.some(row => String(row.id) === previous)) destination.value = previous
      destination.required = mode.value === "transfer"
      updateInfo()
    }
    mode.addEventListener("change", () => {
      if (mode.value === "reschedule") {
        date.readOnly = false
        date.min = order.date >= this.snapshotData.current_date ? this.nextDate(order.date) : this.snapshotData.current_date
        date.value = ""
      } else { date.value = order.date; date.readOnly = true }
      updateOptions()
    })
    destination.addEventListener("change", () => {
      if (mode.value === "transfer") {
        const target = available.find(row => String(row.id) === destination.value)
        date.value = target?.date || order.date
      }
      updateInfo()
    })
    date.addEventListener("change", () => {
      if (mode.value === "reschedule") destination.value = ""
      updateOptions()
    })
    date.readOnly = true
    updateOptions()
    form.insertBefore(modeRow, form.querySelector(".ops-edit-field"))
    form.insertBefore(dateRow, form.querySelector(".ops-edit-field:nth-of-type(2)"))
    form.insertBefore(destinationRow, form.querySelector(".ops-edit-field:nth-of-type(3)"))
    form.insertBefore(info, form.querySelector(".heading-actions"))
    return form
  }
  renderOrderDetail(order) {
    this.element.dataset.detailOpen = "true"
    const close = document.createElement("button"); close.type = "button"; close.className = "text-action ops-detail-close"; close.dataset.action = "operations#closeDetail"; close.textContent = "Cerrar detalle"
    const heading = document.createElement("h2"); heading.textContent = `${order.kind === "visit" ? "Visita" : "Entrega"} #${order.id} · ${order.name}`
    const address = document.createElement("p"); address.textContent = order.address
    const city = document.createElement("p"); city.textContent = order.city ? `Localidad: ${order.city}` : "Localidad sin informar"
    const schedule = document.createElement("p"); schedule.textContent = `Fecha ${order.date}${order.window_start ? ` · ventana ${order.window_start}–${order.window_end}` : order.preferred_time ? ` · horario preferido ${order.preferred_time}` : " · sin horario indicado"}`
    const location = document.createElement("p"); location.textContent = order.location_status === "ubicacion_pendiente" ? "Ubicación pendiente de verificación; disponible para planificación manual." : order.location_status === "fuera_de_cobertura" ? "Ubicación fuera de cobertura OSRM." : "Ubicación verificada."
    const elements = [close, heading, address, city, schedule, location]
    const detail = this.orderDetails.get(order.id)
    if (detail) {
      detail.items.forEach(item => { const line = document.createElement("p"); line.textContent = `${item.description} · ${item.requested} ${item.unit}`; elements.push(line) })
      if (detail.notes) { const notes = document.createElement("p"); notes.textContent = `Observaciones: ${detail.notes}`; elements.push(notes) }
      const action = document.createElement("details"); action.open = true
      const title = document.createElement("summary"); title.textContent = "Agregar o reprogramar"; action.append(title, this.dispatchEditor(detail))
      elements.push(action)
    } else { const loading = document.createElement("p"); loading.textContent = "Consultando productos y opciones…"; elements.push(loading) }
    const link = document.createElement("a"); link.href = `/admin/entregas/${order.id}`; link.className = "text-action"; link.textContent = "Ver detalle completo"; elements.push(link)
    this.detailTarget.replaceChildren(...elements)
  }
  nextDate(value) { const date = new Date(`${value}T12:00:00Z`); date.setUTCDate(date.getUTCDate() + 1); return date.toISOString().slice(0, 10) }
  rescheduleEditor(order) {
    const panel = document.createElement("details")
    const title = document.createElement("summary"); title.textContent = `Reprogramar para mañana · #${order.id}`
    const form = document.createElement("form"); form.method = "post"; form.action = "/admin/operaciones/cierre/reprogramar"
    form.dataset.action = "input->operations#markEditing change->operations#markEditing"
    const hidden = (name, value) => { const input = document.createElement("input"); input.type = "hidden"; input.name = name; input.value = value; form.append(input) }
    hidden("authenticity_token", document.querySelector('meta[name="csrf-token"]')?.content || "")
    hidden("date", this.dateTarget.value)
    hidden(`orders[${order.id}][selected]`, "1")
    hidden(`orders[${order.id}][revision]`, order.reschedule_revision)
    const dateLabel = document.createElement("label"); dateLabel.className = "ops-edit-field"; dateLabel.textContent = "Nueva fecha"
    const date = document.createElement("input"); date.type = "date"; date.name = "target_date"; date.required = true
    date.min = this.nextDate(order.date > this.snapshotData.current_date ? order.date : this.snapshotData.current_date)
    date.value = date.min; dateLabel.append(date)
    const reasonLabel = document.createElement("label"); reasonLabel.className = "ops-edit-field"; reasonLabel.textContent = "Motivo"
    const reason = document.createElement("textarea"); reason.name = "reason"; reason.required = true; reason.maxLength = 500; reasonLabel.append(reason)
    const note = document.createElement("p"); note.textContent = "Se creará un nuevo intento sin ruta. El resultado y las cantidades de hoy quedan en el historial."
    const submit = document.createElement("button"); submit.type = "submit"; submit.className = "btn btn-dark btn-sm"; submit.textContent = "Confirmar reprogramación"
    submit.dataset.turboConfirm = "¿Confirmás la reprogramación? Revisá antes si el repartidor tiene resultados sin sincronizar."
    form.append(dateLabel, reasonLabel, note, submit); panel.append(title, form)
    return panel
  }
  async submitInline(event) {
    event.preventDefault()
    const form = event.currentTarget
    const message = form.querySelector('[role="alert"]')
    message.textContent = "Guardando…"
    try {
      const response = await fetch(form.action, { method: "POST", body: new FormData(form), credentials: "same-origin", redirect: "error",
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" } })
      const result = await response.json().catch(() => ({}))
      if (!response.ok || result.ok !== true) throw new Error(result.error || "La operación cambió; actualizá y volvé a intentar.")
      this.editing = false
      this.confirmationMessage = result.destination_state === "draft" ? "Cambio confirmado por el servidor. La hoja sigue en borrador hasta publicarla." : result.destination_state === "unassigned" ? "Cambio confirmado por el servidor. La entrega quedó sin hoja." : "Cambio confirmado por el servidor. La PWA lo verá al sincronizar."
      this.renderStatus()
      await this.refresh()
      if (result.order_id && this.snapshotData) {
        const match = this.snapshotData.runs.flatMap(run => run.stops.map(stop => ({ run, stop }))).find(({ stop }) => stop.order_ids.includes(result.order_id))
        if (match) { this.selectedOrderId = null; this.selectedRunId = match.run.id; this.selectedStopId = match.stop.id; this.renderDetail(); this.loadSelectedDetails(); this.applyFilters() }
        else if (this.snapshotData.unassigned.some(order => order.id === result.order_id)) this.chooseOrder(result.order_id)
        else { this.selectedOrderId = null; this.selectedStopId = null; this.renderDetail() }
      }
    } catch (error) { message.textContent = error instanceof TypeError ? "Sin conexión. El cambio no se confirmó; reintentá." : error.message }
  }
  renderDetail() {
    if (!this.hasDetailTarget) return
    const unassigned = this.snapshotData?.unassigned.find(row => row.id === this.selectedOrderId)
    if (unassigned) { this.renderOrderDetail(unassigned); return }
    const run = this.snapshotData?.runs.find(row => row.id === this.selectedRunId)
    this.element.dataset.detailOpen = String(!!run)
    if (!run) { this.detailTarget.replaceChildren(); this.detailTarget.textContent = "Elegí una hoja o una parada para ver el detalle."; return }
    const close = document.createElement("button"); close.type = "button"; close.className = "text-action ops-detail-close"; close.dataset.action = "operations#closeDetail"; close.textContent = "Cerrar detalle"
    const heading = document.createElement("h2"); heading.textContent = run.name
    const summary = document.createElement("p"); summary.textContent = `${run.driver || "Sin repartidor"} · ${run.vehicle || "Sin vehículo"} · ${run.confirmed_stops}/${run.total_stops} con resultado · ${run.completed_stops} realizadas · ${run.failed_stops} intentadas sin éxito · ${run.pending_stops} sin confirmar · ${run.risk}${run.finish_at ? ` · fin estimado con GPS ${this.clock(run.finish_at)}` : run.planned_finish_at ? ` · fin planificado ${this.clock(run.planned_finish_at)} (sin GPS reciente)` : ""}${run.remaining_seconds != null ? ` · trabajo restante mínimo ${Math.ceil(run.remaining_seconds / 60)} min` : ""}`
    const riskDetail = document.createElement("p"); riskDetail.textContent = run.risk_detail
    const link = document.createElement("a"); link.href = `/admin/repartos/${run.id}`; link.className = "btn btn-secondary"; link.textContent = "Abrir hoja"
    const list = document.createElement("ol"); list.className = "ops-detail-stops"
    run.stops.forEach(stop => {
      const item = document.createElement("li"); item.dataset.stopId = stop.id
      const button = document.createElement("button")
      button.type = "button"; button.dataset.action = "operations#focusStop"; button.dataset.runId = run.id; button.dataset.stopId = stop.id
      button.textContent = `${stop.position}. ${stop.name} · ${this.stopLabel(stop)} · ${stop.order_count} ${stop.order_count === 1 ? "pedido" : "pedidos"}${stop.deadline_at ? ` · límite ${this.clock(stop.deadline_at)}` : ""}${stop.arrival_at ? ` · ETA ${this.clock(stop.arrival_at)}` : stop.planned_arrival_at ? ` · llegada planificada ${this.clock(stop.planned_arrival_at)}` : ""}${!validPoint(stop.latitude, stop.longitude) ? " · ubicación pendiente" : ""}${stop.routing_coverage === "fuera_de_cobertura" ? " · fuera de cobertura OSRM" : ""}`
      item.append(button); if (stop.id === this.selectedStopId) item.classList.add("selected"); list.append(item)
    })
    const elements = [close, heading, summary, riskDetail, link]
    if (["assigned", "in_progress"].includes(run.status)) {
      const actions = document.createElement("details"); const title = document.createElement("summary"); title.textContent = "Cambiar repartidor o vehículo"; actions.append(title)
      const warning = document.createElement("p"); warning.textContent = `${run.confirmed_stops} paradas ya tienen resultado; se conservan autoría, cantidades e historial. El dispositivo recibirá los cambios al sincronizar.`; actions.append(warning)
      actions.append(this.editor("driver", `/admin/operaciones/hojas/${run.id}/repartidor`, [
        { label: "Repartidor", name: "driver_change[driver_id]", choices: [["Elegir repartidor", ""], ...this.snapshotData.drivers.filter(driver => driver.id !== run.driver_id).map(driver => [driver.name, driver.id])] },
        { label: "Motivo", name: "driver_change[reason]" },
        { label: "", name: "driver_change[assignment_version]", value: run.assignment_version, required: false }
      ], "Confirmar repartidor"))
      actions.append(this.editor("vehicle", `/admin/operaciones/hojas/${run.id}/vehiculo`, [
        { label: "Vehículo", name: "vehicle_change[vehicle_id]", choices: [["Sin vehículo", ""], ...this.snapshotData.vehicles.map(vehicle => [vehicle.label, vehicle.id])], value: run.vehicle_id, required: false },
        { label: "Motivo", name: "vehicle_change[reason]" },
        { label: "", name: "vehicle_change[vehicle_version]", value: run.vehicle_version, required: false }
      ], "Confirmar vehículo"))
      elements.push(actions)
    }
    const selected = run.stops.find(stop => stop.id === this.selectedStopId)
    if (selected) {
      const card = document.createElement("section"); card.className = "ops-stop-detail"
      const name = document.createElement("h3"); name.textContent = `${selected.position}. ${selected.name}`
      const address = document.createElement("p"); address.textContent = selected.address
      const state = document.createElement("p")
      state.textContent = `${this.stopLabel(selected)} · ${selected.order_count} ${selected.order_count === 1 ? "pedido" : "pedidos"}${selected.deadline_at ? ` · límite ${this.clock(selected.deadline_at)}` : ""}${selected.arrival_at ? ` · ETA con GPS ${this.clock(selected.arrival_at)}` : selected.planned_arrival_at ? ` · llegada planificada ${this.clock(selected.planned_arrival_at)} (sin GPS reciente)` : " · ETA no disponible"}`
      card.append(name, address, state)
      if (selected.phone) { const phone = document.createElement("p"); phone.textContent = `Teléfono: ${selected.phone}`; card.append(phone) }
      if (selected.notes) { const notes = document.createElement("p"); notes.textContent = selected.notes; card.append(notes) }
      if (selected.confirmed_at) { const confirmed = document.createElement("p"); confirmed.textContent = `Confirmada por el servidor: ${this.clock(selected.confirmed_at)}`; card.append(confirmed) }
      ;(selected.orders || []).forEach(row => {
        const order = document.createElement("a"); order.href = `/admin/entregas/${row.id}`; order.className = "text-action"; order.textContent = `${row.kind === "visit" ? "Visita" : "Entrega"} #${row.id} · ${row.status}`
        card.append(order)
        const detail = this.orderDetails.get(row.id)
        if (!detail) { const loading = document.createElement("p"); loading.textContent = "Consultando productos…"; card.append(loading) }
        detail?.items.forEach(item => { const line = document.createElement("p"); line.textContent = `${item.description}: ${item.requested} ${item.unit} solicitados · ${item.delivered == null ? "entrega sin confirmar" : `${item.delivered} entregados`}`; card.append(line) })
        if (row.status === "pending" && detail?.revision) {
          const transfer = document.createElement("details"); const title = document.createElement("summary"); title.textContent = `Transferir o reprogramar #${row.id}`; transfer.append(title)
          transfer.append(this.dispatchEditor(detail, run.id))
          card.append(transfer)
        }
        if (row.status === "needs_attention" && detail?.reschedule_revision) card.append(this.rescheduleEditor({ ...detail, date: row.date }))
      })
      elements.push(card)
    }
    elements.push(list)
    this.detailTarget.replaceChildren(...elements)
  }
}
