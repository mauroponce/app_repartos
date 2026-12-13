import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { createRouteMap, numberedIcon, validLineGeometry, validPoint } from "route_map"

export default class extends Controller {
  static targets = ["date", "search", "zone", "timeFilter", "unlocated", "order", "orderCheck", "selectionCount", "draft", "revision", "targetRun", "targetRevision", "map", "mapStatus", "run", "transferCheck", "actionError", "publicationSuccess", "liveStatus", "applyUpdates", "quickPanel", "summary", "initialCustomerSearch", "initialCustomerResults"]

  summaryTargetConnected() { this.linkPublishedRun() }

  linkPublishedRun() {
    const summary = this.element.querySelector("#daily-planning-summary")
    if (!this.lastPublishedRunUrl || this.lastPublishedDate !== this.dateTarget.value || summary?.dataset.state !== "assigned") return false
    const follow = summary.querySelector(".planning-general-follow")
    if (!follow) return false
    follow.href = this.lastPublishedRunUrl
    this.publicationSuccessTarget.hidden = true
    this.element.dataset.publicationSuccess = "false"
    return true
  }
  static values = { mapUrl: String, statusUrl: String, selectionStatusUrl: String, statusEtag: String, tiles: String }

  connect() {
    this.connected = true
    this.selectedRunId = null
    this.orderMarkers = new Map()
    this.stopMarkers = new Map()
    this.lines = new Map()
    this.statusEtag = this.statusEtagValue || null
    this.lastStatusCheck = Date.now()
    this.restoreView()
    this.detailOpen = new Map([...this.element.querySelectorAll(".daily-planning-run details")].map(detail => [this.detailKey(detail), detail.open]))
    this.closedRunDetails = new Set()
    this.selectedTransferNames = new Set(this.transferCheckTargets.filter(check => check.checked).map(check => check.name))
    const requestedOrders = new URLSearchParams(window.location.search).getAll("order_ids[]")
    this.orderCheckTargets.forEach(check => { if (requestedOrders.includes(check.value)) check.checked = true })
    const requestedRun = Number(new URLSearchParams(window.location.search).get("run_id"))
    if (requestedRun && this.runTargets.some(row => Number(row.dataset.runId) === requestedRun)) this.selectedRunId = requestedRun
    this.initMap()
    this.selectionChanged()
    this.syncWorkspace()
    this.formBaselines = new WeakMap()
    this.captureFormBaselines()
    this.driverWorkBaseline = this.formState(this.element.querySelector(".planning-driver-optimization"))
    this.driverSelectionChanged()
    if (this.element.dataset.customerId) requestAnimationFrame(() => {
      if (!this.connected) return
      this.openCustomerStop({ currentTarget: this.element })
      if (this.element.dataset.quickKind === "visit") {
        const quick = this.application.getControllerForElementAndIdentifier(this.quickPanelTarget, "quick-stop")
        const radio = quick?.formTarget.querySelector('[name="quick_stop[operation_kind]"][value="visit"]')
        if (radio) { radio.checked = true; quick.kindChanged() }
      }
    })
    if (requestedRun && this.runTargets.some(row => Number(row.dataset.runId) === requestedRun && row.dataset.editable === "true")) {
      this.openRunDetail(requestedRun, true)
    }
    this.beforeUnload = event => { if (!this.driverSubmitting && this.hasUnsavedChanges()) { event.preventDefault(); event.returnValue = "" } }
    window.addEventListener("beforeunload", this.beforeUnload)
    this.pollTimer = setInterval(() => {
      const pending = this.element.querySelector("#daily-planning-runs-list")?.dataset.pending === "true" ||
        this.element.querySelector("#daily-planning-orders-list")?.dataset.preparing === "true" || Date.now() < (this.preparingUntil || 0)
      if (pending || Date.now() - (this.lastStatusCheck || 0) >= 15000) this.refreshStatus()
    }, 3000)
  }

