import { Controller } from "@hotwired/stimulus"
import { createRouteMap, numberedIcon, validLineGeometry, validPoint } from "route_map"

export default class extends Controller {
  static targets = ["date", "search", "zone", "timeFilter", "unlocated", "order", "orderCheck", "selectionCount", "draft", "revision", "targetRun", "targetRevision", "map", "mapStatus", "run", "transferCheck", "actionError"]
  static values = { mapUrl: String, tiles: String }

  connect() {
    this.connected = true
    this.selectedRunId = null
    this.orderMarkers = new Map()
    this.stopMarkers = new Map()
    this.lines = new Map()
    this.restoreView()
    const requestedRun = Number(new URLSearchParams(window.location.search).get("run_id"))
    if (requestedRun && this.runTargets.some(row => Number(row.dataset.runId) === requestedRun)) this.selectedRunId = requestedRun
    this.initMap()
    this.selectionChanged()
  }

  disconnect() {
    if (!this.skipSave) this.saveView()
    this.connected = false
    this.request?.abort()
    this.routeMap?.destroy()
  }

  async initMap() {
    try {
      this.routeMap = await createRouteMap(this.mapTarget, {
        tilesUrl: this.tilesValue,
        tileError: () => { this.tileFailed = true; this.mapStatusTarget.textContent = "Teselas no disponibles. Las entregas y hojas siguen en las listas." }
      })
      if (!this.routeMap || !this.connected) return
      this.L = this.routeMap.L
      this.map = this.routeMap.map
      this.linesLayer = this.L.layerGroup().addTo(this.map)
      this.stopsLayer = this.L.layerGroup().addTo(this.map)
      this.ordersLayer = this.L.layerGroup().addTo(this.map)
      this.depotLayer = this.L.layerGroup().addTo(this.map)
      this.request = new AbortController()
      const url = new URL(this.mapUrlValue, window.location.origin)
      url.searchParams.set("date", this.dateTarget.value)
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", signal: this.request.signal, headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error("Mapa sin datos")
      const data = await response.json()
      if (!this.connected || data.date !== this.dateTarget.value) return
      this.renderMap(data)
    } catch (error) {
      if (this.connected && error.name !== "AbortError") this.mapStatusTarget.textContent = "Mapa sin actualizar. Podés continuar con las listas y reintentar cargando la página."
    }
  }

