import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { createRouteMap, numberedIcon, validLineGeometry, validPoint } from "route_map"

export default class extends Controller {
  static targets = ["board", "status", "dateTransition", "map", "mapStatus", "detail", "resultDialog", "date", "driverFilter", "vehicleFilter", "statusFilter", "zoneFilter", "riskFilter", "locationFilter", "unassignedToggle"]
  static values = { url: String, mapUrl: String, orderDetailUrl: String, tiles: String }

  connect() {
    this.connected = true
    this.currentDate = this.dateTarget.value
    this.initialDate = this.currentDate
    this.confirmedDate = this.currentDate
    this.requestEpoch = 0
    this.renderDateLabel()
    this.updatePlanningLink()
    this.restoreView()
    this.syncMapMode()
    this.runLayers = new Map()
    this.unassignedMarkers = new Map()
    this.selectedRunId = Number(new URLSearchParams(window.location.search).get("run_id")) || null
    this.initialRunId = this.selectedRunId
    this.selectedStopId = null
    this.selectedOrderId = null
    this.orderDetails = new Map()
    this.pendingDetails = new Set()
    this.detailAbort = new AbortController()
    this.boardSeenAt = performance.now()
    this.timer = setInterval(() => this.refresh(), 15000)
    this.statsObserver = new MutationObserver(() => this.syncHeaderSummary())
    this.statsObserver.observe(this.element.querySelector(".v2-follow-stats"), { childList: true, subtree: true, characterData: true })
    this.syncHeaderSummary()
    this.fetchMapData()
    this.initMap()
    this.renderStatus()
    if (this.element.dataset.toolPanel === "pending") this.openToolPanel("pending")
    if (window.location.hash === "#operations-close") queueMicrotask(() => this.showClosure())
  }
  disconnect() {
    this.saveView()
    this.connected = false
    clearInterval(this.timer); clearTimeout(this.debounce); clearTimeout(this.locationExpiry)
    this.request?.abort(); this.mapRequest?.abort(); this.detailAbort.abort(); this.mapResize?.disconnect(); this.statsObserver?.disconnect(); cancelAnimationFrame(this.resizeFrame); this.routeMap?.destroy()
  }
  boardTargetConnected() {
    if (this.connected && this.boardTarget.dataset.snapshotDate !== this.currentDate) return
    this.boardSeenAt = performance.now(); this.expireLocations()
    this.boardTarget.querySelectorAll(".operations-run[data-run-id]").forEach(card => card.classList.toggle("selected", Number(card.dataset.runId) === this.selectedRunId))
    const count = this.boardTarget.querySelectorAll(".operations-run[data-run-id]").length
    this.element.dataset.hasRuns = String(count > 0)
    this.syncHeaderSummary()
    const label = this.element.querySelector(".operations-rail-head h2 span")
    if (label) label.textContent = count
    const emptyLink = this.element.querySelector(".operations-empty-state a")
    if (emptyLink) { const url = new URL(emptyLink.href); url.searchParams.set("date", this.dateTarget.value); emptyLink.href = url.toString() }
    if (this.connected) this.renderStatus()
  }
  renderStatus() { if (this.hasBoardTarget && this.boardTarget.dataset.snapshotDate === this.currentDate) this.statusTarget.textContent = `${this.confirmationMessage ? `${this.confirmationMessage} ` : ""}● Actualizado ${this.boardTarget.dataset.updatedAt?.slice(0, 5) || "—"}` }
  stateKey(date = this.dateTarget.value) { return `follow-up:${this.element.dataset.companyId}:${this.element.dataset.userId}:${date}` }
  saveView(date = this.dateTarget.value) {
    try { sessionStorage.setItem(this.stateKey(date), JSON.stringify({
      driver: this.driverFilterTarget.value, vehicle: this.vehicleFilterTarget.value,
      status: this.statusFilterTarget.value, zone: this.zoneFilterTarget.value,
      risk: this.riskFilterTarget.checked, location: this.locationFilterTarget.checked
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
    } catch { /* Ignore unavailable or stale browser state. */ }
  }
  schedule() { clearTimeout(this.debounce); this.debounce = setTimeout(() => this.refresh(), 250) }
  renderDateLabel() {
    const value = this.dateTarget.value
    const day = new Date(`${value}T12:00:00`)
    const weekday = new Intl.DateTimeFormat("es-AR", { weekday: "short" }).format(day).replace(".", "")
    const date = new Intl.DateTimeFormat("es-AR", { day: "numeric", month: "short" }).format(day).replace(".", "")
    this.element.querySelector("[data-date-label]").textContent = `${weekday[0].toUpperCase()}${weekday.slice(1)} ${date}`
  }
  dateChanged() {
    if (!this.dateTarget.value) { this.dateTarget.value = this.currentDate; return }
    if ((this.hasUnsavedEdits() || this.hasActiveTransfer() || this.element.querySelector("dialog[open]")) && !window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y cambiar de fecha?")) {
      this.dateTarget.value = this.currentDate
      return
    }
    if (this.dateTarget.value === this.confirmedDate && this.boardTarget.dataset.snapshotDate === this.confirmedDate && this.currentDate !== this.confirmedDate) {
      this.restoreConfirmedDate()
      return
    }
    this.saveView(this.currentDate)
    if (this.currentDate === this.confirmedDate) {
      this.lastConfirmedBoard = this.boardTarget.cloneNode(true)
      this.lastConfirmedStats = this.element.querySelector("#operations-stats")?.cloneNode(true)
      this.lastConfirmedMapData = this.snapshotData
      this.lastConfirmedMapEtag = this.mapEtag
      this.lastConfirmedSelection = { runId: this.selectedRunId, stopId: this.selectedStopId, orderId: this.selectedOrderId }
    }
    this.currentDate = this.dateTarget.value
    this.requestEpoch += 1
    this.element.dataset.mobileTab = "list"
    this.syncMapMode()
    this.renderDateLabel()
    this.updatePlanningLink()
    this.showDateTransition("loading")
    this.ignoredEditForms ||= new WeakSet()
    this.element.querySelectorAll('form[data-action*="operations#markEditing"]').forEach(form => { this.ignoredEditForms.add(form); form.reset() })
    this.editing = false
    this.element.querySelector("#operations-bulk-transfer-form")?.reset()
    this.element.querySelectorAll('input[form="operations-bulk-transfer-form"]:checked').forEach(input => { input.checked = false })
    this.element.querySelectorAll("dialog[open]").forEach(dialog => dialog.close())
    this.confirmationMessage = null
    this.selectedRunId = null; this.selectedStopId = null; this.selectedOrderId = null; this.fitted = false; this.initialRunId = null
    this.element.dataset.toolPanel = ""; this.element.dataset.detailOpen = "false"; this.preSelectionView = null
    this.detailAbort.abort(); this.detailAbort = new AbortController(); this.orderDetails.clear(); this.pendingDetails.clear(); this.failedDetails?.clear()
    this.mapEtag = null; this.snapshotData = null
    this.zoneFilterTarget.replaceChildren(new Option("Todas", ""))
    this.request?.abort(); this.mapRequest?.abort(); this.loading = false
    this.runLayers.forEach(row => { row.line?.remove(); row.markers.forEach(marker => marker.remove()) })
    this.runLayers.clear(); this.stopsLayer?.clearLayers(); this.depotLayer?.clearLayers()
    this.unassignedLayer?.clearLayers(); this.unassignedMarkers.clear(); this.locationsLayer?.clearLayers()
    this.mapStatusTarget.textContent = "Cargando rutas de la fecha elegida…"
    this.refresh()
  }
  shortDate(date) { return new Intl.DateTimeFormat("es-AR", { day: "numeric", month: "short" }).format(new Date(`${date}T12:00:00`)).replace(".", "") }
  restoreConfirmedDate() {
    this.request?.abort(); this.mapRequest?.abort(); this.loading = false
    this.requestEpoch += 1
    this.currentDate = this.confirmedDate
    this.dateTarget.value = this.confirmedDate
    this.snapshotData = this.lastConfirmedMapData || null
    this.mapEtag = this.lastConfirmedMapEtag || null
    this.selectedRunId = this.lastConfirmedSelection?.runId || null
    this.selectedStopId = this.lastConfirmedSelection?.stopId || null
    this.selectedOrderId = this.lastConfirmedSelection?.orderId || null
    if (this.boardTarget.dataset.snapshotDate !== this.confirmedDate && this.lastConfirmedBoard) this.boardTarget.replaceWith(this.lastConfirmedBoard.cloneNode(true))
    const stats = this.element.querySelector("#operations-stats")
    if (stats?.dataset.snapshotDate !== this.confirmedDate && this.lastConfirmedStats) stats.replaceWith(this.lastConfirmedStats.cloneNode(true))
    this.renderDateLabel(); this.updatePlanningLink(); this.showDateTransition("ready"); this.renderStatus()
    const navigation = new URL(window.location.href)
    navigation.searchParams.set("date", this.confirmedDate)
    history.replaceState(history.state, "", navigation)
    if (this.snapshotData) { this.updateZones(); this.applyFilters(); this.renderMap(); this.renderDetail() }
    if (this.mapInitializationFailed) this.mapStatusTarget.textContent = "Mapa no disponible. Las hojas y entregas siguen operativas."
    this.refresh()
  }
  showDateTransition(state) {
    this.element.dataset.dateState = state
    this.dateTransitionTarget.hidden = state === "ready"
    this.element.querySelector("[data-operations-date-recovery]").hidden = state !== "failed"
    if (state === "ready") {
      const nextStep = this.element.querySelector(".operations-next-step")
      if (nextStep) nextStep.hidden = this.currentDate !== this.initialDate
      return
    }
    const requested = this.shortDate(this.currentDate)
    this.element.querySelector("[data-operations-date-message]").textContent = state === "loading" ? `Cargando rutas del ${requested}…` : `No se pudieron cargar las rutas del ${requested}.`
    this.statusTarget.textContent = state === "loading" ? `Consultando rutas del ${requested}…` : `Sin datos confirmados para el ${requested}.`
    const back = this.element.querySelector("[data-operations-return-date]")
    back.hidden = this.confirmedDate === this.currentDate
    back.textContent = `Volver al ${this.shortDate(this.confirmedDate)}`
  }
  retryDate() { this.showDateTransition("loading"); this.refresh() }
  returnToConfirmedDate() { this.restoreConfirmedDate() }
  updatePlanningLink() {
    const url = new URL(this.element.dataset.planningUrl, window.location.origin)
    url.searchParams.set("date", this.dateTarget.value)
    this.planningUrl = url.toString()
  }
  guardUpdate(event) {
    if (!["operations-board", "operations-stats"].includes(event.target.getAttribute("target"))) return
    const incoming = event.target.querySelector("template")?.content.firstElementChild
    const incomingDate = incoming?.dataset.snapshotDate
    const incomingRequest = incoming?.dataset.snapshotRequest
    if (incomingDate !== this.currentDate || (incomingRequest && incomingRequest !== String(this.requestEpoch)) || (this.element.dataset.dateState !== "ready" && !incomingRequest)) {
      event.detail.render = async () => {}
      return
    }
    const render = event.detail.render
    const targetId = event.target.getAttribute("target")
    const container = this.element.querySelector(`#${targetId}`)
    const open = container ? [...container.querySelectorAll("details[open]")].map(row => row.id || row.className) : []
    event.detail.render = async element => {
      if (this.hasUnsavedEdits() || this.hasActiveTransfer() || this.element.querySelector("dialog[open]")) { if (!this.confirmationMessage) this.statusTarget.textContent = "Hay datos nuevos. Terminá o cancelá la edición para actualizar."; return }
      await render(element)
      open.forEach(identifier => {
        const row = [...this.element.querySelectorAll(`#${targetId} details`)].find(item => item.id === identifier || item.className === identifier)
        if (row) row.open = true
      })
    }
  }
  async refresh() {
    if (!this.connected || this.loading || document.visibilityState === "hidden") return
    if (this.hasUnsavedEdits() || this.hasActiveTransfer() || this.element.querySelector("dialog[open]")) { if (!this.confirmationMessage) this.statusTarget.textContent = "Hay datos nuevos. Terminá o cancelá la edición para actualizar."; return }
    this.loading = true
    const request = new AbortController()
    this.request = request
    const url = new URL(this.urlValue, window.location.origin)
    url.searchParams.set("date", this.dateTarget.value)
    const epoch = ++this.requestEpoch
    url.searchParams.set("request_id", epoch)
    const requestedDate = this.dateTarget.value
    try {
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", redirect: "error", signal: AbortSignal.any([request.signal, AbortSignal.timeout(12000)]), headers: { Accept: "text/vnd.turbo-stream.html" } })
      if (!response.ok || !response.headers.get("content-type")?.includes("turbo-stream")) throw new Error("No se pudo verificar el estado")
      const html = await response.text()
      if (!this.connected || epoch !== this.requestEpoch || requestedDate !== this.dateTarget.value) return
      if (!this.hasUnsavedEdits() && !this.hasActiveTransfer() && !this.element.querySelector("dialog[open]")) {
        Turbo.renderStreamMessage(html)
        await this.waitForSnapshot(epoch, requestedDate)
        if (!this.connected || epoch !== this.requestEpoch) return
        this.confirmedDate = requestedDate
        this.showDateTransition("ready")
        this.renderStatus()
        const navigation = new URL(window.location.href)
        navigation.searchParams.set("date", requestedDate)
        navigation.searchParams.delete("run_id")
        history.replaceState(history.state, "", navigation)
        await this.fetchMapData()
      }
    } catch (error) {
      if (this.connected && epoch === this.requestEpoch && error.name !== "AbortError" && requestedDate === this.dateTarget.value) {
        if (requestedDate !== this.confirmedDate) this.showDateTransition("failed")
        else {
          if (this.element.dataset.dateState === "loading") this.showDateTransition("ready")
          this.statusTarget.textContent = `Sin actualización del servidor para el ${this.shortDate(requestedDate)}. Últimos datos confirmados a las ${this.boardTarget.dataset.updatedAt?.slice(0, 5) || "—"}. Reintentá.`
        }
      }
    }
    finally { if (this.request === request) this.loading = false }
  }
  waitForSnapshot(epoch, date) {
    const arrived = () => [this.element.querySelector("#operations-board"), this.element.querySelector("#operations-stats")].every(node =>
      node?.dataset.snapshotDate === date && node.dataset.snapshotRequest === String(epoch))
    if (arrived()) return Promise.resolve()
    return new Promise((resolve, reject) => {
      const observer = new MutationObserver(() => { if (arrived()) { clearTimeout(timeout); observer.disconnect(); resolve() } })
      observer.observe(this.element, { childList: true, subtree: true })
      const timeout = setTimeout(() => { observer.disconnect(); reject(new Error("No se pudo mostrar el tablero actualizado")) }, 3000)
    })
  }
  showPending() { this.openToolPanel("pending") }
  syncHeaderSummary() {
    const summary = document.querySelector("#v2-follow-summary")
    const counts = this.element.querySelector("#operations-stats .operations-summary-counts")
    if (!summary || !counts) return
    summary.querySelector("strong").textContent = counts.querySelector("strong")?.textContent || "0 rutas publicadas"
    summary.querySelector(".statsInfo").textContent = counts.querySelector("span")?.textContent || "0 paradas"
    this.element.dataset.pendingCount = this.element.querySelector("#operations-stats")?.dataset.unassignedCount || "0"
  }
  openRoutesDialog() {
    const dialog = document.querySelector("#modal")
    if (!dialog || dialog.open) return
    const create = (tag, className, label) => {
      const node = document.createElement(tag)
      node.className = className
      node.textContent = label
      if (tag === "button") node.type = "button"
      return node
    }
    dialog.className = ""
    dialog.replaceChildren()
    const head = create("div", "modhead between", "")
    const title = create("h2", "", `Rutas del ${this.element.querySelector("[data-date-label]")?.textContent || "día"}`)
    title.id = "modtitle"
    const close = create("button", "icon", "×")
    close.setAttribute("aria-label", "Cerrar")
    close.addEventListener("click", () => dialog.close())
    head.append(title, close)
    const body = create("div", "modbody", "")
    const routes = [...this.boardTarget.querySelectorAll(".operations-run[data-run-id]")]
    const pending = Number(this.element.dataset.pendingCount || 0)
    body.append(create("p", "", `${pending} clientes pendientes de asignar`))
    if (!routes.length) body.append(create("p", "", "No hay rutas publicadas para esta fecha."))
    routes.forEach(card => {
      const button = create("button", "driverPick", "")
      const name = card.querySelector(".operations-run-heading strong")?.textContent || "Sin conductor"
      const status = card.querySelector(".status-pill")?.textContent || "Por iniciar"
      const meta = card.querySelector(".operations-run-meta")?.textContent?.trim() || ""
      const text = create("span", "", "")
      text.append(create("b", "", name), create("small", "below", `${meta} · ${status}`))
      button.append(text)
      button.addEventListener("click", () => { dialog.close(); this.chooseRun(Number(card.dataset.runId), true) })
      body.append(button)
    })
    const tools = create("details", "", "")
    tools.append(create("summary", "", "Más opciones"))
    for (const [label, action] of [["Transferir pendientes", "showPending"], ["Revisar cierre", "showClosure"], ["Novedades", "showNews"], ["Filtros", "showFilters"], ["Actualizar", "refresh"]]) {
      const button = create("button", "slot", label)
      button.addEventListener("click", () => { dialog.close(); this[action]() })
      tools.append(button)
    }
    body.append(tools)
    const foot = create("div", "modfoot", "")
    const all = create("button", "ghost", "Todas las rutas")
    all.addEventListener("click", () => { dialog.close(); this.allRoutes() })
    const plan = create("a", "primary", "Nueva ruta")
    plan.href = this.planningUrl
    foot.append(all, plan)
    dialog.append(head, body, foot)
    dialog.showModal()
  }
  showNews() { this.openToolPanel("news") }
  showFilters() { if (!this.allRoutes()) return; this.element.querySelector(".operations-filter-tools").open = true }
  confirmLeaveDetail() {
    if (!this.hasUnsavedEdits() && !this.hasActiveTransfer() && !this.element.querySelector("dialog[open]")) return true
    if (!window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y continuar?")) return false
    this.editing = false
    this.ignoredEditForms ||= new WeakSet()
    this.element.querySelectorAll('form[data-action*="operations#markEditing"]').forEach(form => { this.ignoredEditForms.add(form); form.reset() })
    this.element.querySelector("#operations-bulk-transfer-form")?.reset()
    this.element.querySelectorAll('input[form="operations-bulk-transfer-form"]:checked').forEach(input => { input.checked = false })
    this.element.querySelectorAll("dialog[open]").forEach(dialog => dialog.close())
    this.confirmationMessage = null
    this.schedule()
    return true
  }
  openToolPanel(name) {
    if (!this.confirmLeaveDetail()) return false
    this.selectedRunId = null; this.selectedStopId = null; this.selectedOrderId = null
    this.element.dataset.detailOpen = "false"; this.element.dataset.toolPanel = name
    const section = this.boardTarget.querySelector(name === "pending" ? "#operations-pending" : name === "closure" ? "#operations-close" : ".operations-news")
    if (section) section.open = true
    this.element.querySelector(".operations-sidebar")?.scrollTo({ top: 0 })
    return true
  }
  showIncidents(event) {
    event.preventDefault()
    const runId = Number(event.currentTarget.dataset.runId), stopId = Number(event.currentTarget.dataset.stopId)
    if (runId && stopId && this.snapshotData?.runs.some(run => run.id === runId)) { this.chooseStop(runId, stopId); return }
    if (!this.confirmLeaveDetail()) return
    this.incidentListOpen = true
    this.element.dataset.toolPanel = ""
    this.renderDetail()
  }
  bulkDestinationChanged(event) { this.element.querySelector("[data-bulk-revision]").value = event.currentTarget.selectedOptions[0]?.dataset.revision || "" }
  hasActiveTransfer() {
    if (this.element.dataset.toolPanel !== "pending") return false
    const form = this.element.querySelector("#operations-bulk-transfer-form")
    return !!form && (this.element.querySelector('input[form="operations-bulk-transfer-form"]:checked') || form.querySelector("textarea")?.value.trim() || form.querySelector("select")?.value)
  }
  allRoutes() {
    if (!this.confirmLeaveDetail()) return false
    this.incidentListOpen = false
    this.element.dataset.toolPanel = ""
    this.closeDetail()
    if (this.preSelectionScroll !== undefined) this.element.querySelector(".operations-sidebar").scrollTop = this.preSelectionScroll
    this.preSelectionScroll = undefined
    if (this.preSelectionView && this.map) this.map.setView(this.preSelectionView.center, this.preSelectionView.zoom, { animate: false })
    else this.fitVisible()
    this.preSelectionView = null
    this.saveView()
    return true
  }
  showClosure() {
    this.openToolPanel("closure")
  }
  async initMap() {
    try {
      const lat = Number(this.element.dataset.depotLat), lng = Number(this.element.dataset.depotLng)
      const depot = this.element.dataset.depotLat && this.element.dataset.depotLng && validPoint(lat, lng) ? [lat, lng] : undefined
      this.routeMap = await createRouteMap(this.mapTarget, { tilesUrl: this.tilesValue, center: depot, zoom: 13, referenceStyle: true,
        tileError: () => { this.tileFailed = true; this.mapStatusTarget.dataset.error = "true"; this.mapStatusTarget.textContent = "No se pudieron cargar las teselas. Las rutas y listas siguen disponibles." } })
      if (!this.routeMap || !this.connected) return
      this.L = this.routeMap.L; this.map = this.routeMap.map
      this.map.zoomControl?.setPosition("bottomleft")
      this.mapResize = new ResizeObserver(() => {
        if (!this.mapTarget.clientWidth || !this.mapTarget.clientHeight) return
        cancelAnimationFrame(this.resizeFrame)
        this.resizeFrame = requestAnimationFrame(() => { if (this.connected) this.map.invalidateSize({ pan: false }) })
      })
      this.mapResize.observe(this.mapTarget)
      this.depotLayer = this.L.layerGroup().addTo(this.map)
      this.routesLayer = this.L.layerGroup().addTo(this.map)
      this.stopsLayer = this.L.layerGroup().addTo(this.map)
      this.unassignedLayer = this.L.layerGroup().addTo(this.map)
      this.locationsLayer = this.L.layerGroup().addTo(this.map)
      this.map.on("zoomend", () => this.renderClusters())
      this.renderMap()
    } catch { if (this.connected) { this.mapInitializationFailed = true; this.mapStatusTarget.textContent = "Mapa no disponible. Las hojas y entregas siguen operativas." } }
  }
  async fetchMapData() {
    if (!this.connected) return
    this.mapRequest?.abort(); const request = new AbortController(); this.mapRequest = request
    const epoch = this.requestEpoch
    const requestedDate = this.dateTarget.value
    const url = new URL(this.mapUrlValue, window.location.origin)
    url.searchParams.set("date", requestedDate)
    try {
      const headers = { Accept: "application/json" }
      if (this.mapEtag) headers["If-None-Match"] = this.mapEtag
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", signal: request.signal, headers })
      if (response.status === 304) return
      if (!response.ok) throw new Error("Mapa sin actualizar")
      const data = await response.json()
      if (!this.connected || request !== this.mapRequest || epoch !== this.requestEpoch || data.date !== requestedDate) return
      // Keep the old ETag when an editor opened while this request was in flight.
      if (this.hasUnsavedEdits() || this.hasActiveTransfer() || this.element.querySelector("dialog[open]")) {
        this.statusTarget.textContent = "Hay datos nuevos. Terminá o cancelá la edición para actualizar."
        return
      }
      this.mapEtag = response.headers.get("ETag")
      this.detailAbort.abort(); this.detailAbort = new AbortController(); this.pendingDetails.clear(); this.orderDetails.clear()
      this.snapshotData = data; this.updateZones(); this.applyFilters(); this.renderDetail(); this.renderMap(); this.loadSelectedDetails()
      if (this.mapInitializationFailed) this.mapStatusTarget.textContent = "Mapa no disponible. Las hojas y entregas siguen operativas."
      const initialRunId = this.initialRunId
      this.initialRunId = null
      if (initialRunId && this.selectedRunId === initialRunId) this.chooseRun(initialRunId, true)
    } catch (error) {
      if (this.connected && request === this.mapRequest && epoch === this.requestEpoch && error.name !== "AbortError") {
        console.error("Operations map update failed", error)
        this.mapStatusTarget.dataset.error = "true"; this.mapStatusTarget.textContent = "No se pudieron obtener las paradas y el detalle. Reintentá la actualización."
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
    if (stop.outcome === "no_merchandise") return "Visita realizada sin mercadería"
    if (stop.outcome === "partial") return "Entrega parcial"
    if (stop.outcome === "attention" && stop.status === "completed") return "Requiere revisión"
    return ({ pending: "Sin confirmar", completed: "Realizada", closed: "Local cerrado", not_attended: "No atendido", rejected: "Rechazada", rescheduled: "Reprogramada" })[stop.status] || "Resultado por revisar"
  }
  orderLabel(row) {
    if (row.kind === "visit") return row.status === "pending" ? "Visita sin confirmar" : "Visita realizada"
    if (row.fulfillment === "partial") return "Entrega parcial"
    if (row.fulfillment === "full") return "Entrega completa"
    return ({ pending: "Entrega pendiente", needs_attention: "Entrega pendiente", completed: "Entrega completa", cancelled: "Cancelada" })[row.status] || "Resultado por revisar"
  }
  referencePin(label, kind, extraClass = "") {
    const contents = kind === "depot" ? '<svg class="ic" width="16" height="16" viewBox="0 0 24 24" aria-hidden="true"><use href="#ic-Warehouse"></use></svg>' : String(label)
    return this.L.divIcon({ className: `realPin ${extraClass}`, iconSize: [34, 42], iconAnchor: [17, 38], tooltipAnchor: [0, -31],
      html: `<div class="markerBall ${kind}"><span>${contents}</span></div>` })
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
          const outcome = stop.outcome || stop.status
          const label = ["full", "no_merchandise", "completed"].includes(outcome) ? "✓" : ["partial", "attention", "closed", "not_attended", "rejected"].includes(outcome) ? "!" : stop.position
          const marker = this.L.marker([stop.latitude, stop.longitude], { icon: this.referencePin(label, `numbered ${outcome}`, "ops-stop-pin"), title: `${stop.position}. ${stop.name} · ${this.stopLabel(stop)}` })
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
      this.L.marker([depot.latitude, depot.longitude], { icon: this.referencePin("", "depot", "ops-depot-pin"), title: "Depósito", interactive: false, keyboard: false }).addTo(this.depotLayer)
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
    this.renderLocations()
    if (!this.fitted && bounds.length) { this.map.fitBounds(bounds, { paddingTopLeft: [54, 86], paddingBottomRight: [48, 84], maxZoom: bounds.length === 1 ? 13 : 16, animate: false }); this.fitted = true }
    this.applyFilters(); this.renderDetail()
    this.mapStatusTarget.dataset.error = String(!!this.tileFailed)
    this.mapStatusTarget.textContent = this.tileFailed ? "No se pudieron cargar las teselas. Las rutas siguen disponibles en la lista." : ""
  }
  renderLocations() {
    if (!this.locationsLayer || !this.snapshotData) return
    this.locationsLayer.clearLayers()
    this.snapshotData.locations.forEach(point => {
      if (this.selectedRunId && this.snapshotData.runs.find(run => run.id === this.selectedRunId)?.driver_id !== point.id) return
      if (!this.selectedRunId && !this.snapshotData.runs.some(run => run.driver_id === point.id && this.runLayers.get(run.id)?.visible)) return
      if (!validPoint(point.latitude, point.longitude)) return
      const recent = point.fresh && performance.now() - this.boardSeenAt < point.fresh_for_ms
      const label = document.createElement("span")
      label.textContent = `${point.name} · ${point.captured_at} · ±${Math.round(point.accuracy)} m · ${recent ? "reciente" : "sin actualizar"}`
      this.L.circleMarker([point.latitude, point.longitude], { color: recent ? "#3B82F6" : "#717A8D", radius: 10, fillOpacity: .8 }).bindTooltip(label).addTo(this.locationsLayer)
    })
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
    if (this.snapshotData && !this.hasUnsavedEdits() && !this.hasActiveTransfer() && !this.element.querySelector("dialog[open]")) this.renderMap()
    if (remaining.length) this.locationExpiry = setTimeout(() => this.expireLocations(), Math.min(...remaining) + 10)
  }
  filter() { this.applyFilters(); this.saveView() }
  clearFilters() {
    for (const input of [this.driverFilterTarget, this.vehicleFilterTarget, this.statusFilterTarget, this.zoneFilterTarget]) input.value = ""
    this.riskFilterTarget.checked = false
    this.locationFilterTarget.checked = false
    this.applyFilters()
    this.saveView()
  }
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
    const empty = this.boardTarget.querySelector("[data-operations-filter-empty]")
    if (empty) empty.hidden = visible.size > 0 || this.snapshotData.runs.length === 0
    this.runLayers.forEach((row, id) => {
      const show = visible.has(id)
      if (row.line) {
        if (show && (!this.selectedRunId || this.selectedRunId === id)) row.line.addTo(this.routesLayer); else row.line.remove()
        row.line.setStyle({ opacity: this.selectedRunId && this.selectedRunId !== id ? .22 : 1, weight: this.selectedRunId === id ? 6 : 4 })
      }
      row.visible = show
    })
    this.renderClusters()
    this.renderLocations()
    if (this.unassignedLayer && this.map) {
      if (this.unassignedToggleTarget.checked) this.unassignedLayer.addTo(this.map); else this.unassignedLayer.remove()
    }
  }
  renderClusters() {
    if (!this.stopsLayer || !this.map) return
    this.stopsLayer.clearLayers()
    const cells = new Map()
    this.runLayers.forEach((row, runId) => {
      if (!row.visible) return
      if (this.selectedRunId && this.selectedRunId !== runId) return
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
    if (!this.confirmLeaveDetail()) return false
    this.initialRunId = null
    const sameRun = this.selectedRunId === id
    if (sameRun && this.selectedStopId == null && !focus && !this.incidentListOpen && !this.element.dataset.toolPanel) return true
    if (!this.selectedRunId && this.map) {
      this.preSelectionView = { center: this.map.getCenter(), zoom: this.map.getZoom() }
      this.preSelectionScroll = this.element.querySelector(".operations-sidebar").scrollTop
    }
    this.incidentListOpen = false; this.element.dataset.toolPanel = ""
    this.selectedRunId = id; this.selectedStopId = null; this.selectedOrderId = null; this.applyFilters(); this.renderDetail()
    if (!sameRun) this.element.querySelector(".operations-sidebar").scrollTop = 0
    this.boardTarget.querySelectorAll("[data-run-id]").forEach(card => card.classList.toggle("selected", Number(card.dataset.runId) === id))
    const row = this.runLayers.get(id)
    if (focus && row) {
      const points = row.markers.map(marker => marker.getLatLng())
      const padding = { padding: [45, 45], animate: false }
      if (row.line) this.map.fitBounds(row.line.getBounds(), { ...padding, maxZoom: 14 })
      else if (points.length) this.map.fitBounds(points, { ...padding, maxZoom: 14 })
      else if (this.snapshotData.depot && validPoint(this.snapshotData.depot.latitude, this.snapshotData.depot.longitude)) this.map.setView([this.snapshotData.depot.latitude, this.snapshotData.depot.longitude], 13, { animate: false })
    }
    if (window.innerWidth <= 820) this.map?.invalidateSize({ pan: false })
    return true
  }
  chooseStop(runId, stopId) {
    if (this.selectedRunId === runId && this.selectedStopId === stopId && !this.incidentListOpen && !this.element.dataset.toolPanel) {
      this.loadSelectedDetails()
      return true
    }
    if (!this.chooseRun(runId)) return false
    this.selectedStopId = stopId; this.renderDetail()
    this.loadSelectedDetails()
    const stop = this.snapshotData.runs.find(run => run.id === runId)?.stops.find(row => row.id === stopId)
    if (this.map && stop && validPoint(stop.latitude, stop.longitude)) {
      this.map.setView([stop.latitude, stop.longitude], Math.max(this.map.getZoom(), 17), { animate: false })
    }
    this.detailTarget.querySelector(`.ops-detail-stops li[data-stop-id="${stopId}"] > .cardStop > button`)?.scrollIntoView({ block: "center" })
    return true
  }
  focusStop(event) {
    const runId = Number(event.currentTarget.dataset.runId)
    const stopId = Number(event.currentTarget.dataset.stopId)
    if (this.chooseStop(runId, stopId) === false) return
    this.detailTarget.querySelector(`.ops-detail-stops li[data-stop-id="${stopId}"] > .cardStop > button`)?.focus({ preventScroll: true })
  }
  selectOrder(event) { this.chooseOrder(Number(event.currentTarget.dataset.orderId), true) }
  chooseOrder(id, focus = false) {
    if (!this.confirmLeaveDetail()) return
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
    if (!this.map || !this.L) return
    const bounds = this.L.latLngBounds([])
    this.runLayers.forEach((row, id) => {
      if (!row.visible || (this.selectedRunId && id !== this.selectedRunId)) return
      if (row.line && this.map.hasLayer(this.routesLayer)) bounds.extend(row.line.getBounds())
      if (this.map.hasLayer(this.stopsLayer)) row.markers.forEach(marker => bounds.extend(marker.getLatLng()))
    })
    if (this.map.hasLayer(this.locationsLayer)) this.locationsLayer.eachLayer(marker => bounds.extend(marker.getLatLng()))
    const padding = { paddingTopLeft: [54, 86], paddingBottomRight: [48, 84], animate: false }
    if (bounds.isValid()) this.map.fitBounds(bounds, { ...padding, maxZoom: bounds.getNorthEast().equals(bounds.getSouthWest()) ? 13 : 16 })
    else if (this.snapshotData?.depot && validPoint(this.snapshotData.depot.latitude, this.snapshotData.depot.longitude))
      this.map.fitBounds([[this.snapshotData.depot.latitude, this.snapshotData.depot.longitude]], { ...padding, maxZoom: 13 })
  }
  syncMapMode() { this.element.querySelector("#sharedArea")?.classList.toggle("showmap", this.element.dataset.mobileTab === "map") }
  showTab(tab) { this.element.dataset.mobileTab = tab; this.syncMapMode(); this.map?.invalidateSize({ pan: false }); this.saveView() }
  toggleMobileMap() { this.showTab(this.element.dataset.mobileTab === "map" ? "list" : "map") }
  tab(event) { this.showTab(event.currentTarget.dataset.tab) }
  closeDetail() { if (!this.confirmLeaveDetail()) return false; this.selectedRunId = null; this.selectedStopId = null; this.selectedOrderId = null; this.incidentListOpen = false; this.renderDetail(); this.applyFilters(); this.map?.invalidateSize({ pan: false }); return true }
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
      if (this.failedDetails?.delete(id)) this.renderStatus()
      if (this.connected && !this.hasUnsavedEdits() && (this.selectedOrderId === id || this.selectedStopId)) this.renderDetail()
    } catch (error) {
      if (this.connected && error.name !== "AbortError") {
        this.failedDetails ||= new Set()
        this.failedDetails.add(id)
        this.statusTarget.textContent = "El detalle de la entrega no se pudo actualizar. Elegí la parada nuevamente para reintentar."
      }
    } finally { if (!signal.aborted) this.pendingDetails.delete(id) }
  }
  formSignature(form) { return JSON.stringify([...new FormData(form).entries()]) }
  hasUnsavedEdits() {
    const dirty = [...this.element.querySelectorAll('form[data-action*="operations#markEditing"]')]
      .some(form => !this.ignoredEditForms?.has(form) && this.formSignature(form) !== form.initialSignature)
    this.editing = dirty
    return dirty
  }
  markEditing(event) {
    if (this.ignoredEditForms?.has(event.currentTarget)) return
    this.editGeneration = (this.editGeneration || 0) + 1
    if (!this.hasUnsavedEdits()) return
    this.confirmationMessage = null
    this.statusTarget.textContent = "Edición en curso; los cambios nuevos se mostrarán al guardar o cancelar."
  }
  cancelEditing(event) { this.ignoredEditForms ||= new WeakSet(); this.ignoredEditForms.add(event.currentTarget.closest("form")); this.editing = false; this.renderDetail(); this.refresh() }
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
    form.initialSignature = this.formSignature(form)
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
    form.initialSignature = this.formSignature(form)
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
    form.initialSignature = this.formSignature(form)
    return panel
  }
  async submitInline(event) {
    event.preventDefault()
    const form = event.currentTarget
    const submittedGeneration = this.editGeneration
    const message = form.querySelector('[role="alert"]')
    message.textContent = "Guardando…"
    try {
      const response = await fetch(form.action, { method: "POST", body: new FormData(form), credentials: "same-origin", redirect: "error",
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" } })
      const result = await response.json().catch(() => ({}))
      if (!response.ok || result.ok !== true) throw new Error(result.error || "La operación cambió; actualizá y volvé a intentar.")
      this.ignoredEditForms ||= new WeakSet()
      this.ignoredEditForms.add(form)
      this.editing = false
      this.confirmationMessage = result.destination_state === "draft" ? "Cambio confirmado por el servidor. La hoja sigue en borrador hasta publicarla." : result.destination_state === "unassigned" ? "Cambio confirmado por el servidor. La entrega quedó sin hoja." : "Cambio confirmado por el servidor. La PWA lo verá al sincronizar."
      this.renderStatus()
      await this.refresh()
      if (this.editGeneration === submittedGeneration) { this.editing = false; this.renderStatus() }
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
    const rail = this.element.querySelector(".operations-sidebar")
    const railScroll = rail?.scrollTop
    const focusedStopId = document.activeElement?.closest?.(".ops-detail-stops li")?.dataset.stopId
    const priorStop = this.detailTarget.querySelector(".ops-stop-detail")
    const sameStop = priorStop?.dataset.stopId === String(this.selectedStopId)
    const priorMeta = sameStop ? priorStop.querySelector(".ops-stop-meta") : null
    const metaOpen = priorMeta?.open || false
    const metaFocused = priorMeta?.querySelector(":scope > summary") === document.activeElement
    const openTransfers = new Set(sameStop ? [...priorStop.querySelectorAll(".ops-stop-meta > details[open] > summary")].map(summary => summary.textContent) : [])
    if (this.incidentListOpen) {
      this.element.dataset.detailOpen = "true"
      const heading = document.createElement("h2"); heading.textContent = "Incidencias para resolver"
      const source = this.boardTarget.querySelector("#operations-incidents")
      const list = document.createElement("div"); list.className = "ops-incident-list"
      source?.querySelectorAll("p").forEach(row => list.append(row.cloneNode(true)))
      this.detailTarget.replaceChildren(heading, list)
      return
    }
    const unassigned = this.snapshotData?.unassigned.find(row => row.id === this.selectedOrderId)
    if (unassigned) { this.renderOrderDetail(unassigned); return }
    const run = this.snapshotData?.runs.find(row => row.id === this.selectedRunId)
    this.element.dataset.detailOpen = String(!!run)
    if (!run) { this.detailTarget.replaceChildren(); return }
    const back = document.createElement("button"); back.type = "button"; back.className = "link ops-detail-back"; back.dataset.action = "operations#allRoutes"; back.textContent = "← Todas las rutas"
    const heading = document.createElement("h2"); heading.className = "reviewTitle"
    const color = document.createElement("i"); color.className = "dotWho"; color.style.setProperty("--clr", run.color); color.style.setProperty("--sz", "13px")
    heading.append(color, document.createTextNode(` ${run.driver || "Sin repartidor"}`))
    this.detailTarget.style.setProperty("--who", run.color)
    const routeName = document.createElement("small"); routeName.className = "ops-route-name"; routeName.textContent = `${this.element.querySelector("[data-date-label]")?.textContent || this.currentDate} · ${run.departure} · ${run.name}`
    const summary = document.createElement("div"); summary.className = "tripBox ops-route-summary"
    if (run.vehicle) { const vehicle = document.createElement("small"); vehicle.textContent = run.vehicle; summary.append(vehicle) }
    const summaryTitle = document.createElement("b"); summaryTitle.textContent = `${run.package_count} ${run.package_count === 1 ? "paquete" : "paquetes"}${run.package_capacity != null ? ` / ${run.package_capacity}` : ""} · ${run.status === "assigned" ? "Por iniciar" : run.status === "in_progress" ? "En curso" : "Finalizada"}`; summary.append(summaryTitle)
    const progress = document.createElement("div"); progress.className = "progressTrack"
    const bar = document.createElement("div"); bar.style.width = `${run.total_stops ? Math.min(100, run.confirmed_stops * 100 / run.total_stops) : 0}%`; bar.style.background = run.color; progress.append(bar); summary.append(progress)
    const count = document.createElement("small"); count.textContent = `${run.confirmed_stops} de ${run.total_stops} con resultado`; summary.append(count)
    const locatedStops = run.stops.filter(stop => validPoint(stop.latitude, stop.longitude)).length
    const missingStops = run.stops.filter(stop => !validPoint(stop.latitude, stop.longitude))
    const coverage = document.createElement("div"); coverage.className = "ops-route-coverage"
    const coverageText = document.createElement("p")
    const hasRoute = validLineGeometry(run.geometry)
    const sharedLocation = this.snapshotData.locations.find(point => point.id === run.driver_id && validPoint(point.latitude, point.longitude))
    const depotLocated = this.snapshotData.depot && validPoint(this.snapshotData.depot.latitude, this.snapshotData.depot.longitude)
    const mapDescription = locatedStops || hasRoute || sharedLocation ? "" : depotLocated ? ". El mapa solo muestra el depósito." : ". El mapa no tiene puntos de esta ruta ni depósito ubicados."
    coverageText.textContent = `${locatedStops} de ${run.total_stops} paradas ubicadas${missingStops.length ? ` · ${missingStops.length} sin ubicación` : ""}${mapDescription}`
    coverage.append(coverageText)
    if (hasRoute && !locatedStops) { const routeNote = document.createElement("p"); routeNote.textContent = "Se muestra un recorrido calculado; las paradas no tienen coordenadas vigentes."; coverage.append(routeNote) }
    if (sharedLocation && !locatedStops) { const gpsNote = document.createElement("p"); gpsNote.textContent = `Última posición compartida por ${run.driver}: ${sharedLocation.captured_at} (${sharedLocation.fresh ? "reciente" : "sin actualizar"}).`; coverage.append(gpsNote) }
    this.element.dataset.routeWithoutMapPoints = String(!locatedStops && !hasRoute && !sharedLocation)
    if (missingStops.length) {
      const review = document.createElement("button"); review.type = "button"; review.className = "text-action"; review.textContent = "Revisar direcciones"
      review.addEventListener("click", () => this.chooseStop(run.id, missingStops[0].id))
      coverage.append(review)
    }
    const riskDetail = document.createElement("p"); riskDetail.textContent = run.risk_detail
    const link = document.createElement("a"); link.href = `/admin/repartos/${run.id}`; link.className = "text-action"; link.textContent = "Abrir hoja"
    const issueRoute = document.createElement("a")
    issueRoute.href = `/admin/incidencias?${new URLSearchParams({ report: "1", date: this.currentDate, delivery_run_id: run.id })}`
    issueRoute.className = "text-action"
    issueRoute.textContent = "Reportar incidencia en la ruta"
    const print = document.createElement("a"); print.href = `/admin/repartos/${run.id}/imprimir`; print.className = "text-action ops-print-link"; print.textContent = "Imprimir hoja"; print.target = "_blank"; print.rel = "noopener"
    const list = document.createElement("ol"); list.className = "ops-detail-stops"
    run.stops.forEach(stop => {
      const item = document.createElement("li"); item.className = "ops-stop-entry"; item.dataset.stopId = stop.id
      const stopCard = document.createElement("div"); stopCard.className = "cardStop"
      const button = document.createElement("button")
      button.type = "button"; button.className = "stopLine"; button.dataset.action = "operations#focusStop"; button.dataset.runId = run.id; button.dataset.stopId = stop.id
      button.setAttribute("aria-expanded", String(stop.id === this.selectedStopId))
      if (stop.id === this.selectedStopId) button.setAttribute("aria-controls", `ops-stop-detail-${stop.id}`)
      const number = document.createElement("span"); number.className = `index ops-stop-number ${stop.outcome || stop.status}`; number.textContent = String(stop.position)
      const text = document.createElement("span"); text.className = "stopTxt ops-stop-text"
      const name = document.createElement("strong"); name.textContent = stop.name
      const label = document.createElement("small"); label.textContent = `${this.stopLabel(stop)}${!validPoint(stop.latitude, stop.longitude) ? " · Ubicación pendiente" : ""}`
      const address = document.createElement("small"); address.textContent = stop.address
      const load = document.createElement("small"); load.className = "loadTxt"; load.textContent = stop.package_count ? `${stop.package_count} ${stop.package_count === 1 ? "paquete" : "paquetes"}` : "Visita"
      text.append(name, address, load, label); button.append(number, text)
      const resultLink = document.createElement("a")
      resultLink.href = `/admin/repartos/${run.id}/visitas/${stop.id}/edit`
      resultLink.className = "resultButton"; resultLink.dataset.action = "operations#openResult"
      resultLink.textContent = `${stop.status === "pending" ? "Pendiente" : stop.status === "completed" ? "Realizada" : "Fallida"} · Registrar resultado`
      stopCard.append(button); if (stop.id === this.selectedStopId) stopCard.classList.add("selected")
      item.append(stopCard, resultLink)
      if (stop.status === "pending") {
        const issueStop = document.createElement("a")
        issueStop.href = `/admin/incidencias?${new URLSearchParams({ report: "1", date: this.currentDate, delivery_run_id: run.id, visit_id: stop.id })}`
        issueStop.className = "text-action"
        issueStop.textContent = "Reportar incidencia"
        item.append(issueStop)
      }
      list.append(item)
    })
    const footer = document.createElement("div"); footer.className = "actionsBottom ops-detail-footer"
    const loadPlan = document.createElement("a"); loadPlan.href = `/admin/repartos/${run.id}/plan-carga`; loadPlan.className = "ghost"; loadPlan.textContent = "Ver carga"
    print.className = "primary ops-print-link"
    const footerRow = document.createElement("div"); footerRow.className = "row"; footerRow.append(loadPlan, print); footer.append(footerRow)
    const elements = [back, heading, routeName, summary, issueRoute, ...(missingStops.length || !locatedStops ? [coverage] : []), list]
    let routeActions = null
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
      routeActions = actions
    }
    const selected = run.stops.find(stop => stop.id === this.selectedStopId)
    if (selected) {
      const card = document.createElement("section"); card.className = "ops-stop-detail"; card.dataset.stopId = selected.id; card.id = `ops-stop-detail-${selected.id}`
      const attention = selected.orders?.some(row => row.status === "needs_attention")
      if (attention) card.classList.add("incident")
      const brief = document.createElement("p"); brief.className = "ops-stop-brief"; brief.textContent = `${selected.address} · ${selected.order_count} ${selected.order_count === 1 ? "pedido" : "pedidos"}${selected.deadline_at ? ` · límite ${this.clock(selected.deadline_at)}` : ""}`
      const meta = document.createElement("details"); meta.className = "ops-stop-meta"; meta.open = metaOpen
      const metaTitle = document.createElement("summary"); metaTitle.textContent = "Datos y pedidos"; meta.append(metaTitle)
      const state = document.createElement("p")
      state.textContent = selected.arrival_at ? `ETA con GPS ${this.clock(selected.arrival_at)}` : selected.planned_arrival_at ? `Llegada planificada ${this.clock(selected.planned_arrival_at)} (sin GPS reciente)` : "ETA no disponible"
      card.append(brief)
      if (selected.phone) { const phone = document.createElement("p"); phone.textContent = `Teléfono: ${selected.phone}`; card.append(phone) }
      if (!validPoint(selected.latitude, selected.longitude) && selected.customer_id) { const addressLink = document.createElement("a"); addressLink.href = `/admin/clientes/${selected.customer_id}`; addressLink.className = "text-action"; addressLink.textContent = "Revisar dirección del cliente"; card.append(addressLink) }
      meta.append(state)
      if (selected.notes) { const notes = document.createElement("p"); notes.textContent = selected.notes; meta.append(notes) }
      if (selected.confirmed_at) { const confirmed = document.createElement("p"); confirmed.textContent = `Confirmada por el servidor: ${this.clock(selected.confirmed_at)}`; meta.append(confirmed) }
      ;(selected.orders || []).forEach(row => {
        const order = document.createElement("a"); order.href = `/admin/entregas/${row.id}`; order.className = "text-action"; order.textContent = `${row.kind === "visit" ? "Visita" : "Entrega"} #${row.id} · ${this.orderLabel(row)}`
        meta.append(order)
        const detail = this.orderDetails.get(row.id)
        if (!detail) { const loading = document.createElement("p"); loading.textContent = "Consultando productos…"; meta.append(loading) }
        detail?.items.forEach(item => { const line = document.createElement("p"); line.textContent = `${item.description}: ${item.requested} ${item.unit} solicitados · ${item.delivered == null ? "entrega sin confirmar" : `${item.delivered} entregados`}`; meta.append(line) })
        if (row.status === "pending" && detail?.revision) {
          const transfer = document.createElement("details"); const title = document.createElement("summary"); title.textContent = `Transferir o reprogramar #${row.id}`; transfer.open = openTransfers.has(title.textContent); transfer.append(title)
          transfer.append(this.dispatchEditor(detail, run.id))
          meta.append(transfer)
        }
        if (row.status === "needs_attention" && detail?.reschedule_revision) card.append(this.rescheduleEditor({ ...detail, date: row.date }))
      })
      card.append(meta)
      list.querySelector(`li[data-stop-id="${selected.id}"]`)?.append(card)
    }
    if (routeActions) elements.push(routeActions)
    const more = document.createElement("details"); more.className = "ops-route-more"
    const moreTitle = document.createElement("summary"); moreTitle.textContent = "Datos y acciones de la ruta"
    const location = this.snapshotData.locations.find(point => point.id === run.driver_id)
    const gps = document.createElement("p")
    gps.textContent = location ? `Última posición compartida: ${location.captured_at} · ±${Math.round(location.accuracy)} m · ${location.fresh ? "reciente" : "sin actualizar"}. El avance usa solo resultados confirmados.` : "Sin ubicación compartida. El avance usa solo resultados confirmados."
    more.append(moreTitle, coverageText.cloneNode(true), gps, riskDetail, link)
    elements.push(more, footer)
    this.detailTarget.replaceChildren(...elements)
    if (rail && railScroll != null) rail.scrollTop = railScroll
    if (focusedStopId) this.detailTarget.querySelector(`.ops-detail-stops li[data-stop-id="${focusedStopId}"] > .cardStop > button`)?.focus({ preventScroll: true })
    if (metaFocused) this.detailTarget.querySelector(".ops-stop-meta > summary")?.focus({ preventScroll: true })
  }

  async openResult(event) {
    event.preventDefault()
    if (this.resultDialogTarget.open) return
    const url = event.currentTarget.href
    try {
      const response = await fetch(`${url}.json`, { credentials: "same-origin", headers: { Accept: "application/json" }, cache: "no-store" })
      if (!response.ok) throw new Error("No se pudo consultar la visita. Reintentá.")
      this.resultVisit = await response.json()
      this.resultUrl = url.replace(/\/edit$/, "")
      this.resultOutcome = null
      const dialog = this.resultDialogTarget
      dialog.querySelector("[data-result-customer]").textContent = this.resultVisit.customer_name
      dialog.querySelector("[data-result-details]").replaceChildren()
      dialog.querySelector("[data-result-details]").hidden = true
      dialog.querySelector("[data-result-submit]").hidden = true
      dialog.querySelector("[data-result-error]").hidden = true
      const choices = dialog.querySelector("[data-result-choices]")
      choices.replaceChildren()
      const names = [["completed", "Realizada", "Check"], ["not_attended", "Fallida", "X"], ["pending", "Pendiente", "Clock3"]]
      names.forEach(([status, label, icon]) => {
        const button = document.createElement("button")
        button.type = "button"; button.className = `slot${this.resultVisit.status === status ? " active" : ""}`
        button.disabled = this.resultVisit.status !== "pending" && this.resultVisit.status !== status
        button.innerHTML = `<span class="pic"><svg class="ic" width="18" height="18" aria-hidden="true"><use href="#ic-${icon}"></use></svg></span><span class="rowtext"><b>${label}</b></span>`
        button.addEventListener("click", () => this.chooseResult(status))
        choices.append(button)
      })
      dialog.querySelector("[data-result-help]").textContent = this.resultVisit.status === "pending" ? "Registrá el resultado confirmado de esta visita." : "Este resultado ya quedó confirmado y conserva su historial."
      dialog.showModal()
      choices.querySelector("button:not(:disabled)")?.focus()
    } catch (error) {
      this.statusTarget.textContent = error.message
    }
  }

  chooseResult(status) {
    if (status === "pending") { this.closeResult(); return }
    if (this.resultVisit.status !== "pending") return
    this.resultOutcome = status
    const details = this.resultDialogTarget.querySelector("[data-result-details]")
    details.replaceChildren()
    const addField = (title, control) => { const label = document.createElement("label"); label.className = "field"; const span = document.createElement("span"); span.textContent = title; label.append(span, control); details.append(label) }
    if (status === "completed") this.resultVisit.items.forEach((item, index) => {
      const input = document.createElement("input")
      input.type = "number"; input.required = true; input.min = "0"; input.step = ["unit", "pack", "bag", "box"].includes(item.unit) ? "1" : "0.001"
      input.name = `visit[delivery_items_attributes][${index}][delivered_quantity]`
      input.dataset.itemId = item.id
      addField(`${item.description} · ${item.planned_quantity} ${item.unit} solicitados · cantidad entregada`, input)
    })
    const reason = document.createElement("select")
    reason.name = "visit[failure_reason]"; reason.required = status !== "completed"
    const reasons = [["", "Sin incidencia"], ["shortage", "Faltante de mercadería"], ["damaged", "Mercadería dañada"], ["customer_request", "Pedido del cliente"], ["absent", "Cliente ausente"], ["closed", "Comercio cerrado"], ["rejected", "Entrega rechazada"], ["other", "Otro motivo"]]
    reasons.forEach(([value, label]) => reason.add(new Option(label, value)))
    addField(status === "completed" ? "Motivo si hubo una entrega parcial" : "Motivo de la visita fallida", reason)
    const notes = document.createElement("input")
    notes.name = "visit[notes]"; notes.type = "text"; notes.maxLength = 250
    addField("Observaciones", notes)
    details.hidden = false
    this.resultDialogTarget.querySelector("[data-result-submit]").hidden = false
    this.resultDialogTarget.querySelector("[data-result-error]").hidden = true
    details.querySelector("input,select")?.focus()
  }

  closeResult() {
    if (this.resultBusy) return
    const details = this.resultDialogTarget.querySelector("[data-result-details]")
    if (this.resultOutcome && (details.querySelector("input")?.value || details.querySelector("select")?.value) && !window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y continuar?")) return
    this.resultDialogTarget.close(); this.resultOutcome = null
  }
  cancelResult(event) { event.preventDefault(); this.closeResult() }

  async submitResult(event) {
    event.preventDefault()
    if (!this.resultOutcome || this.resultBusy || !event.currentTarget.reportValidity()) return
    const form = event.currentTarget, data = new FormData(form)
    data.set("visit[status]", this.resultOutcome); data.set("visit[receipt_version]", "1")
    this.resultVisit.items.forEach((item, index) => {
      if (this.resultOutcome === "completed") data.set(`visit[delivery_items_attributes][${index}][id]`, item.id)
    })
    const submit = form.querySelector("[data-result-submit]")
    const errorBox = form.querySelector("[data-result-error]")
    this.resultBusy = true; submit.disabled = true; errorBox.hidden = true
    try {
      const response = await fetch(`${this.resultUrl}.json`, { method: "PATCH", credentials: "same-origin", headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }, body: data })
      const body = await response.json()
      if (!response.ok) throw new Error(body.errors?.join(" · ") || "No se pudo confirmar el resultado.")
      this.resultOutcome = null; this.resultDialogTarget.close()
      await this.refresh(); await this.fetchMapData()
    } catch (error) { errorBox.textContent = error.message; errorBox.hidden = false }
    finally { this.resultBusy = false; submit.disabled = false }
  }
}