  disconnect() {
    if (!this.skipSave) this.saveView()
    this.connected = false
    clearInterval(this.pollTimer); clearTimeout(this.refreshTimer)
    clearTimeout(this.initialCustomerTimer)
    this.initialCustomerRequest?.abort()
    this.request?.abort()
    this.statusRequest?.abort()
    this.routeMap?.destroy()
    window.removeEventListener("beforeunload", this.beforeUnload)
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
      this.map.zoomControl?.setPosition("bottomleft")
      this.linesLayer = this.L.layerGroup().addTo(this.map)
      this.stopsLayer = this.L.layerGroup().addTo(this.map)
      this.ordersLayer = this.L.layerGroup().addTo(this.map)
      this.depotLayer = this.L.layerGroup().addTo(this.map)
      if (this.previewPoint) this.showQuickMarker(this.previewPoint)
      this.request = new AbortController()
      const url = new URL(this.mapUrlValue, window.location.origin)
      url.searchParams.set("date", this.dateTarget.value)
      url.searchParams.set("screen", "planning")
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", signal: this.request.signal, headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error("Mapa sin datos")
      const data = await response.json()
      if (!this.connected || data.date !== this.dateTarget.value) return
      this.renderMap(data)
      if (this.mapRefreshNeeded) { this.mapRefreshNeeded = false; this.refreshMapData() }
    } catch (error) {
      if (this.connected && error.name !== "AbortError") this.mapStatusTarget.textContent = "Mapa sin actualizar. Podés continuar con las listas y reintentar cargando la página."
    }
  }

  renderMap(data, preserveView = false) {
    this.linesLayer.clearLayers(); this.stopsLayer.clearLayers(); this.ordersLayer.clearLayers(); this.depotLayer.clearLayers()
    this.lines.clear(); this.stopMarkers.clear(); this.orderMarkers.clear()
    this.hasFreeOrders = data.unassigned.length > 0
    const bounds = []
    if (data.depot && validPoint(data.depot.latitude, data.depot.longitude)) {
      this.L.marker([data.depot.latitude, data.depot.longitude], { icon: numberedIcon(this.L, "D", "depot"), title: "Depósito" }).addTo(this.depotLayer)
      bounds.push([data.depot.latitude, data.depot.longitude])
    }
    data.runs.forEach(run => {
      if (validLineGeometry(run.geometry)) {
        const line = this.L.geoJSON(run.geometry, { style: { color: run.color, weight: 4, opacity: .7 } })
        line.eachLayer(part => part.on("click", () => this.chooseRun(run.id)))
        this.lines.set(run.id, line)
        if (!this.hasFreeOrders || this.selectedRunId === run.id) bounds.push(line.getBounds().getNorthWest(), line.getBounds().getSouthEast())
      }
      run.stops.forEach(stop => {
        if (!validPoint(stop.latitude, stop.longitude)) return
        const marker = this.L.marker([stop.latitude, stop.longitude], { icon: numberedIcon(this.L, stop.position, `ops-stop-pin ${stop.outcome || stop.status}`), title: `${stop.position}. ${stop.name}` })
        const tooltip = document.createElement("span")
        tooltip.textContent = `${run.name} · ${stop.position}. ${stop.name} · ${this.stopResultLabel(stop)}`
        marker.runId = run.id
        marker.bindTooltip(tooltip).on("click", () => this.chooseRun(run.id, stop.id))
        this.stopMarkers.set(stop.id, marker)
        if (!this.hasFreeOrders || this.selectedRunId === run.id) bounds.push(marker.getLatLng())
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
      const number = orders.length > 1 ? orders.length : data.unassigned.findIndex(item => item.id === order.id) + 1
      const marker = this.L.marker([order.latitude, order.longitude], { icon: numberedIcon(this.L, number, "daily-unassigned-pin"), title: `${orders.length} pedidos sin ruta` })
      marker.label = number
      marker.allOrderIds = orders.map(item => String(item.id))
      marker.orderIds = marker.allOrderIds
      marker.bindTooltip(tooltip).on("click", () => this.chooseOrders(marker.orderIds)).addTo(this.ordersLayer)
      marker.allOrderIds.forEach(id => this.orderMarkers.set(id, marker))
      bounds.push(marker.getLatLng())
    })
    this.showDraftMapLayers(this.selectedRunId)
    if (!preserveView && bounds.length) this.map.fitBounds(bounds, { padding: [35, 35], maxZoom: 13 })
    if (!preserveView && this.savedMapView && validPoint(this.savedMapView.latitude, this.savedMapView.longitude) && Number.isFinite(this.savedMapView.zoom)) {
      this.map.setView([this.savedMapView.latitude, this.savedMapView.longitude], this.savedMapView.zoom)
    }
    const locatedOrders = data.unassigned.filter(order => validPoint(order.latitude, order.longitude)).length
    const missing = data.unassigned.length - locatedOrders
    const missingNotice = this.element.querySelector("[data-map-missing]")
    missingNotice.hidden = missing === 0
    missingNotice.querySelector("span").textContent = `${missing} ${missing === 1 ? "pedido sin ubicación" : "pedidos sin ubicación"} no aparecen en el mapa.`
    this.mapStatusTarget.textContent = this.tileFailed ? "Teselas no disponibles. La lista sigue disponible." : !locatedOrders && data.unassigned.length ? "Ubicación pendiente: los pedidos siguen en Lista hasta verificar sus direcciones." : ""
    if (this.selectedRunId) {
      this.runTargets.forEach(row => row.classList.toggle("selected", row.dataset.runId === String(this.selectedRunId)))
      this.lines.forEach((line, id) => line.setStyle({ weight: id === this.selectedRunId ? 6 : 3, opacity: id === this.selectedRunId ? 1 : .3 }))
    }
    this.filter()
    this.paintSelection()
  }

  stopResultLabel(stop) {
    return ({ full: "Entrega completa", partial: "Entrega parcial", no_merchandise: "Visita realizada", attention: "Requiere atención",
      pending: "Sin confirmar", completed: "Realizada", closed: "Local cerrado", not_attended: "No atendido", rejected: "Rechazada", rescheduled: "Reprogramada" })[stop.outcome || stop.status] || "Resultado por revisar"
  }

  showDraftMapLayers(id) {
    this.linesLayer.clearLayers(); this.stopsLayer.clearLayers()
    this.lines.forEach((line, runId) => { if (!this.hasFreeOrders || id === runId) line.addTo(this.linesLayer) })
    this.stopMarkers.forEach(marker => { if (!this.hasFreeOrders || id === marker.runId) marker.addTo(this.stopsLayer) })
  }

  scheduleRefresh() {
    if (!this.connected || document.visibilityState === "hidden") return
    clearTimeout(this.refreshTimer)
    this.refreshTimer = setTimeout(() => this.refreshStatus(), 250)
  }

  async refreshStatus() {
    if (!this.connected || document.visibilityState === "hidden") return false
    if (this.refreshing) {
      const deadline = Date.now() + 15000
      while (this.refreshing && Date.now() < deadline) await new Promise(resolve => setTimeout(resolve, 50))
      if (this.refreshing) return false
    }
    this.refreshing = true
    this.lastStatusCheck = Date.now()
    const request = new AbortController()
    this.statusRequest = request
    const date = this.dateTarget.value
    try {
      const url = new URL(this.statusUrlValue, window.location.origin)
      url.searchParams.set("date", date)
      const driverId = this.element.querySelector("#planning-driver-work")?.dataset.driverId
      if (driverId) url.searchParams.set("driver_id", driverId)
      const dateStrip = this.element.querySelector("#daily-planning-date-strip")
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", redirect: "error",
        headers: { Accept: "text/vnd.turbo-stream.html", "X-Date-Counts-Key": dateStrip?.dataset.countsKey || "",
          ...(this.statusEtag ? { "If-None-Match": this.statusEtag } : {}) }, signal: AbortSignal.any([request.signal, AbortSignal.timeout(12000)]) })
      if (response.status === 304) return true
      if (!response.ok || !response.headers.get("content-type")?.includes("turbo-stream")) throw new Error("Estado no disponible")
      let stream = await response.text()
      if (!this.connected || this.dateTarget.value !== date) return
      if (this.hasEditedForms()) {
        const fragment = document.createElement("template")
        fragment.innerHTML = stream
        const dateUpdate = fragment.content.querySelector('turbo-stream[target="daily-planning-date-strip"]')
        if (dateUpdate) {
          const dateScroll = dateStrip.scrollLeft
          await this.renderStreamReplacements(dateUpdate.outerHTML, request.signal)
          this.element.querySelector("#daily-planning-date-strip").scrollLeft = dateScroll
        }
        this.liveStatusTarget.textContent = "Hay cambios nuevos. Guardá o descartá la edición de la hoja para actualizar sin perderla."
        this.applyUpdatesTarget.hidden = false
        return
      }
      this.statusEtag = response.headers.get("ETag")
      const driverPanel = this.element.querySelector("#planning-driver-work")
      const driverGenerationKey = driverPanel?.querySelector('[name="generation_key"]')?.value
      if (this.driverWorkEdited()) {
        const fragment = document.createElement("template")
        fragment.innerHTML = stream
        fragment.content.querySelector('turbo-stream[target="planning-driver-work"]')?.remove()
        stream = fragment.innerHTML
      }
      const orderList = this.element.querySelector("#daily-planning-orders-list")
      const previousOrderIds = new Set(this.orderCheckTargets.map(check => check.value))
      const orderScroll = orderList?.scrollTop || 0
      const dateScroll = dateStrip?.scrollLeft || 0
      const selectedDraft = this.draftTarget.value
      await this.renderStreamReplacements(stream, request.signal)
      if (!this.connected || this.dateTarget.value !== date) return
      this.element.querySelector("#daily-planning-date-strip").scrollLeft = dateScroll
      const updatedOrders = this.element.querySelector("#daily-planning-orders-list")
      updatedOrders.scrollTop = orderScroll
      const draftAvailable = !selectedDraft || [...this.draftTarget.options].some(option => option.value === selectedDraft)
      if (draftAvailable) { this.draftTarget.value = selectedDraft; this.draftChanged() }
      this.orderCheckTargets.forEach(check => {
        if (previousOrderIds.has(check.value)) check.checked = this.selectedOrderIds.has(check.value)
      })
      const unavailable = [...this.selectedOrderIds].filter(id => !this.orderCheckTargets.some(check => check.value === id))
      this.filter()
      this.selectionChanged()
      this.transferCheckTargets.forEach(check => { if (this.selectedTransferNames.has(check.name)) check.checked = true })
      const lostTransfers = [...this.selectedTransferNames].filter(name => !this.transferCheckTargets.some(check => check.name === name))
      this.transferChanged()
      this.captureFormBaselines()
      if (this.element.querySelector("#planning-driver-work") !== driverPanel) {
        const updatedPanel = this.element.querySelector("#planning-driver-work")
        if (driverGenerationKey && updatedPanel?.dataset.driverId === driverPanel?.dataset.driverId) {
          updatedPanel.querySelector('[name="generation_key"]')?.setAttribute("value", driverGenerationKey)
        }
        this.driverWorkBaseline = this.formState(this.element.querySelector(".planning-driver-optimization"))
        this.driverSelectionChanged()
      }
      this.applyUpdatesTarget.hidden = true
      this.syncWorkspace()
      await this.refreshMapData(date)
      this.linkPublishedRun()
      if (updatedOrders.dataset.preparing !== "true") this.preparingUntil = 0
      this.liveStatusTarget.textContent = unavailable.length || lostTransfers.length || !draftAvailable ?
        `${unavailable.length} pedido(s) seleccionado(s) y ${lostTransfers.length} transferencia(s) dejaron de estar disponibles.${draftAvailable ? "" : " La hoja de destino cambió o ya no está disponible."} Revisá el plan antes de guardar.` :
        "Resultados actualizados. Revisá la hoja antes de publicar."
      return true
    } catch (error) {
      if (this.connected && error.name !== "AbortError") this.liveStatusTarget.textContent = "Sin actualización del cálculo. Se conserva el borrador y se reintentará con conexión."
      return false
    } finally { this.refreshing = false }
  }

  async renderStreamReplacements(stream, signal) {
    const fragment = document.createElement("template")
    fragment.innerHTML = stream
    const replaced = [...fragment.content.querySelectorAll('turbo-stream[action="replace"][target]')]
      .map(element => [element.getAttribute("target"), document.getElementById(element.getAttribute("target"))])
      .filter(([, element]) => element)
    if (!replaced.length) { Turbo.renderStreamMessage(stream); return }

    let resolveRunRender, rejectRunRender
    const runRendered = replaced.some(([id]) => id === "daily-planning-runs-list") ?
      new Promise((resolve, reject) => { resolveRunRender = resolve; rejectRunRender = reject }) : Promise.resolve()

    // Turbo defers the action until the next repaint, so read open panels at render time.
    const preserveRunDetails = event => {
      if (event.target.getAttribute("target") !== "daily-planning-runs-list") return
      const render = event.detail.render
      event.detail.render = async streamElement => {
        try {
          const current = this.element.querySelector("#daily-planning-runs-list")
          const open = new Map([...current.querySelectorAll(".daily-planning-run details")].map(detail => [this.detailKey(detail), detail.open]))
          const routeModes = new Map([...current.querySelectorAll(".daily-planning-run[data-route-mode]")].map(row => [row.dataset.runId, row.dataset.routeMode]))
          const focusedChoice = current.contains(document.activeElement) ? document.activeElement.closest("[data-route-choice]") : null
          const focusedRunId = focusedChoice?.closest(".daily-planning-run")?.dataset.runId
          const focusedMode = focusedChoice?.dataset.routeChoice
          const scroll = current.scrollTop
          await render(streamElement)
          const updated = this.element.querySelector("#daily-planning-runs-list")
          updated.scrollTop = scroll
          updated.querySelectorAll(".daily-planning-run details").forEach(detail => {
            const key = this.detailKey(detail)
            if (this.closedRunDetails.has(key)) detail.open = false
            else if (open.has(key)) detail.open = open.get(key)
          })
          updated.querySelectorAll(".daily-planning-run").forEach(row => {
            const mode = routeModes.get(row.dataset.runId)
            if (!mode || !row.querySelector(`[data-route-choice="${mode}"]`)) return
            row.querySelectorAll("[data-route-choice]").forEach(button => button.setAttribute("aria-pressed", String(button.dataset.routeChoice === mode)))
            row.querySelectorAll("[data-route-panel]").forEach(panel => { panel.hidden = panel.dataset.routePanel !== mode })
            row.querySelectorAll("[data-route-publish]").forEach(button => { button.hidden = button.dataset.routePublish !== mode })
            row.dataset.routeMode = mode
          })
          if (focusedRunId && focusedMode) {
            const row = updated.querySelector(`.daily-planning-run[data-run-id="${focusedRunId}"]`)
            ;(row?.querySelector(`[data-route-choice="${focusedMode}"]`) || row?.querySelector(".daily-planning-run-detail summary"))?.focus({ preventScroll: true })
          }
          this.detailOpen = new Map([...updated.querySelectorAll(".daily-planning-run details")].map(detail => [this.detailKey(detail), detail.open]))
          this.syncWorkspace()
          resolveRunRender()
        } catch (error) { rejectRunRender(error); throw error }
      }
    }

    let observer, timer
    const finished = new Promise((resolve, reject) => {
      const cleanup = () => { observer.disconnect(); clearTimeout(timer); signal?.removeEventListener("abort", aborted) }
      const aborted = () => { cleanup(); reject(new DOMException("Actualización cancelada", "AbortError")) }
      const check = () => {
        if (replaced.every(([id, previous]) => document.getElementById(id) !== previous)) { cleanup(); resolve() }
      }
      observer = new MutationObserver(check)
      observer.observe(this.element, { childList: true, subtree: true })
      timer = setTimeout(() => { cleanup(); reject(new Error("La actualización no se aplicó")) }, 12000)
      signal?.addEventListener("abort", aborted, { once: true })
    })
    document.addEventListener("turbo:before-stream-render", preserveRunDetails)
    try {
      Turbo.renderStreamMessage(stream)
      await Promise.all([finished, runRendered])
    } finally { document.removeEventListener("turbo:before-stream-render", preserveRunDetails) }
  }

  async refreshMapData(date = this.dateTarget.value) {
    if (!this.map) { this.mapRefreshNeeded = true; return }
    const url = new URL(this.mapUrlValue, window.location.origin)
    url.searchParams.set("date", date)
    url.searchParams.set("screen", "planning")
    try {
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store", redirect: "error", headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error("Mapa no disponible")
      const data = await response.json()
      if (this.connected && this.dateTarget.value === date) this.renderMap(data, true)
    } catch { if (this.connected) this.mapStatusTarget.textContent = "Mapa sin sincronizar. La lista sigue disponible; reintentá Actualizar mapa." }
  }

  refreshMap() { this.refreshMapData() }

  async prepareRecurring(event) {
    event.preventDefault()
    const form = event.currentTarget.closest("form")
    if (!form) return
    this.liveStatusTarget.textContent = "Preparando obligaciones recurrentes…"
    try {
      const response = await fetch(form.action, { method: "POST", credentials: "same-origin", body: new FormData(form), headers: { Accept: "application/json" } })
      if (!response.ok) throw new Error("No se pudo solicitar la preparación")
      this.preparingUntil = Date.now() + 30000
      await this.refreshStatus()
    } catch { this.liveStatusTarget.textContent = "No se pudo preparar la fecha. Reintentá con conexión." }
  }

  openQuickStop(event) {
    this.application.getControllerForElementAndIdentifier(this.quickPanelTarget, "quick-stop")?.open(event)
    if (window.innerWidth <= 768) {
      this.showTab("map")
      this.mapTarget.scrollIntoView({ block: "start", behavior: "auto" })
    }
    requestAnimationFrame(() => this.map?.invalidateSize({ pan: false }))
  }

  openCustomerStop(event) {
    const data = event.currentTarget.dataset
    const quick = this.application.getControllerForElementAndIdentifier(this.quickPanelTarget, "quick-stop")
    quick?.open(event)
    quick?.chooseCustomer({ id: data.customerId, name: data.customerName, address: data.customerAddress, city: data.customerCity,
      located: data.customerLocated === "true", active: true, usual_preferred_time: data.customerPreferredTime,
      usual_window_start: data.customerWindowStart, usual_window_end: data.customerWindowEnd })
  }

  openNewCustomerStop(event) {
    const quick = this.application.getControllerForElementAndIdentifier(this.quickPanelTarget, "quick-stop")
    quick?.open(event)
    quick?.newCustomer()
  }

  searchInitialCustomers() {
    clearTimeout(this.initialCustomerTimer)
    this.initialCustomerRequest?.abort()
    const query = this.initialCustomerSearchTarget.value.trim()
    this.initialCustomerTimer = setTimeout(async () => {
      const request = new AbortController(); this.initialCustomerRequest = request
      try {
        const quick = this.application.getControllerForElementAndIdentifier(this.quickPanelTarget, "quick-stop")
        const response = await fetch(`${quick.customersUrlValue}?${new URLSearchParams({ q: query })}`, { credentials: "same-origin", signal: request.signal })
        if (!response.ok) throw new Error("Clientes no disponibles")
        const rows = await response.json()
        if (!this.hasInitialCustomerResultsTarget || this.initialCustomerSearchTarget.value.trim() !== query) return
        this.initialCustomerResultsTarget.replaceChildren()
        rows.filter(row => row.active).forEach(row => {
          const button = document.createElement("button")
          button.type = "button"; button.className = "planning-first-customer"
          button.dataset.action = "daily-planning#openCustomerStop"
          Object.assign(button.dataset, { customerId: row.id, customerName: row.name, customerAddress: row.address,
            customerCity: row.city, customerLocated: row.located, customerPreferredTime: row.usual_preferred_time || "",
            customerWindowStart: row.usual_window_start || "", customerWindowEnd: row.usual_window_end || "" })
          const name = document.createElement("strong"); name.textContent = row.name
          const address = document.createElement("span"); address.textContent = `${row.address}, ${row.city}`
          const action = document.createElement("b"); action.textContent = "+ Agregar"
          button.append(name, address, action)
          this.initialCustomerResultsTarget.append(button)
        })
        if (!this.initialCustomerResultsTarget.children.length) this.initialCustomerResultsTarget.textContent = "No encontramos clientes activos con esa búsqueda."
      } catch (error) {
        if (error.name !== "AbortError" && this.hasInitialCustomerResultsTarget) this.initialCustomerResultsTarget.textContent = "No pudimos buscar clientes. Reintentá con conexión."
      }
    }, 200)
  }

  quickLocation(event) {
    if (event.detail.clear) {
      this.previewPoint = null
      this.quickMarker?.remove()
      this.quickMarker = null
      return
    }
    const { latitude, longitude } = event.detail
    if (!validPoint(latitude, longitude)) return
    this.previewPoint = { latitude: Number(latitude), longitude: Number(longitude) }
    this.showQuickMarker(this.previewPoint)
  }

  showQuickMarker(point) {
    if (!this.map) return
    if (this.quickMarker) this.quickMarker.setLatLng([point.latitude, point.longitude])
    else {
      this.quickMarker = this.L.marker([point.latitude, point.longitude], { draggable: true,
        icon: numberedIcon(this.L, "+", "daily-unassigned-pin chosen"), title: "Ubicación propuesta; arrastrá para ajustar" }).addTo(this.map)
      this.quickMarker.on("dragend", () => {
        const position = this.quickMarker.getLatLng().wrap()
        this.previewPoint = { latitude: position.lat, longitude: position.lng }
        this.quickPanelTarget.dispatchEvent(new CustomEvent("quick-stop:location-adjusted", { detail: this.previewPoint }))
      })
    }
    this.map.setView([point.latitude, point.longitude], Math.max(this.map.getZoom(), 15), { animate: false })
  }

  chooseOrders(ids) {
    const row = this.orderTargets.find(item => item.dataset.orderId === ids[0] && !item.hidden)
    if (!row) return
    this.selectedRunId = null
    this.showDraftMapLayers(null)
    this.runTargets.forEach(card => card.classList.remove("selected"))
    const checks = ids.map(id => this.orderTargets.find(item => item.dataset.orderId === id && !item.hidden)?.querySelector("input[type=checkbox]")).filter(Boolean)
    if (!checks.length) return
    const selected = checks.every(check => check.checked)
    checks.forEach(check => { check.checked = !selected })
    this.selectionChanged()
    if (this.element.dataset.view === "orders") { row.scrollIntoView({ block: "nearest" }); checks[0]?.focus() }
  }

  chooseRun(id, stopId = null) {
    this.selectedRunId = id
    if (this.linesLayer) this.showDraftMapLayers(id)
    this.runTargets.forEach(row => row.classList.toggle("selected", row.dataset.runId === String(id)))
    this.lines.forEach((line, key) => line.setStyle({ weight: key === id ? 6 : 3, opacity: key === id ? 1 : .3 }))
    const card = this.runTargets.find(row => row.dataset.runId === String(id))
    card?.scrollIntoView({ block: "nearest" })
    if (stopId) this.stopMarkers.get(stopId)?.openTooltip()
  }

  focusRun(event) {
    const id = Number(event.currentTarget.dataset.runId)
    this.runDetailOpener = event.currentTarget
    this.openRunDetail(id)
  }

  openRunDetail(id, focusDriver = false) {
    this.chooseRun(id)
    const detail = this.runTargets.find(row => Number(row.dataset.runId) === id)?.querySelector(".daily-planning-run-detail")
    if (detail) {
      this.closedRunDetails.delete(this.detailKey(detail)); detail.open = true; this.element.dataset.editorOpen = "true"
      const focus = focusDriver ? detail.querySelector('[name="delivery_run[driver_id]"]') : detail.querySelector("summary")
      focus?.focus()
    }
    if (!this.map) return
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
    if (window.innerWidth > 760) this.showTab("map")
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
      const visibleRows = marker.allOrderIds.map(id => this.orderTargets.find(row => row.dataset.orderId === id && !row.hidden)).filter(Boolean)
      marker.orderIds = visibleRows.map(row => row.dataset.orderId)
      marker.label = visibleRows.length === 1 ? this.orderTargets.findIndex(row => row === visibleRows[0]) + 1 : visibleRows.length
      marker.options.title = `${visibleRows.length} ${visibleRows.length === 1 ? "pedido" : "pedidos"} sin ruta`
      marker.getTooltip().getContent().textContent = `Sin ruta · ${visibleRows.length} ${visibleRows.length === 1 ? "pedido" : "pedidos"} · ${visibleRows.map(row => row.dataset.customerName || row.querySelector("strong")?.textContent).join(", ")}`
      if (visibleRows.length) this.ordersLayer.addLayer(marker)
      else this.ordersLayer.removeLayer(marker)
    })
    const list = this.element.querySelector("#daily-planning-orders-list")
    if (list) {
      const singleActions = list.querySelector(".planning-single-actions")
      if (singleActions) singleActions.hidden = this.orderTargets.length !== 1 || this.orderTargets[0].hidden
      list.querySelector(".planning-no-matches")?.remove()
      if (this.orderTargets.length && !this.orderTargets.some(row => !row.hidden)) {
        const empty = document.createElement("p"); empty.className = "planning-no-matches"; empty.textContent = "No hay pedidos con estos filtros. "
        const clear = document.createElement("button"); clear.type = "button"; clear.className = "text-action"; clear.dataset.action = "daily-planning#clearFilters"; clear.textContent = "Limpiar filtros"
        empty.append(clear); list.append(empty)
      }
    }
    this.paintSelection()
  }

  clearFilters() { this.searchTarget.value = ""; this.zoneTarget.value = ""; this.timeFilterTarget.value = ""; this.unlocatedTarget.checked = false; this.filter() }
  showSelected() { this.clearFilters(); this.showTab("orders"); this.element.querySelector(".planning-filters").open = false; this.orderTargets.find(row => row.querySelector("input[type=checkbox]").checked)?.scrollIntoView({ block: "nearest" }) }

  selectVisible() { this.orderTargets.filter(row => !row.hidden).forEach(row => { row.querySelector("input[type=checkbox]").checked = true }); this.selectionChanged() }
  assignSingle(event) {
    if (this.orderTargets.length !== 1 || this.orderTargets[0].hidden || this.orderTargets[0].dataset.orderId !== event.currentTarget.dataset.singleOrderId) return
    this.orderCheckTargets[0].checked = true
    this.selectionChanged()
    this.assignToNew()
  }
  showDestinations() { this.element.querySelector(".daily-planning-runs")?.scrollIntoView({ block: "start", behavior: "smooth" }) }
  clearSelection() { this.orderCheckTargets.forEach(check => { check.checked = false }); this.selectionChanged() }
  selectionChanged() {
    this.selectedOrderIds = new Set(this.orderCheckTargets.filter(check => check.checked).map(check => check.value))
    if (this.driverMapMode) {
      this.element.querySelectorAll('.planning-driver-optimization input[name="order_ids[]"]').forEach(check => {
        check.checked = this.selectedOrderIds.has(check.value)
      })
      this.driverSelectionChanged()
    }
    this.paintSelection()
  }
  driverMapSelect() {
    const selected = new Set([...this.element.querySelectorAll('.planning-driver-optimization input[name="order_ids[]"]:checked')].map(check => check.value))
    this.driverMapMode = true
    this.orderCheckTargets.forEach(check => { check.checked = selected.has(check.value) })
    this.selectionChanged()
    this.showTab("map")
    this.mapTarget.scrollIntoView({ block: "nearest" })
  }
  submitDriverOptimization() { this.allowNextVisit = true; this.driverSubmitting = true }
  paintSelection() {
    const count = this.orderCheckTargets.filter(check => check.checked).length
    this.element.dataset.hasSelection = String(count > 0)
    const singleVisible = this.orderTargets.length === 1 && !this.orderTargets[0].hidden
    this.element.dataset.hasSingle = String(singleVisible)
    const hiddenCount = this.orderTargets.filter(row => row.hidden && row.querySelector("input[type=checkbox]").checked).length
    this.selectionCountTarget.textContent = `${count} ${count === 1 ? "pedido seleccionado" : "pedidos seleccionados"}${hiddenCount ? ` · ${hiddenCount} fuera del filtro` : ""}`
    this.element.querySelectorAll("[data-show-selected]").forEach(button => { button.hidden = hiddenCount === 0 })
    const heading = this.element.querySelector("[data-draft-heading]")
    if (heading) heading.textContent = count ? "Agregar a…" : singleVisible && this.runTargets.length === 0 ? "Siguiente paso" : "Borradores"
    this.element.querySelectorAll(".planning-add-here").forEach(button => { const total = count || (singleVisible ? 1 : 0); button.textContent = `Agregar a esta ruta · ${total} ${total === 1 ? "pedido" : "pedidos"}` })
    const mapCount = this.element.querySelector("[data-map-selection-count]")
    if (mapCount) mapCount.textContent = this.selectionCountTarget.textContent
    this.orderTargets.forEach(row => row.classList.toggle("selected", row.querySelector("input[type=checkbox]").checked))
    new Set(this.orderMarkers.values()).forEach(marker => {
      const selectedCount = marker.orderIds.filter(id => this.orderTargets.find(row => row.dataset.orderId === id)?.querySelector("input[type=checkbox]").checked).length
      const total = marker.orderIds.length
      const state = selectedCount === total && total ? "chosen" : selectedCount ? "partial" : ""
      marker.setIcon(numberedIcon(this.L, state === "chosen" ? "✓" : marker.label, `daily-unassigned-pin ${state}`))
      marker.getElement()?.setAttribute("title", marker.options.title)
    })
  }

  detailKey(detail) { return `${detail.closest(".daily-planning-run")?.dataset.runId}:${detail.className}` }
  detailClick(event) {
    const detail = event.target.closest("summary")?.parentElement
    if (!detail?.matches(".daily-planning-run details")) return
    if (detail.open && detail.classList.contains("daily-planning-run-detail")) {
      const form = detail.querySelector(".daily-planning-run-form")
      if (form && this.formEdited(form)) {
        if (!window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y cerrar el panel?")) { event.preventDefault(); return }
        form.reset()
        this.formBaselines.set(form, this.formState(form))
        this.scheduleRefresh()
      }
    }
    this.detailOpen.set(this.detailKey(detail), !detail.open)
    if (detail.classList.contains("daily-planning-run-detail") && !detail.open) this.closedRunDetails.delete(this.detailKey(detail))
    if (detail.classList.contains("daily-planning-run-detail")) setTimeout(() => { this.element.dataset.editorOpen = String(!!this.element.querySelector(".daily-planning-run-detail[open]")) }, 0)
  }
  closeRunDetail() {
    const openDetails = [...this.element.querySelectorAll(".daily-planning-run-detail[open]")]
    const edited = openDetails.some(detail => {
      const form = detail.querySelector(".daily-planning-run-form")
      return form && this.formEdited(form)
    })
    if (edited && !window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y cerrar la ficha?")) return
    openDetails.forEach(detail => { this.closedRunDetails.add(this.detailKey(detail)); detail.open = false; detail.querySelector("form")?.reset() })
    this.captureFormBaselines()
    this.element.dataset.editorOpen = "false"
    const opener = this.runDetailOpener?.isConnected ? this.runDetailOpener : this.runTargets.find(row => row.dataset.runId === String(this.selectedRunId))?.querySelector(".daily-planning-run-focus")
    opener?.focus()
  }
  escapeDetail(event) { if (this.element.dataset.editorOpen === "true") { event.preventDefault(); this.closeRunDetail() } }
  showReview() { const panel = this.element.querySelector("#planning-review"); if (panel) { panel.open = true; panel.scrollIntoView({ block: "nearest" }) } }
  syncWorkspace() {
    const count = this.orderTargets.length
    this.element.querySelectorAll("[data-unassigned-count]").forEach(label => { label.textContent = count })
    const drafts = this.runTargets.length
    const draftCount = this.element.querySelector("[data-draft-count]")
    if (draftCount) draftCount.textContent = drafts
    const newRoute = this.element.querySelector(".planning-new-route")
    if (newRoute) newRoute.textContent = drafts ? "Armar otra ruta" : "Armar ruta"
    this.element.dataset.editorOpen = String(!!this.element.querySelector(".daily-planning-run-detail[open]"))
    this.paintSelection()
  }
  assignToDraft(event) {
    const select = this.draftTarget
    const id = event.currentTarget.dataset.draftId
    if (!this.orderCheckTargets.some(check => check.checked) && this.orderTargets.length === 1 && !this.orderTargets[0].hidden) {
      this.orderCheckTargets[0].checked = true
      this.selectionChanged()
    }
    if (![...select.options].some(option => option.value === id)) { this.actionErrorTarget.textContent = "El borrador cambió. Actualizá antes de agregar pedidos."; return }
    select.value = id; this.draftChanged(); this.element.querySelector("#daily-planning-assign-form")?.requestSubmit()
  }
  assignToNew() { this.draftTarget.value = ""; this.draftChanged(); this.element.querySelector("#daily-planning-assign-form")?.requestSubmit() }
  transferChanged() { this.selectedTransferNames = new Set(this.transferCheckTargets.filter(check => check.checked).map(check => check.name)) }

  formState(form) {
    if (!form) return ""
    return JSON.stringify([...new FormData(form)].filter(([name]) => !["authenticity_token", "run_revision"].includes(name) && !/^orders\[.+\]\[(selected|revision)\]$/.test(name)))
  }
  captureFormBaselines() {
    this.element.querySelectorAll(".daily-planning-run-form, #daily-planning-transfer-form").forEach(form => {
      this.formBaselines.set(form, this.formState(form))
    })
  }
  hasEditedForms() {
    return [...this.element.querySelectorAll(".daily-planning-run-form, #daily-planning-transfer-form")].some(form => {
      return this.formEdited(form)
    })
  }
  formEdited(form) {
    if (!this.formBaselines.has(form)) this.formBaselines.set(form, this.formState(form))
    return this.formBaselines.get(form) !== this.formState(form)
  }
  hasUnsavedChanges() {
    return this.hasEditedForms() || this.driverWorkEdited() || this.orderCheckTargets.some(check => check.checked) ||
      this.transferCheckTargets.some(check => check.checked) ||
      this.application.getControllerForElementAndIdentifier(this.quickPanelTarget, "quick-stop")?.hasUnsavedChanges()
  }
  driverWorkEdited() {
    return this.formState(this.element.querySelector(".planning-driver-optimization")) !== this.driverWorkBaseline
  }
  discardEdits() {
    if (!window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y actualizar?")) return
    this.element.querySelectorAll(".daily-planning-run-form, #daily-planning-transfer-form").forEach(form => form.reset())
    this.captureFormBaselines()
    this.refreshStatus()
  }
  confirmDiscard() {
    return !this.hasUnsavedChanges() || window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y continuar?")
  }
  beforeVisit(event) {
    if (this.allowNextVisit) { this.allowNextVisit = false; return }
    const destination = new URL(event.detail.url, window.location.href)
    const customerReview = destination.pathname.includes("/clientes/") && destination.searchParams.get("planning_date") === this.dateTarget.value
    const profileReview = destination.pathname.includes("/repartidores/") && destination.searchParams.get("date") === this.dateTarget.value
    if (destination.origin === window.location.origin && (customerReview || profileReview)) {
      this.saveView()
      this.skipSave = true
      return
    }
    if (!this.confirmDiscard()) event.preventDefault()
  }

  draftChanged() { this.revisionTarget.value = this.draftTarget.selectedOptions[0]?.dataset.revision || "" }
  driverRunChanged(event) {
    const form = event.currentTarget.form
    const option = event.currentTarget.selectedOptions[0]
    form.querySelector('[name="run_revision"]').value = option?.dataset.revision || ""
    form.querySelector('[name="optimization[departure]"]').value = option.dataset.departure
    form.querySelector('[name="optimization[origin]"]').value = option.dataset.origin
    form.querySelector('[name="optimization[return_to_depot]"][type=checkbox]').checked = option.dataset.return === "true"
    this.driverSelectionChanged()
  }
  routingOriginChanged(event) {
    const check = event.currentTarget.form.querySelector('[name="delivery_run[routing_return_to_depot]"][type=checkbox]')
    if (!check) return
    check.disabled = event.currentTarget.value === "open"
    if (check.disabled) check.checked = false
  }
  driverSelectionChanged() {
    const form = this.element.querySelector(".planning-driver-optimization")
    if (!form) return
    this.element.querySelectorAll('a[href*="planning_date="]').forEach(link => {
      const url = new URL(link.href)
      if (url.origin !== window.location.origin || !url.pathname.includes("/clientes/")) return
      url.searchParams.set("planning_driver_id", this.element.querySelector("#planning-driver-work")?.dataset.driverId || "")
      link.href = url.toString()
    })
    const option = form.querySelector('[name="run_id"]').selectedOptions[0]
    const checks = [...form.querySelectorAll('input[name="order_ids[]"]:checked')]
    if (this.driverMapMode) {
      const ids = new Set(checks.map(check => check.value))
      this.orderCheckTargets.forEach(check => { check.checked = ids.has(check.value) })
      this.selectedOrderIds = ids
      this.paintSelection()
    }
    const keys = new Set(JSON.parse(option.dataset.keys || "[]").map(key => JSON.stringify(key)))
    const newKeys = new Set(checks.map(check => check.dataset.planningKey).filter(key => !keys.has(key)))
    const deliveries = Number(option.dataset.deliveries || 0) + checks.filter(check => check.dataset.kind === "delivery").length
    const visits = Number(option.dataset.visits || 0) + checks.filter(check => check.dataset.kind === "visit").length
    const stops = Number(option.dataset.stops || 0) + newKeys.size
    const origin = form.querySelector('[name="optimization[origin]"]').value
    const returnCheck = form.querySelector('[name="optimization[return_to_depot]"][type=checkbox]')
    returnCheck.disabled = origin === "open" || !form.querySelector('[name="optimization[origin]"] option[value="depot"]:not(:disabled)')
    if (returnCheck.disabled) returnCheck.checked = false
    const button = form.querySelector('button[type="submit"]')
    const limit = form.querySelector("[data-driver-limit]")
    button.textContent = stops === 1 ? (origin === "open" ? "Revisar sin calcular" : "Calcular recorrido") : "Optimizar ruta"
    button.disabled = form.dataset.past === "true" || stops === 0 || stops > 100
    limit.hidden = stops <= 100
    if (stops > 100) limit.textContent = `Son ${stops} paradas. Separá la selección en vueltas de hasta 100; no se recortó ningún pedido.`
    this.element.querySelector("[data-driver-work-summary]").innerHTML = `<strong>${deliveries} ${deliveries === 1 ? "entrega" : "entregas"} · ${visits} ${visits === 1 ? "visita" : "visitas"} · ${stops} ${stops === 1 ? "parada" : "paradas"}</strong><br>${Number(option.dataset.deliveries || 0) + Number(option.dataset.visits || 0)} en el borrador · ${checks.length} para sumar.`
    const issues = new Map(JSON.parse(option.dataset.issues || "[]").map(row => [row.key, `${row.name} · ${row.issue}`]))
    checks.forEach(check => { if (check.dataset.locationIssue && !issues.has(check.dataset.planningKey)) issues.set(check.dataset.planningKey, `${check.dataset.customerName} · ${check.dataset.locationIssue}`) })
    const warning = form.querySelector("[data-driver-issues]")
    warning.hidden = issues.size === 0
    warning.querySelector("ul").replaceChildren(...[...issues.values()].map(message => { const row = document.createElement("li"); row.textContent = message; return row }))
  }
  async reviewRun(event) {
    const id = event.currentTarget.closest(".daily-planning-run")?.dataset.runId
    if (this.runActionPending) await this.runActionDone
    const card = this.runTargets.find(row => row.dataset.runId === id)
    const form = card?.querySelector(".daily-planning-run-form")
    const driver = form?.querySelector('[name="delivery_run[driver_id]"]')
    if (!driver?.value || driver.selectedOptions[0]?.dataset.active !== "true") {
      this.actionErrorTarget.textContent = "Elegí un repartidor activo para revisar y publicar esta ruta. Podés guardar el borrador sin repartidor."
      driver?.focus()
      return
    }
    if (this.formEdited(form)) {
      const save = form.querySelector('button[type="submit"]')
      const saved = await this.submitRunAction({ preventDefault() {}, currentTarget: form, submitter: save })
      if (!saved) return
    }
    const current = this.runTargets.find(row => row.dataset.runId === card.dataset.runId)
    const publication = current?.querySelector(".daily-planning-publication")
    if (!publication) return
    publication.open = true
    publication.querySelector("summary")?.focus()
    publication.scrollIntoView({ block: "nearest" })
  }
  editRun(event) {
    const publication = event.currentTarget.closest(".daily-planning-publication")
    publication.open = false
    publication.closest(".daily-planning-run-detail")?.querySelector('[name="delivery_run[driver_id]"]')?.focus()
  }
  targetChanged() { this.targetRevisionTarget.value = this.targetRunTarget.selectedOptions[0]?.dataset.revision || "" }
  async moveStop(event) {
    const card = event.currentTarget.closest(".daily-planning-run")
    const stops = [...card.querySelectorAll(".daily-planning-stops > li")]
    const index = stops.indexOf(event.currentTarget.closest("li"))
    const direction = event.currentTarget.dataset.direction
    const next = index + (direction === "up" ? -1 : 1)
    if (next < 0 || next >= stops.length) return
    const visitId = stops[index].dataset.visitId
    const ids = stops.map(stop => stop.dataset.visitId)
    ;[ids[index], ids[next]] = [ids[next], ids[index]]
    if (await this.requestChange(card.dataset.reorderUrl, "PATCH", { visit_ids: ids, run_revision: card.dataset.revision })) {
      const row = this.runTargets.find(run => run.dataset.runId === card.dataset.runId)?.querySelector(`li[data-visit-id="${visitId}"]`)
      const preferred = row?.querySelector(`button[data-direction="${direction}"]`)
      const nextFocus = preferred && !preferred.disabled ? preferred : row?.querySelector(`button[data-direction="${direction === "up" ? "down" : "up"}"]`)
      nextFocus?.focus()
    }
  }
  async removeOrder(event) {
    if (!window.confirm("¿Quitar este pedido del borrador? Volverá a Sin ruta.")) return
    const card = event.currentTarget.closest(".daily-planning-run")
    await this.requestChange(event.currentTarget.dataset.url, "DELETE", { run_revision: card.dataset.revision })
  }
  async requestChange(url, method, payload) {
    this.changeSequence = (this.changeSequence || 0) + 1
    const sequence = this.changeSequence
    this.actionErrorTarget.textContent = "Guardando cambio…"
    try {
      const response = await fetch(url, { method, credentials: "same-origin", headers: {
        Accept: "application/json", "Content-Type": "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || ""
      }, body: JSON.stringify(payload) })
      const result = response.headers.get("content-type")?.includes("application/json") ? await response.json() : {}
      if (!response.ok || result.ok !== true) throw new Error(result.error || "No se pudo confirmar el cambio con el servidor")
      if (!this.connected) return
      this.statusEtag = null
      await this.refreshStatus()
      if (this.connected && sequence === this.changeSequence) this.actionErrorTarget.textContent = "Cambio guardado en el servidor."
      return true
    } catch (error) { if (this.connected && sequence === this.changeSequence) this.actionErrorTarget.textContent = `${error instanceof TypeError ? "Sin conexión con el servidor" : error.message}. Se conserva la vista anterior.` }
    return false
  }
  async submitRunAction(event) {
    event.preventDefault()
    if (this.runActionPending) return false
    const form = event.currentTarget
    if (form.dataset.prepareRun === "true") {
      const card = form.closest(".daily-planning-run")
      const editor = card?.querySelector(".daily-planning-run-form")
      if (editor && this.formEdited(editor)) {
        const saved = await this.submitRunAction({ preventDefault() {}, currentTarget: editor, submitter: editor.querySelector('button[type="submit"]') })
        if (!saved) return false
        const current = this.runTargets.find(row => row.dataset.runId === card.dataset.runId)
        const updatedAction = current?.querySelector(`form[data-prepare-run="true"][data-command="${form.dataset.command}"]`)
        if (!updatedAction) return false
        return this.submitRunAction({ preventDefault() {}, currentTarget: updatedAction, submitter: updatedAction.querySelector("button") })
      }
    }
    const prompt = event.submitter?.dataset.turboConfirm
    if (prompt && !window.confirm(prompt)) return false
    this.runActionPending = true
    const actionDate = this.dateTarget.value
    this.runActionDone = new Promise(resolve => { this.finishRunAction = resolve })
    const button = event.submitter
    if (button) button.disabled = true
    this.publicationSuccessTarget.hidden = true
    this.element.dataset.publicationSuccess = "false"
    this.actionErrorTarget.textContent = "Guardando en el servidor…"
    try {
      const response = await fetch(form.action, { method: "POST", credentials: "same-origin", redirect: "error", body: new FormData(form),
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" } })
      const result = await response.json()
      if (!this.connected || this.dateTarget.value !== actionDate) return false
      if (!response.ok || result.ok !== true) throw new Error(result.error || "No se pudo confirmar el cambio")
      button?.blur()
      this.formBaselines.set(form, this.formState(form))
      this.statusEtag = null
      this.actionErrorTarget.textContent = result.message
      this.lastPublishedRunUrl = result.follow_up_url || null
      this.lastPublishedDate = this.dateTarget.value
      const refreshed = await this.refreshStatus()
      if (!refreshed) {
        this.actionErrorTarget.textContent = "El cambio se guardó, pero no pudimos actualizar la revisión. Reintentá al recuperar la conexión."
        return false
      }
      if (result.follow_up_url) {
        this.actionErrorTarget.textContent = ""
        if (!this.linkPublishedRun()) {
          this.publicationSuccessTarget.querySelector("span").textContent = result.message
          this.publicationSuccessTarget.querySelector("a").href = result.follow_up_url
          this.publicationSuccessTarget.hidden = false
          this.element.dataset.publicationSuccess = "true"
        }
      }
      return true
    } catch (error) {
      this.actionErrorTarget.textContent = error instanceof TypeError ? "Sin conexión. El servidor no confirmó el cambio." : error.message
      if (button) button.disabled = false
      return false
    } finally {
      this.runActionPending = false
      this.finishRunAction?.()
    }
  }
  stateKey(date = this.dateTarget.value) { return `daily-planning:${this.element.dataset.companyId}:${this.element.dataset.userId}:${date}` }
  saveView({ date = this.dateTarget.value, includeSelection = true } = {}) {
    try {
      const center = this.map?.getCenter()
      const driverForm = this.element.querySelector(".planning-driver-optimization")
      const driverOption = driverForm?.querySelector('[name="run_id"]')?.selectedOptions[0]
      sessionStorage.setItem(this.stateKey(date), JSON.stringify({
        search: this.searchTarget.value, zone: this.zoneTarget.value, timeFilter: this.timeFilterTarget.value, unlocated: this.unlocatedTarget.checked,
        selected: includeSelection ? this.orderTargets.filter(row => row.querySelector("input[type=checkbox]").checked).map(row => row.dataset.orderId) : [],
        availableOrderIds: this.orderTargets.map(row => row.dataset.orderId),
        orderScroll: this.element.querySelector(".daily-planning-orders .daily-planning-scroll")?.scrollTop,
        runScroll: this.element.querySelector(".daily-planning-runs .daily-planning-scroll")?.scrollTop,
        selectedRunId: this.selectedRunId,
        driverWork: driverForm && this.driverWorkEdited() && { driverId: this.element.querySelector("#planning-driver-work")?.dataset.driverId,
          runId: driverOption?.value, runRevision: driverOption?.dataset.revision || "",
          selectedIds: [...driverForm.querySelectorAll('input[name="order_ids[]"]:checked')].map(input => input.value),
          selectedNames: Object.fromEntries([...driverForm.querySelectorAll('input[name="order_ids[]"]:checked')].map(input => [input.value, input.dataset.customerName])),
          departure: driverForm.querySelector('[name="optimization[departure]"]')?.value,
          origin: driverForm.querySelector('[name="optimization[origin]"]')?.value,
          returnToDepot: driverForm.querySelector('[name="optimization[return_to_depot]"][type=checkbox]')?.checked },
        mobileTab: this.element.dataset.mobileTab, view: this.element.dataset.view,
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
      this.orderTargets.forEach(row => {
        if (!saved.availableOrderIds || saved.availableOrderIds.includes(row.dataset.orderId)) {
          row.querySelector("input[type=checkbox]").checked = saved.selected?.includes(row.dataset.orderId) || false
        }
      })
      this.element.querySelector(".daily-planning-orders .daily-planning-scroll").scrollTop = saved.orderScroll || 0
      this.element.querySelector(".daily-planning-runs .daily-planning-scroll").scrollTop = saved.runScroll || 0
      this.element.dataset.mobileTab = saved.mobileTab || "orders"
      this.element.dataset.view = saved.view || "orders"
      this.selectedRunId = saved.selectedRunId
      this.savedMapView = saved.map
      const form = this.element.querySelector(".planning-driver-optimization")
      const prior = saved.driverWork
      if (form && prior && this.element.querySelector("#planning-driver-work")?.dataset.driverId === prior.driverId) {
        const run = form.querySelector('[name="run_id"]')
        const option = [...run.options].find(row => row.value === prior.runId && (row.dataset.revision || "") === prior.runRevision)
        if (option) {
          run.value = option.value
          form.querySelector('[name="run_revision"]').value = option.dataset.revision || ""
          form.querySelectorAll('input[name="order_ids[]"]').forEach(check => { check.checked = prior.selectedIds.includes(check.value) })
          form.querySelector('[name="optimization[departure]"]').value = prior.departure || option.dataset.departure
          form.querySelector('[name="optimization[origin]"]').value = prior.origin || option.dataset.origin
          form.querySelector('[name="optimization[return_to_depot]"][type=checkbox]').checked = prior.returnToDepot === true
          const available = new Set([...form.querySelectorAll('input[name="order_ids[]"]')].map(check => check.value))
          const missing = prior.selectedIds.filter(id => !available.has(id))
          if (missing.length) this.explainMissingSelection(missing, prior.selectedNames || {})
        } else this.element.querySelector("[data-driver-limit]").textContent = "La vuelta cambió mientras revisabas la dirección. Revisá la selección actual antes de guardar."
      }
      this.filter()
    } catch { /* Ignore stale browser state. */ }
  }
  async explainMissingSelection(ids, names) {
    try {
      const url = new URL(this.selectionStatusUrlValue, window.location.origin)
      url.searchParams.set("date", this.dateTarget.value)
      ids.forEach(id => url.searchParams.append("ids[]", id))
      const response = await fetch(url, { credentials: "same-origin", cache: "no-store" })
      if (!response.ok) throw new Error("Consulta no disponible")
      const rows = await response.json()
      this.liveStatusTarget.textContent = rows.map(row => `#${row.id} ${row.name || names[row.id] || "Pedido"}: ${row.reason}.`).join(" ")
    } catch { this.liveStatusTarget.textContent = `${ids.length} pedidos dejaron de estar disponibles. Revisá la fecha y la selección actual.` }
  }
  submitAssign(event) {
    if (!this.orderCheckTargets.some(check => check.checked)) { event.preventDefault(); this.selectionCountTarget.textContent = "Seleccioná al menos un pedido" }
    else this.allowNextVisit = true
  }
  submitTransfer(event) {
    const selected = this.transferCheckTargets.filter(check => check.checked)
    const target = this.element.querySelector('select[name="target_run_id"]')?.value
    if (!selected.length) { event.preventDefault(); window.alert("Seleccioná al menos un pedido pendiente") }
    else if (selected.some(check => check.closest(".daily-planning-run")?.dataset.runId === target)) { event.preventDefault(); window.alert("Elegí una hoja diferente de las hojas de origen seleccionadas") }
    else if (!window.confirm("¿Confirmás la transferencia de los pedidos pendientes seleccionados?")) event.preventDefault()
    else this.allowNextVisit = true
  }
  confirmDateChange() {
    return this.confirmDiscard()
  }
  navigateDate(nextDate, url) {
    if (!nextDate) return false
    if (!this.confirmDateChange()) return false
    this.saveView({ date: this.dateTarget.defaultValue, includeSelection: false })
    this.skipSave = true
    this.allowNextVisit = true
    Turbo.visit(url)
    return true
  }
  changeDate() {
    const date = this.dateTarget.value
    if (!date || !this.navigateDate(date, `${window.location.pathname}?date=${encodeURIComponent(date)}`)) this.dateTarget.value = this.dateTarget.defaultValue
  }
  selectDate(event) {
    const url = new URL(event.currentTarget.href)
    if (url.searchParams.get("date") === this.dateTarget.defaultValue) { event.preventDefault(); return }
    event.preventDefault()
    this.navigateDate(url.searchParams.get("date"), url.toString())
  }
  tab(event) { this.showTab(event.currentTarget.dataset.tab) }
  showTab(tab) {
    this.element.dataset.mobileTab = tab
    if (tab === "orders" || tab === "map") this.element.dataset.view = tab
    this.element.querySelectorAll(".planning-view-switch button").forEach(button => button.setAttribute("aria-pressed", String(button.dataset.tab === this.element.dataset.view)))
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