  renderMap(data) {
    const bounds = []
    if (data.depot && validPoint(data.depot.latitude, data.depot.longitude)) {
      this.L.marker([data.depot.latitude, data.depot.longitude], { icon: numberedIcon(this.L, "D", "depot"), title: "Depósito" }).addTo(this.depotLayer)
      bounds.push([data.depot.latitude, data.depot.longitude])
    }
    data.runs.forEach(run => {
      if (validLineGeometry(run.geometry)) {
        const line = this.L.geoJSON(run.geometry, { style: { color: run.color, weight: 4, opacity: .7 } }).addTo(this.linesLayer)
        line.eachLayer(part => part.on("click", () => this.chooseRun(run.id)))
        this.lines.set(run.id, line)
        bounds.push(line.getBounds().getNorthWest(), line.getBounds().getSouthEast())
      }
      run.stops.forEach(stop => {
        if (!validPoint(stop.latitude, stop.longitude)) return
        const marker = this.L.marker([stop.latitude, stop.longitude], { icon: numberedIcon(this.L, stop.position, `ops-stop-pin ${stop.outcome || stop.status}`), title: `${stop.position}. ${stop.name}` })
        const tooltip = document.createElement("span")
        tooltip.textContent = `${run.name} · ${stop.position}. ${stop.name} · ${stop.status}`
        marker.bindTooltip(tooltip).on("click", () => this.chooseRun(run.id, stop.id)).addTo(this.stopsLayer)
        this.stopMarkers.set(stop.id, marker)
        bounds.push(marker.getLatLng())
      })
    })
    const unassignedGroups = new Map()
    data.unassigned.forEach(order => {
      if (!validPoint(order.latitude, order.longitude)) return
      const key = `${order.latitude.toFixed(6)},${order.longitude.toFixed(6)}`
      if (!unassignedGroups.has(key)) unassignedGroups.set(key, [])
      unassignedGroups.get(key).push(order)
    })
    unassignedGroups.forEach(orders => {
      const order = orders[0]
      const tooltip = document.createElement("span")
      tooltip.textContent = `Sin ruta · ${orders.length} ${orders.length === 1 ? "pedido" : "pedidos"} · ${orders.map(item => item.name).join(", ")}`
      const marker = this.L.marker([order.latitude, order.longitude], { icon: numberedIcon(this.L, orders.length, "daily-unassigned-pin"), title: `${orders.length} pedidos sin ruta` })
      marker.orderIds = orders.map(item => String(item.id))
      marker.bindTooltip(tooltip).on("click", () => this.chooseOrders(marker.orderIds)).addTo(this.ordersLayer)
      marker.orderIds.forEach(id => this.orderMarkers.set(id, marker))
      bounds.push(marker.getLatLng())
    })
    if (bounds.length) this.map.fitBounds(bounds, { padding: [35, 35], maxZoom: 13 })
    if (this.savedMapView && validPoint(this.savedMapView.latitude, this.savedMapView.longitude) && Number.isFinite(this.savedMapView.zoom)) {
      this.map.setView([this.savedMapView.latitude, this.savedMapView.longitude], this.savedMapView.zoom)
    }
    this.mapStatusTarget.textContent = `${data.unassigned.length} pedidos sin ruta con ubicación · ${data.runs.reduce((total, run) => total + run.stops.length, 0)} paradas en hojas.${data.depot ? "" : " Depósito sin configurar."}${this.tileFailed ? " Teselas no disponibles." : ""}`
    if (this.selectedRunId) {
      this.runTargets.forEach(row => row.classList.toggle("selected", row.dataset.runId === String(this.selectedRunId)))
      this.lines.forEach((line, id) => line.setStyle({ weight: id === this.selectedRunId ? 6 : 3, opacity: id === this.selectedRunId ? 1 : .3 }))
    }
    this.filter()
    this.selectionChanged()
  }

  chooseOrders(ids) {
    const row = this.orderTargets.find(item => item.dataset.orderId === ids[0])
    if (!row) return
    const checks = ids.map(id => this.orderTargets.find(item => item.dataset.orderId === id)?.querySelector("input[type=checkbox]")).filter(Boolean)
    const selected = checks.every(check => check.checked)
    checks.forEach(check => { check.checked = !selected })
    this.selectionChanged()
    this.showTab("orders")
    row.scrollIntoView({ block: "nearest" })
    checks[0]?.focus()
  }

  chooseRun(id, stopId = null) {
    this.selectedRunId = id
    this.runTargets.forEach(row => row.classList.toggle("selected", row.dataset.runId === String(id)))
    this.lines.forEach((line, key) => line.setStyle({ weight: key === id ? 6 : 3, opacity: key === id ? 1 : .3 }))
    const card = this.runTargets.find(row => row.dataset.runId === String(id))
    this.showTab("runs")
    card?.scrollIntoView({ block: "nearest" })
    if (stopId) this.stopMarkers.get(stopId)?.openTooltip()
  }

  focusRun(event) {
    const id = Number(event.currentTarget.dataset.runId)
    this.chooseRun(id)
    const line = this.lines.get(id)
    if (line) this.map.fitBounds(line.getBounds(), { padding: [35, 35], maxZoom: 14 })
    else {
      const points = [...this.stopMarkers.entries()].filter(([stopId]) => this.runTargets.find(row => row.dataset.runId === String(id))?.querySelector(`[data-stop-id="${stopId}"]`)).map(([, marker]) => marker.getLatLng())
      if (points.length) this.map.fitBounds(points, { padding: [35, 35], maxZoom: 14 })
    }
  }

  focusStop(event) {
    const marker = this.stopMarkers.get(Number(event.currentTarget.dataset.stopId))
    this.chooseRun(Number(event.currentTarget.dataset.runId), Number(event.currentTarget.dataset.stopId))
    if (marker) { this.map.setView(marker.getLatLng(), Math.max(this.map.getZoom(), 14)); marker.openTooltip() }
  }

  fitVisible() {
    const points = [...this.orderMarkers.entries()].filter(([id]) => {
      const row = this.orderTargets.find(item => item.dataset.orderId === id)
      return row && !row.hidden
    }).map(([, marker]) => marker.getLatLng())
    this.stopMarkers.forEach(marker => points.push(marker.getLatLng()))
    if (points.length) this.map.fitBounds(points, { padding: [35, 35], maxZoom: 14 })
  }

  filter() {
    const query = this.searchTarget.value.trim().toLocaleLowerCase("es")
    this.orderTargets.forEach(row => {
      const hasPoint = this.orderMarkers.has(row.dataset.orderId)
      const visible = (!query || row.dataset.search.includes(query)) && (!this.zoneTarget.value || row.dataset.zone === this.zoneTarget.value) && (!this.timeFilterTarget.value || row.dataset.time === this.timeFilterTarget.value) && (!this.unlocatedTarget.checked || !hasPoint)
      row.hidden = !visible
    })
    new Set(this.orderMarkers.values()).forEach(marker => {
      const visible = marker.orderIds.some(id => this.orderTargets.find(row => row.dataset.orderId === id && !row.hidden))
      if (visible) this.ordersLayer.addLayer(marker)
      else this.ordersLayer.removeLayer(marker)
    })
  }

  selectVisible() { this.orderTargets.filter(row => !row.hidden).forEach(row => { row.querySelector("input[type=checkbox]").checked = true }); this.selectionChanged() }
  clearSelection() { this.orderCheckTargets.forEach(check => { check.checked = false }); this.selectionChanged() }
  selectionChanged() {
    const count = this.orderCheckTargets.filter(check => check.checked).length
    this.selectionCountTarget.textContent = `${count} ${count === 1 ? "pedido seleccionado" : "pedidos seleccionados"}`
    this.orderTargets.forEach(row => row.classList.toggle("selected", row.querySelector("input[type=checkbox]").checked))
    new Set(this.orderMarkers.values()).forEach(marker => {
      const selected = marker.orderIds.some(id => this.orderTargets.find(row => row.dataset.orderId === id)?.querySelector("input[type=checkbox]").checked)
      marker.setIcon(numberedIcon(this.L, marker.orderIds.length, selected ? "daily-unassigned-pin chosen" : "daily-unassigned-pin"))
    })
  }

  draftChanged() { this.revisionTarget.value = this.draftTarget.selectedOptions[0]?.dataset.revision || "" }
  targetChanged() { this.targetRevisionTarget.value = this.targetRunTarget.selectedOptions[0]?.dataset.revision || "" }
  async moveStop(event) {
    const card = event.currentTarget.closest(".daily-planning-run")
    const stops = [...card.querySelectorAll(".daily-planning-stops > li")]
    const index = stops.indexOf(event.currentTarget.closest("li"))
    const next = index + (event.currentTarget.dataset.direction === "up" ? -1 : 1)
    if (next < 0 || next >= stops.length) return
    const ids = stops.map(stop => stop.dataset.visitId)
    ;[ids[index], ids[next]] = [ids[next], ids[index]]
    await this.requestChange(card.dataset.reorderUrl, "PATCH", { visit_ids: ids, run_revision: card.dataset.revision })
  }
  async removeOrder(event) {
    if (!window.confirm("¿Quitar este pedido del borrador? Volverá a Sin ruta.")) return
    const card = event.currentTarget.closest(".daily-planning-run")
    await this.requestChange(event.currentTarget.dataset.url, "DELETE", { run_revision: card.dataset.revision })
  }
  async requestChange(url, method, payload) {
    this.actionErrorTarget.textContent = "Guardando cambio…"
    try {
      const response = await fetch(url, { method, credentials: "same-origin", headers: {
        Accept: "application/json", "Content-Type": "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || ""
      }, body: JSON.stringify(payload) })
      const result = response.headers.get("content-type")?.includes("application/json") ? await response.json() : {}
      if (!response.ok || result.ok !== true) throw new Error(result.error || "No se pudo confirmar el cambio con el servidor")
      if (!this.connected) return
      this.saveView()
      window.location.reload()
    } catch (error) { if (this.connected) this.actionErrorTarget.textContent = `${error instanceof TypeError ? "Sin conexión con el servidor" : error.message}. Se conserva la vista anterior.` }
  }
  stateKey() { return `daily-planning:${this.element.dataset.companyId}:${this.dateTarget.value}` }
  saveView() {
    try {
      const center = this.map?.getCenter()
      sessionStorage.setItem(this.stateKey(), JSON.stringify({
        search: this.searchTarget.value, zone: this.zoneTarget.value, timeFilter: this.timeFilterTarget.value, unlocated: this.unlocatedTarget.checked,
        selected: this.orderTargets.filter(row => row.querySelector("input[type=checkbox]").checked).map(row => row.dataset.orderId),
        orderScroll: this.element.querySelector(".daily-planning-orders .daily-planning-scroll")?.scrollTop,
        runScroll: this.element.querySelector(".daily-planning-runs .daily-planning-scroll")?.scrollTop,
        selectedRunId: this.selectedRunId,
        mobileTab: this.element.dataset.mobileTab,
        map: center && { latitude: center.lat, longitude: center.lng, zoom: this.map.getZoom() }
      }))
    } catch { /* Storage can be unavailable; planning still works. */ }
  }
  restoreView() {
    try {
      const saved = JSON.parse(sessionStorage.getItem(this.stateKey()) || "null")
      if (!saved) return
      sessionStorage.removeItem(this.stateKey())
      this.searchTarget.value = saved.search || ""
      this.zoneTarget.value = saved.zone || ""
      this.timeFilterTarget.value = saved.timeFilter || ""
      this.unlocatedTarget.checked = saved.unlocated === true
      this.orderTargets.forEach(row => { row.querySelector("input[type=checkbox]").checked = saved.selected?.includes(row.dataset.orderId) || false })
      this.element.querySelector(".daily-planning-orders .daily-planning-scroll").scrollTop = saved.orderScroll || 0
      this.element.querySelector(".daily-planning-runs .daily-planning-scroll").scrollTop = saved.runScroll || 0
      this.element.dataset.mobileTab = saved.mobileTab || "orders"
      this.selectedRunId = saved.selectedRunId
      this.savedMapView = saved.map
      this.filter()
    } catch { /* Ignore stale browser state. */ }
  }
  submitAssign(event) { if (!this.orderCheckTargets.some(check => check.checked)) { event.preventDefault(); this.selectionCountTarget.textContent = "Seleccioná al menos un pedido" } }
  submitTransfer(event) {
    const selected = this.transferCheckTargets.filter(check => check.checked)
    const target = this.element.querySelector('select[name="target_run_id"]')?.value
    if (!selected.length) { event.preventDefault(); window.alert("Seleccioná al menos un pedido pendiente") }
    else if (selected.some(check => check.closest(".daily-planning-run")?.dataset.runId === target)) { event.preventDefault(); window.alert("Elegí una hoja diferente de las hojas de origen seleccionadas") }
    else if (!window.confirm("¿Confirmás la transferencia de los pedidos pendientes seleccionados?")) event.preventDefault()
  }
  changeDate() {
    if ((this.orderCheckTargets.some(check => check.checked) || this.transferCheckTargets.some(check => check.checked)) && !window.confirm("La selección sin guardar se perderá al cambiar de fecha. ¿Continuar?")) { this.dateTarget.value = this.dateTarget.defaultValue; return }
    this.skipSave = true
    window.location.assign(`${window.location.pathname}?date=${encodeURIComponent(this.dateTarget.value)}`)
  }
  tab(event) { this.showTab(event.currentTarget.dataset.tab) }
  showTab(tab) {
    this.element.dataset.mobileTab = tab
    this.element.querySelectorAll(".daily-planning-tabs button").forEach(button => {
      if (button.dataset.tab === tab) button.setAttribute("aria-current", "page")
      else button.removeAttribute("aria-current")
    })
    if (tab === "map" && this.map) requestAnimationFrame(() => {
      this.map.invalidateSize({ pan: false })
      if (!this.mobileMapShown) { this.fitVisible(); this.mobileMapShown = true }
    })
  }
}
