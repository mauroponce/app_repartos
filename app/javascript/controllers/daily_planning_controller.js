import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { createRouteMap, numberedIcon, validLineGeometry, validPoint } from "route_map"

const esc = value => String(value ?? "").replace(/[&<>"']/g, char => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[char])
const plural = (number, one, many = `${one}s`) => `${number} ${number === 1 ? one : many}`
const quantity = number => new Intl.NumberFormat("es-AR", { maximumFractionDigits: 3 }).format(number)
const units = { unit: ["unidad", "unidades"], pack: ["paquete", "paquetes"], bag: ["bolsa", "bolsas"], box: ["caja", "cajas"], kg: ["kg", "kg"], g: ["g", "g"], l: ["litro", "litros"] }

export default class extends Controller {
  static values = { state: Object, statusUrl: String, saveUrl: String, statusEtag: String, tiles: String }
  static targets = ["date", "stage", "editor", "editorScroll", "driver", "destinationLabel", "settingsSummary", "preparing", "stopsSection", "stops", "stopCount", "available", "availableButton", "availableOrders", "search", "linkFilter", "timeFilter", "unlocated", "selectionCount", "empty", "customerSearch", "customerResults", "complete", "followLink", "routeChoice", "calculation", "load", "footer", "footerHint", "save", "primary", "review", "map", "mapPane", "mapStatus", "mapSelection", "mapIssues", "location", "routesDialog", "routes", "runCount", "settingsDialog", "driverDialog", "orderDialog", "notice", "conflict", "actionError", "quickPanel"]

  connect() {
    this.connected = true
    this.workspace = this.stateValue
    this.etag = this.statusEtagValue
    this.selectedIds = new Set()
    this.generationKey = crypto.randomUUID()
    this.filterState = { query: "", link: "", time: "", unlocated: false }
    this.mode = "edit"
    this.choice = "current"
    this.loadDestination(this.element.dataset.initialRun || null, this.element.dataset.initialDriver || "", JSON.parse(this.element.dataset.initialIds || "[]"))
    this.destinationProblem = !!this.element.dataset.requestedRun && !this.workspace.runs.some(run => run.id === this.element.dataset.requestedRun && !run.published)
    this.restoreView()
    this.render()
    this.initMap()
    this.beforeUnload = event => { if (this.hasUnsavedChanges() && !this.submitting) { event.preventDefault(); event.returnValue = "" } }
    window.addEventListener("beforeunload", this.beforeUnload)
    this.poll = setInterval(() => { if (document.visibilityState !== "hidden") this.refreshStatus() }, 10000)
    if (this.element.dataset.customerId) requestAnimationFrame(() => {
      if (!this.connected) return
      this.openCustomerStop({ currentTarget: this.element })
      if (this.element.dataset.quickKind === "visit") {
        const quick = this.quickController
        quick.formTarget.querySelector('[name="quick_stop[operation_kind]"][value="visit"]').checked = true
        quick.kindChanged()
      }
    })
    if (this.destinationProblem) this.notice("La vuelta del enlace ya no está disponible en Planificar. Revisá Rutas del día para retomar un borrador o abrirla en Seguimiento.")
    else if (this.runChoiceRequired) this.notice("Elegí una vuelta en Rutas del día para continuar.")
    if (this.past) this.notice("Fecha pasada: podés consultar las rutas. Para preparar una vuelta, elegí hoy u otra fecha futura.")
  }

  disconnect() {
    if (!this.skipSave) this.saveView()
    this.connected = false
    clearInterval(this.poll); clearTimeout(this.refreshTimer); clearTimeout(this.customerTimer)
    this.statusRequest?.abort(); this.customerRequest?.abort()
    this.mapResize?.disconnect(); cancelAnimationFrame(this.resizeFrame)
    this.routeMap?.destroy()
    window.removeEventListener("beforeunload", this.beforeUnload)
  }

  get past() { return this.workspace.date < this.workspace.today }
  get run() { return this.workspace.runs.find(run => run.id === this.runId) }
  get orderIndex() { return new Map(this.workspace.orders.map(order => [order.id, order])) }
  get selectedOrders() { const index = this.orderIndex; return [...this.selectedIds].map(id => index.get(id)).filter(Boolean) }
  get freeOrders() { return this.workspace.orders.filter(order => !order.runId) }
  get suggestions() { return this.freeOrders.filter(order => order.driverId && order.driverId === this.pendingDriver) }
  get quickController() { return this.application.getControllerForElementAndIdentifier(this.quickPanelTarget, "quick-stop") }
  get dirty() { return this.serialize() !== this.baseline }
  get runChoiceRequired() { return this.destinationProblem || !this.runId && !this.explicitNew && this.workspace.runs.filter(run => !run.published).length > 1 }
  get readonly() { return this.past || this.run && !this.run.editable }
  get driverValid() { return this.workspace.drivers.some(driver => driver.id === this.driverId) }

  serialize() {
    return JSON.stringify({ ids: [...this.selectedIds], runId: this.runId, driverId: this.driverId, ...this.settings })
  }

  serverBaseline(run) { return JSON.stringify({ ids: run.orderIds, runId: run.id, driverId: run.driverId || "", name: run.name, vehicleId: run.vehicleId || "", departure: run.departure, origin: run.origin, returnToDepot: run.returnToDepot }) }

  loadDestination(id, driverId = "", selected = null) {
    const run = this.workspace.runs.find(row => row.id === id && !row.published)
    if (!run && this.runId) this.generationKey = crypto.randomUUID()
    this.destinationProblem = false
    this.runId = run?.id || null
    this.revision = run?.revision || ""
    this.driverId = run?.driverId || driverId
    this.settings = run ? { name: run.name, vehicleId: run.vehicleId || "", departure: run.departure, origin: run.origin, returnToDepot: run.returnToDepot } :
      { name: "", vehicleId: "", departure: this.workspace.defaults.departure, origin: this.workspace.defaults.origin, returnToDepot: !!this.workspace.depot && this.workspace.defaults.returnToDepot }
    this.selectedIds = new Set(selected || run?.orderIds || [])
    this.confirmedIds = new Set(run?.orderIds || [])
    this.explicitNew = this.element.dataset.explicitNew === "true"
    this.baseline = this.serialize()
    this.mode = "edit"; this.choice = "current"; this.picker = false; this.conflicted = false
  }

  groups(orders = this.selectedOrders) {
    const groups = new Map()
    orders.forEach(order => { if (!groups.has(order.key)) groups.set(order.key, []); groups.get(order.key).push(order) })
    const rows = [...groups.values()]
    if (this.mode === "review" && this.choice === "proposed" && !this.dirty && this.run?.proposal?.current) {
      const positions = this.run.proposal.result.proposed.visit_ids.map(String)
      rows.sort((a, b) => positions.indexOf(a[0].visitId) - positions.indexOf(b[0].visitId))
    }
    return rows
  }

  payload(orders) {
    const sums = new Map()
    orders.flatMap(order => order.items).forEach(item => sums.set(item.unit, (sums.get(item.unit) || 0) + item.quantity))
    const descriptions = [...sums].map(([unit, amount]) => `${quantity(amount)} ${(units[unit] || [unit, unit])[amount === 1 ? 0 : 1]}`)
    if (orders.some(order => order.kind === "visit")) descriptions.push("Visita sin mercadería")
    return descriptions.join(" · ") || "Visita sin mercadería"
  }

  render() {
    if (!this.connected) return
    if (this.choice === "proposed" && !this.run?.proposal?.current) this.choice = "current"
    const groups = this.groups()
    const complete = !this.freeOrders.length && !this.workspace.runs.some(run => !run.published) && this.workspace.runs.some(run => run.published) && !this.workspace.preparing && !this.explicitNew
    this.editorTarget.querySelector(".planning-editor-head").hidden = complete
    this.completeTarget.hidden = !complete
    this.routeChoiceTarget.hidden = complete || !this.runChoiceRequired
    this.stopsSectionTarget.hidden = complete || this.runChoiceRequired || this.picker
    this.availableTarget.hidden = !this.picker || complete
    this.emptyTarget.hidden = complete || this.picker || this.runChoiceRequired || groups.length > 0 || this.freeOrders.length > 0 || this.past
    this.footerTarget.hidden = complete || this.runChoiceRequired
    this.driverTarget.value = this.driverId
    this.driverTarget.disabled = !!this.readonly || !!this.busy || this.runChoiceRequired
    this.editorTarget.setAttribute("aria-busy", String(!!this.busy))
    this.stopsSectionTarget.inert = !!this.busy
    this.availableTarget.inert = !!this.busy
    this.element.querySelectorAll('[data-action="daily-planning#openQuickStop"]').forEach(button => { button.disabled = !!this.readonly || !!this.busy })
    this.element.querySelectorAll('[data-action="daily-planning#openRoutes"]').forEach(button => { button.disabled = !!this.busy })
    this.element.querySelectorAll('[data-action="daily-planning#openSettings"]').forEach(button => { button.disabled = !!this.busy || !!this.readonly })
    this.destinationLabelTarget.textContent = this.run ? `${this.run.editable ? "Borrador" : "Publicación por resolver"} · Vuelta ${this.workspace.runs.filter(row => row.driverId === this.run.driverId && Number(row.id) <= Number(this.run.id)).length}` : "Nueva vuelta"
    this.destinationLabelTarget.title = this.run?.name || ""
    this.settingsSummaryTarget.textContent = `${this.settings.origin === "open" ? "Primer cliente" : "Depósito"} · ${this.settings.departure}${this.settings.returnToDepot && this.settings.origin !== "open" ? " · con regreso" : ""}`
    this.preparingTarget.hidden = !this.workspace.preparing
    this.stopCountTarget.textContent = groups.length
    this.runCountTarget.textContent = this.workspace.runs.length
    this.element.querySelectorAll(".planning-date-strip a").forEach(link => {
      const date = new URL(link.href).searchParams.get("date"), counts = this.workspace.dateCounts
      if (!counts) return
      link.querySelector("span").textContent = `${counts.orders[date] || 0} pedidos · ${counts.unassigned[date] || 0} sin ruta`
      link.querySelector("small").textContent = `${counts.drafts[date] || 0} borradores · ${counts.published[date] || 0} publicadas`
    })
    this.availableButtonTarget.textContent = `${plural(this.freeOrders.filter(order => !this.selectedIds.has(order.id)).length, "pedido disponible", "pedidos disponibles")} para sumar`
    this.availableButtonTarget.hidden = !this.freeOrders.length || this.mode === "review" || !!this.readonly || this.freeOrders.length === 1 && this.selectedIds.has(this.freeOrders[0].id)
    this.reviewTarget.hidden = complete || this.mode !== "review"
    this.renderStops(groups)
    this.renderAvailable()
    this.renderRoutes()
    this.renderCalculation()
    this.renderReview()
    this.loadTarget.hidden = !this.run
    if (this.run) this.loadTarget.innerHTML = `${this.dirty ? "<p>El plan de carga corresponde al último borrador guardado.</p>" : ""}<a class="text-action" href="${esc(this.run.loadUrl)}">Plan de carga · imprimir o descargar CSV</a> · <a class="text-action" href="${esc(this.run.url)}">Ver hoja e historial</a>`
    const overLimit = groups.length > 100
    this.saveTarget.hidden = this.mode === "review" || !!this.readonly
    this.saveTarget.disabled = this.busy || !groups.length || overLimit || this.conflicted || this.past
    this.primaryTarget.disabled = this.busy || !groups.length || overLimit || this.conflicted || this.past || (this.mode === "review" && !this.driverValid)
    this.primaryTarget.textContent = this.busy ? "Esperá…" : this.mode === "review" ? "Publicar ruta" : this.canOptimize() ? "Optimizar y revisar →" : "Revisar ruta →"
    this.footerHintTarget.textContent = overLimit ? `Son ${groups.length} paradas. El límite es 100 por vuelta; no se recortó ningún pedido.` : this.mode === "review" ? "Confirmá el orden visible. El repartidor lo recibirá al sincronizar." : groups.some(orders => orders[0].issue) ? "Podés publicar sin calcular el recorrido." : "El repartidor verá la ruta cuando la publiques."
    this.renderMap()
    this.saveView()
    if (!this.emptyTarget.hidden && !this.customerResultsTarget.childElementCount) this.searchCustomers()
  }

  stopTiming(order) {
    const metrics = this.mode === "review" ? this.visibleMetrics() : null
    if (!metrics || metrics.feasible === false) return ""
    const stop = metrics.stops?.find(stop => String(stop.id) === order.visitId)
    if (!stop || !Number.isFinite(stop.service_start) || !Number.isFinite(stop.finish)) return ""
    const clock = seconds => `${String(Math.floor(seconds / 3600) % 24).padStart(2, "0")}:${String(Math.floor(seconds / 60) % 60).padStart(2, "0")}`
    const waiting = stop.waiting ?? stop.service_start - stop.arrival
    return `Atención ${clock(stop.service_start)}–${clock(stop.finish)} · espera ${Math.ceil(waiting / 60)} min${stop.late > 0 ? ` · ventana incumplida por ${Math.ceil(stop.late / 60)} min` : stop.preference_deviation > 0 ? ` · fuera del preferido por ${Math.ceil(stop.preference_deviation / 60)} min` : ""}`
  }

  renderStops(groups) {
    const focus = this.stopsTarget.contains(document.activeElement) ? document.activeElement.dataset.focusKey : null
    const opened = new Set([...this.stopsTarget.querySelectorAll("details[open] summary")].map(summary => summary.dataset.focusKey))
    this.stopsTarget.innerHTML = groups.map((orders, index) => {
      const order = orders[0]
      const editable = this.mode !== "review" && !this.readonly
      return `<li class="planning-stop" data-stop-key="${esc(order.key)}" data-order-ids="${esc(JSON.stringify(orders.map(row => row.id)))}"><span class="planning-stop-number">${index + 1}</span><div class="planning-stop-body"><div class="planning-row"><strong>${esc(order.name)}</strong>${order.time ? `<small class="planning-stop-time">${esc(order.time)}</small>` : ""}</div><p>${esc(order.address)}</p><div class="planning-payload">${esc(this.payload(orders))}</div>${this.stopTiming(order) ? `<small>${esc(this.stopTiming(order))}</small>` : ""}${order.issue ? `<div class="planning-row-warning"><span>${order.issueKind === "history" ? "Dirección histórica distinta" : order.issueKind === "coverage" ? "Fuera de cobertura vial" : "Ubicación pendiente"}</span>${editable ? `<button type="button" class="text-action" data-id="${order.id}" data-focus-key="locate-${order.id}" data-action="daily-planning#locate">${order.issueKind === "missing" ? "Ubicar" : "Revisar"}</button>` : ""}</div>` : ""}${orders.length > 1 ? `<small>${plural(orders.length, "pedido")} en esta parada</small>` : ""}</div>${editable ? `<details class="planning-stop-menu"><summary aria-label="Opciones de ${esc(order.name)}" data-focus-key="options-${order.id}">···</summary><div><button type="button" data-id="${order.id}" data-action="daily-planning#orderDetails">Ver detalle y pedidos</button><button type="button" data-id="${order.id}" data-direction="-1" data-focus-key="up-${order.id}" data-action="daily-planning#moveStop" ${index === 0 ? "disabled" : ""}>Subir parada ${index + 1}</button><button type="button" data-id="${order.id}" data-direction="1" data-focus-key="down-${order.id}" data-action="daily-planning#moveStop" ${index === groups.length - 1 ? "disabled" : ""}>Bajar parada ${index + 1}</button><button type="button" data-id="${order.id}" data-action="daily-planning#removeStop">Quitar de la preparación</button></div></details>` : ""}</li>`
    }).join("") || '<li class="planning-no-stops">Todavía no hay paradas. Elegí un repartidor para ver sus sugerencias o sumá pedidos disponibles.</li>'
    this.stopsTarget.querySelectorAll("details summary").forEach(summary => { if (opened.has(summary.dataset.focusKey)) summary.closest("details").open = true })
    if (focus) {
      let button = [...this.stopsTarget.querySelectorAll("[data-focus-key]")].find(button => button.dataset.focusKey === focus)
      if (button?.disabled) button = button.closest("details").querySelector("button[data-focus-key]:not(:disabled)") || button.closest("details").querySelector("summary")
      if (button) { if (button.tagName !== "SUMMARY") button.closest("details")?.setAttribute("open", ""); button.focus({ preventScroll: true }) }
    }
  }

  visibleOrders() {
    const query = this.filterState.query.toLocaleLowerCase("es").trim()
    return this.freeOrders.filter(order => {
      const link = order.driverId ? order.driverId === this.driverId ? "linked" : "other" : order.profile ? "unlinked" : "unassigned"
      return (!query || `${order.name} ${order.address} ${order.city}`.toLocaleLowerCase("es").includes(query)) && (!this.filterState.link || link === this.filterState.link) && (!this.filterState.time || order.timeGroup === this.filterState.time) && (!this.filterState.unlocated || !!order.issue)
    })
  }

  renderAvailable() {
    const focused = this.availableOrdersTarget.contains(document.activeElement) ? document.activeElement.value : null
    const rows = this.visibleOrders()
    const hidden = this.freeOrders.filter(order => this.selectedIds.has(order.id) && !rows.includes(order)).length
    const chosen = this.freeOrders.filter(order => this.selectedIds.has(order.id)).length
    this.selectionCountTarget.textContent = `${plural(chosen, "pedido seleccionado", "pedidos seleccionados")}${hidden ? ` · ${hidden} fuera del filtro` : ""}`
    this.availableOrdersTarget.innerHTML = rows.map(order => `<label class="planning-available-order" data-order-id="${order.id}"><input type="checkbox" value="${order.id}" ${this.selectedIds.has(order.id) ? "checked" : ""} data-action="change->daily-planning#toggleOrder"><span><strong>${esc(order.name)}</strong><small>${esc(order.address)}</small><small>${esc(this.payload([order]))}${order.time ? ` · ${esc(order.time)}` : ""}</small>${order.profile ? `<small>${order.driverId ? order.driverId === this.driverId ? "Vinculado a este repartidor" : `De ${esc(this.workspace.drivers.find(driver => driver.id === order.driverId)?.name || order.profile)} · selección explícita` : `Perfil sin vincular: ${esc(order.profile)} · selección explícita`}</small>` : "<small>Sin perfil de repartidor</small>"}${order.issue ? `<small class="planning-warning">${esc(order.issue)}</small>` : ""}</span></label>`).join("") || '<p>No hay pedidos con estos filtros. Limpiá los filtros para ver todos.</p>'
    if (focused) [...this.availableOrdersTarget.querySelectorAll("input")].find(input => input.value === focused)?.focus({ preventScroll: true })
  }

  toggleOrder(event) { if (event.target.checked) this.selectedIds.add(event.target.value); else this.selectedIds.delete(event.target.value); this.changed() }
  changed() { this.mode = "edit"; this.choice = "current"; this.actionErrorTarget.textContent = ""; this.render() }
  filter() { this.filterState = { query: this.searchTarget.value, link: this.linkFilterTarget.value, time: this.timeFilterTarget.value, unlocated: this.unlocatedTarget.checked }; this.renderAvailable(); this.renderMap(); this.saveView() }
  clearFilters() { this.searchTarget.value = ""; this.linkFilterTarget.value = ""; this.timeFilterTarget.value = ""; this.unlocatedTarget.checked = false; this.filter() }
  selectVisible() { this.visibleOrders().forEach(order => this.selectedIds.add(order.id)); this.changed() }
  openAvailable() { this.picker = true; this.mode = "edit"; this.render(); this.fitMap(); this.searchTarget.focus() }
  closeAvailable() { this.picker = false; this.render(); this.fitMap(); (this.availableButtonTarget.hidden ? this.stopsTarget.querySelector("summary") || this.driverTarget : this.availableButtonTarget).focus() }

  driverChanged() {
    this.pendingDriver = this.driverTarget.value
    const additions = this.suggestions.filter(order => !this.selectedIds.has(order.id))
    if (additions.length && this.selectedIds.size) {
      const freeCount = this.selectedOrders.filter(order => !order.runId).length
      this.driverDialogTarget.querySelector("[data-driver-impact]").textContent = `${plural(additions.length, "pedido vinculado", "pedidos vinculados")} para sumar. Hay ${plural(freeCount, "pedido libre elegido", "pedidos libres elegidos")} y ${plural(this.confirmedIds.size, "pedido guardado", "pedidos guardados")} en esta vuelta. Reemplazar cambia solo la selección libre.`
      this.openDialog(this.driverDialogTarget)
    } else this.applyDriverMode("add")
  }
  applyDriver(event) { this.applyDriverMode(event.currentTarget.dataset.mode) }
  applyDriverMode(mode) {
    if (mode === "replace") this.selectedIds = new Set([...this.selectedIds].filter(id => this.confirmedIds.has(id)))
    if (mode !== "keep") this.suggestions.forEach(order => this.selectedIds.add(order.id))
    this.driverId = this.pendingDriver
    this.driverDialogTarget.close()
    this.changed(); this.fitMap()
    if (this.reviewAfterDriver && this.driverValid) { this.reviewAfterDriver = false; const optimize = !this.manualAfterDriver && this.canOptimize(); this.manualAfterDriver = false; this.startReview(optimize) }
  }
  cancelDriver() { this.pendingDriver = this.driverId; this.driverTarget.value = this.driverId; this.driverDialogTarget.close(); this.driverTarget.focus(); this.reviewAfterDriver = false }

  openDialog(dialog) { this.dialogOpener = document.activeElement; dialog.showModal() }
  closeDialog(event) { event.currentTarget.closest("dialog").close(); this.dialogOpener?.focus() }
  openSettings() {
    this.openDialog(this.settingsDialogTarget)
    Object.entries(this.settings).forEach(([key, value]) => { const field = this.settingsDialogTarget.querySelector(`[name="${key}"]`); if (field) { if (field.type === "checkbox") field.checked = value; else field.value = value } })
    this.settingsOriginChanged()
  }
  settingsOriginChanged() { const form = this.settingsDialogTarget; const check = form.querySelector('[name="returnToDepot"]'); check.disabled = form.querySelector('[name="origin"]').value === "open" || !this.workspace.depot; if (check.disabled) check.checked = false }
  applySettings(event) { event.preventDefault(); const values = new FormData(event.currentTarget); this.settings = { name: values.get("name"), vehicleId: values.get("vehicleId"), departure: values.get("departure"), origin: values.get("origin"), returnToDepot: values.get("returnToDepot") === "on" }; this.settingsDialogTarget.close(); this.changed() }

  renderRoutes() {
    this.routesTarget.innerHTML = this.workspace.runs.map(run => `<article class="planning-day-run" data-run-id="${run.id}"><strong>${esc(run.name)}</strong><p>Vuelta ${this.workspace.runs.filter(row => row.driverId === run.driverId && Number(row.id) <= Number(run.id)).length} · ${esc(run.driverName || "Sin repartidor")} · ${plural(run.stopCount, "parada")} · ${run.published ? "Publicada" : run.publication === "pending" ? "Publicación pendiente" : run.publication === "failed" ? `Publicación fallida: ${esc(run.publicationError || "No se pudo preparar el recorrido")}` : "Borrador"}</p>${run.published ? `<a class="text-action" href="${esc(run.followUrl)}">Ver en Seguimiento</a>` : `<button type="button" class="btn btn-white" data-id="${run.id}" data-action="daily-planning#resumeRun">Retomar esta vuelta</button>`}</article>`).join("") || "<p>Todavía no hay rutas guardadas en esta fecha.</p>"
  }
  openRoutes() { if (this.busy) return; this.renderRoutes(); this.openDialog(this.routesDialogTarget) }
  resumeRun(event) { if (!this.confirmDiscard()) return; this.loadDestination(event.currentTarget.dataset.id); this.explicitNew = false; this.routesDialogTarget.close(); this.render(); this.updateUrl(); this.driverTarget.focus() }
  newRoute() { if (this.busy || !this.confirmDiscard()) return; this.loadDestination(null); this.explicitNew = true; this.generationKey = crypto.randomUUID(); this.baseline = this.serialize(); this.routesDialogTarget.close(); this.render(); this.updateUrl(); this.driverTarget.focus() }

  orderDetails(event) {
    this.detailOrder = event.currentTarget.dataset.id
    const first = this.orderIndex.get(this.detailOrder)
    const orders = this.selectedOrders.filter(order => order.key === first.key)
    this.orderDialogTarget.querySelector("[data-order-details]").innerHTML = `<h3>${esc(first.name)}</h3><p>${esc(first.address)}</p><a class="text-action" href="${esc(first.customerUrl)}">Revisar dirección del cliente</a>${orders.map(order => `<article><strong>${order.kind === "visit" ? "Visita" : "Entrega"} #${order.id}</strong><p>${esc(this.payload([order]))}</p><ul>${order.items.map(item => `<li>${esc(item.description)} · ${quantity(item.quantity)} ${esc((units[item.unit] || [item.unit, item.unit])[item.quantity === 1 ? 0 : 1])}</li>`).join("")}</ul><p>${esc(order.time)}</p><a class="text-action" href="${esc(order.orderUrl)}">Ver pedido</a>${order.profile && !order.driverId && this.driverValid ? ` · <a class="text-action" href="${esc(`/admin/repartidores/${this.driverId}?${new URLSearchParams({ date: this.workspace.date, profile_id: order.profileId })}`)}">Revisar asociación de ${esc(order.profile)}</a>` : ""}<button type="button" class="text-action" data-id="${order.id}" data-action="daily-planning#removeOrder">Quitar pedido #${order.id}</button></article>`).join("")}`
    this.openDialog(this.orderDialogTarget)
  }
  focusFirstStop() { (this.stopsTarget.querySelector("summary") || (!this.availableButtonTarget.hidden && this.availableButtonTarget) || this.driverTarget).focus({ preventScroll: true }) }
  removeOrder(event) { this.selectedIds.delete(event.currentTarget.dataset.id); this.orderDialogTarget.close(); this.changed(); this.focusFirstStop() }
  removeStop(event) { const order = this.orderIndex.get(event.currentTarget.dataset.id); this.selectedOrders.filter(row => row.key === order.key).forEach(row => this.selectedIds.delete(row.id)); this.changed(); this.focusFirstStop() }
  moveStop(event) {
    const groups = this.groups(), key = this.orderIndex.get(event.currentTarget.dataset.id).key
    const index = groups.findIndex(orders => orders[0].key === key), next = index + Number(event.currentTarget.dataset.direction)
    if (next < 0 || next >= groups.length) return
    ;[groups[index], groups[next]] = [groups[next], groups[index]]
    this.selectedIds = new Set(groups.flat().map(order => order.id)); this.changed()
  }

  canOptimize() { return this.groups().length > 1 && this.groups().length <= 100 && this.selectedOrders.every(order => !order.issue) && !this.readonly }
  canCalculate() { return this.selectedOrders.every(order => !order.issue) && (this.groups().length > 1 || this.groups().length === 1 && this.settings.origin === "company" && this.workspace.depot) && !this.readonly }
  renderCalculation() {
    const run = this.run
    const proposal = run?.proposal, calculation = run?.calculation
    let message = run?.publication === "pending" ? "Publicación pendiente. Esta vuelta sigue en Planificar; revisá y confirmá el orden manual para resolverla." : run?.publication === "failed" ? `Publicación fallida: ${run.publicationError || "No se pudo preparar el recorrido"}. Podés revisar y publicar el orden manual.` : ""
    if (this.settings.vehicleId && this.workspace.runs.some(other => other.id !== this.runId && other.vehicleId === this.settings.vehicleId)) message += " Este vehículo figura en otra vuelta de la fecha. Revisá los horarios antes de publicar."
    if (proposal?.status === "queued" || proposal?.status === "processing") message += " Calculando propuesta… El borrador está guardado y sigue sin publicar."
    else if (proposal && !proposal.current) message += ` ${proposal.status === "failed" ? `No se pudo optimizar: ${proposal.error}` : "Propuesta vencida o desactualizada. Conservá el orden manual o solicitá otro cálculo."}`
    if (calculation?.state === "queued" || calculation?.state === "processing") message += " Calculando orden actual…"
    else if (calculation?.state === "failed") message += ` No se pudo calcular: ${calculation.error}. Podés revisar manualmente.`
    else if (calculation?.state === "ready" && !calculation.current) message += " Cálculo desactualizado. Volvé a calcular o revisá manualmente sin kilómetros ni ETA."
    this.calculationTarget.innerHTML = `${message ? `<p>${esc(message)}</p>` : ""}${this.mode !== "review" && this.canCalculate() ? '<button type="button" class="text-action" data-action="daily-planning#calculate">Calcular en este orden</button>' : ""}${this.mode !== "review" && this.groups().length > 1 && !this.readonly ? ' · <button type="button" class="text-action" data-action="daily-planning#reviewManual">Revisar orden manual</button>' : ""}${!this.dirty && calculation?.current ? `<p>${esc(this.metricsText(calculation.result))} · ${esc(calculation.risk)} (estimado OSRM).</p>` : ""}`
  }
  metricsText(metrics) {
    if (!metrics) return "Sin cálculo vial vigente; sin kilómetros ni ETA."
    const minutes = value => `${Math.ceil(value / 60)} min`
    const clock = seconds => `${String(Math.floor(seconds / 3600) % 24).padStart(2, "0")}:${String(Math.floor(seconds / 60) % 60).padStart(2, "0")}${seconds >= 86400 ? ` (+${Math.floor(seconds / 86400)} día)` : ""}`
    const parts = []
    if (Number.isFinite(metrics.distance)) parts.push(`${quantity(metrics.distance / 1000)} km`)
    const total = metrics.total ?? metrics.finish - metrics.departure
    if (Number.isFinite(total)) parts.push(`${minutes(total)} total`)
    if (Number.isFinite(metrics.driving)) parts.push(`viaje ${minutes(metrics.driving)}`)
    const stops = metrics.stops || []
    const waiting = metrics.waiting ?? (stops.length && stops.every(stop => Number.isFinite(stop.service_start) && Number.isFinite(stop.arrival)) ? stops.reduce((sum, stop) => sum + stop.service_start - stop.arrival, 0) : null)
    const service = metrics.service ?? (stops.length && stops.every(stop => Number.isFinite(stop.finish) && Number.isFinite(stop.service_start)) ? stops.reduce((sum, stop) => sum + stop.finish - stop.service_start, 0) : null)
    if (Number.isFinite(waiting)) parts.push(`espera ${minutes(waiting)}`)
    if (Number.isFinite(service)) parts.push(`atención ${minutes(service)}`)
    if (Number.isFinite(metrics.finish)) parts.push(`fin ${clock(metrics.finish)}`)
    return parts.join(" · ")
  }
  visibleMetrics() { if (this.dirty || !this.run) return null; if (this.run.proposal?.current) return this.run.proposal.result[this.choice === "proposed" ? "proposed" : "original"]; return this.run.calculation?.current ? this.run.calculation.result : null }

  renderReview() {
    if (this.mode !== "review" || !this.run) return
    const left = this.freeOrders.filter(order => order.driverId && order.driverId === this.driverId && !this.selectedIds.has(order.id))
    const deliveries = this.selectedOrders.filter(order => order.kind === "delivery").length, visits = this.selectedOrders.filter(order => order.kind === "visit").length
    this.reviewTarget.querySelector("[data-review-summary]").textContent = `${this.workspace.date} · ${this.workspace.drivers.find(driver => driver.id === this.driverId)?.name || this.run.driverName || "Sin repartidor"} · ${this.settings.origin === "open" ? "Primer cliente" : "Depósito"} · ${this.settings.departure} · Regreso: ${this.settings.returnToDepot && this.settings.origin !== "open" ? "sí" : "no"}. ${plural(this.groups().length, "parada")} · ${plural(deliveries, "entrega")} · ${plural(visits, "visita")}. ${plural(left.length, "pedido vinculado sin incluir", "pedidos vinculados sin incluir")}.`
    const comparison = this.reviewTarget.querySelector("[data-comparison]")
    comparison.hidden = !this.run.proposal?.current
    comparison.querySelectorAll("button").forEach(button => { button.setAttribute("aria-pressed", String(button.dataset.choice === this.choice)); button.disabled = button.dataset.choice === "proposed" && !this.run.proposal?.result?.proposed?.feasible })
    const metrics = this.visibleMetrics()
    this.reviewTarget.querySelector("[data-review-metrics]").innerHTML = `<p>${esc(metrics?.feasible === false ? "Recorrido inviable por ventanas o conexiones; revisá el orden manual." : this.metricsText(metrics))}</p><p>Jornada máxima: ${this.workspace.workday ? `${this.workspace.workday} min` : "No configurada; no evaluable"}.</p>${this.choice === "proposed" && this.run.proposal?.current ? `<p>${esc(this.run.proposal.message)}</p>` : ""}${metrics && this.workspace.workday && metrics.finish > metrics.departure + this.workspace.workday * 60 ? '<p class="planning-warning">Este orden supera la jornada máxima configurada. Revisá el riesgo antes de publicar.</p>' : ""}${this.groups().filter(orders => orders[0].issue).map(orders => `<p class="planning-warning">${esc(orders[0].name)} · ${esc(orders[0].issue)}</p>`).join("")}`
  }
  chooseAlternative(event) { this.choice = event.currentTarget.dataset.choice; this.choiceExplicit = true; this.render() }
  editRoute() { this.mode = "edit"; this.choice = "current"; this.render(); this.driverTarget.focus() }

  async primaryAction() {
    if (this.busy) return
    if (this.mode === "review") return this.publish()
    if (!this.driverValid) { this.manualAfterDriver = false; this.reviewAfterDriver = true; this.notice("Elegí quién reparte para continuar a la revisión. Podés guardar sin repartidor."); this.driverTarget.focus(); try { this.driverTarget.showPicker?.() } catch { /* Focusing the native select remains available. */ }; return }
    await this.startReview()
  }
  reviewManual() { if (!this.driverValid) { this.manualAfterDriver = true; this.reviewAfterDriver = true; this.driverTarget.focus(); return }; return this.startReview(false) }
  async startReview(optimize = this.canOptimize()) {
    if (this.readonly && this.dirty) { this.fail("Esta vuelta cambió. Revisá la versión del servidor antes de publicar."); return }
    if (!this.readonly && !await this.saveDraft()) return
    if (optimize) await this.command("optimize")
    this.mode = "review"; this.picker = false; this.choice = this.run?.proposal?.current && this.run.proposal.result.improved && this.run.proposal.result.proposed.feasible ? "proposed" : "current"; this.choiceExplicit = false
    this.render(); this.editorScrollTarget.scrollTop = 0; this.reviewTarget.querySelector("h2").setAttribute("tabindex", "-1"); this.reviewTarget.querySelector("h2").focus()
  }
  async saveDraft() {
    if (this.busy || this.conflicted || !this.selectedIds.size || this.past) return false
    if (this.run && !this.dirty) { this.notice("El borrador ya está guardado. Todavía no está publicado."); return true }
    this.busy = true; this.render()
    try {
      const result = await this.request(this.saveUrlValue, "POST", { date: this.workspace.date, run_id: this.runId, run_revision: this.revision, generation_key: this.generationKey, order_ids: [...this.selectedIds], delivery_run: { name: this.settings.name, driver_id: this.driverId, vehicle_id: this.settings.vehicleId, planning_departure: this.settings.departure, routing_origin: this.settings.origin, routing_return_to_depot: this.settings.returnToDepot } })
      // Keep the key and the local preparation if the response is lost; retries are idempotent.
      await this.refreshStatus(true, true)
      const run = this.workspace.runs.find(run => run.id === result.run_id)
      if (!run) throw new Error("El borrador se guardó; falta confirmar su estado. Reintentá sin crear otra vuelta.")
      this.loadDestination(run.id); this.explicitNew = false; this.updateUrl(); this.notice(result.message); return true
    } catch (error) { this.fail(error.message); return false }
    finally { this.busy = false; this.render() }
  }
  async command(kind) {
    if (!this.run || this.busy) return false
    this.busy = true; this.render()
    try { const result = await this.request(kind === "calculate" ? this.run.calculateUrl : this.run.optimizeUrl, "POST", { run_revision: this.revision }); this.notice(result.message); await this.refreshStatus(true); return true }
    catch (error) { this.fail(`Borrador guardado. ${error.message} Podés continuar con la revisión manual.`); return false }
    finally { this.busy = false; this.render() }
  }
  async calculate() { if (await this.saveDraft()) await this.command("calculate") }
  async publish() {
    if (!this.run || this.dirty || this.busy || this.conflicted) return
    const proposal = this.run.proposal
    if (!window.confirm(`¿Publicar esta ruta con ${this.choice === "proposed" ? "el orden propuesto" : "el orden actual"}?`)) return
    this.busy = true; this.render()
    try {
      const body = { run_revision: this.revision }
      if (this.choice === "proposed") { body.proposal_id = proposal.id; body.proposal_fingerprint = proposal.fingerprint }
      else body.review_key = this.run.reviewKey
      const result = await this.request(this.run.publishUrl, "POST", body)
      if (!result.follow_up_url) throw new Error("La publicación sigue pendiente. Revisá el estado en Rutas del día.")
      this.publishedUrl = result.follow_up_url
      await this.refreshStatus(true, true)
      this.loadDestination(null); this.explicitNew = false; this.baseline = this.serialize()
      this.followLinkTarget.href = this.publishedUrl
      this.notice("Ruta publicada. El repartidor la recibirá al sincronizar.")
      if (this.freeOrders.length || this.workspace.runs.some(run => !run.published)) this.noticeTarget.innerHTML += ` <a class="text-action" href="${esc(this.publishedUrl)}">Ver seguimiento →</a>`
      this.updateUrl()
    } catch (error) { this.fail(error.message); await this.refreshStatus(true) }
    finally { this.busy = false; this.render() }
  }

  async request(url, method, data) {
    let response
    try { response = await fetch(url, { method, credentials: "same-origin", redirect: "error", headers: { Accept: "application/json", "Content-Type": "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }, body: JSON.stringify(data), signal: AbortSignal.timeout(20000) }) }
    catch { throw new Error("Sin conexión con el servidor. Se conserva la preparación; reintentá.") }
    if (!response.headers.get("content-type")?.includes("application/json")) throw new Error("No pudimos confirmar la respuesta del servidor. Se conserva la preparación; actualizá tu sesión y reintentá.")
    const result = await response.json()
    if (!response.ok) throw new Error(result.error || "No se pudo guardar; actualizá y revisá la preparación.")
    return result
  }

  scheduleRefresh() { clearTimeout(this.refreshTimer); this.refreshTimer = setTimeout(() => this.refreshStatus(), 300) }
  async refreshStatus(force = false, afterSave = false) {
    if (!this.connected) return false
    while (this.refreshing) { await this.refreshing; if (!force) return true }
    if (!this.connected) return false
    const run = async () => {
      this.statusRequest = new AbortController()
      try {
        const url = new URL(this.statusUrlValue, location.origin); url.searchParams.set("date", this.workspace.date)
        const response = await fetch(url, { cache: "no-store", credentials: "same-origin", redirect: "error", headers: { Accept: "application/json", ...(!force && this.etag ? { "If-None-Match": this.etag } : {}) }, signal: AbortSignal.any([this.statusRequest.signal, AbortSignal.timeout(12000)]) })
        if (response.status === 304) return true
        if (!response.ok) throw new Error("Estado no disponible")
        const next = await response.json()
        if (!this.connected || next.date !== this.workspace.date) return false
        const edited = this.dirty, previousRevision = this.revision
        this.workspace = next; this.etag = response.headers.get("ETag")
        if (!afterSave) {
          const allowed = new Set(next.orders.filter(order => !order.runId || order.runId === this.runId).map(order => order.id))
          const missing = [...this.selectedIds].filter(id => !allowed.has(id))
          missing.forEach(id => this.selectedIds.delete(id))
          if (missing.length) this.notice(`${plural(missing.length, "pedido dejó", "pedidos dejaron")} de estar disponible: ${missing.map(id => `#${id}`).join(", ")}. Revisá la selección; no se volvieron a incluir.`)
          if (this.runId && (!this.run || this.run.revision !== previousRevision)) {
            if (edited || missing.length) { this.conflicted = true; this.conflictTarget.hidden = false; this.conflictTarget.querySelector("span").textContent = "Esta vuelta cambió en otra sesión. Se conserva tu edición; revisá el estado antes de guardar." }
            else if (this.run && !this.run.published) this.loadDestination(this.runId)
            else this.loadDestination(null)
          }
          if (this.mode === "review" && !this.choiceExplicit && this.run?.proposal?.current && this.run.proposal.result.improved && this.run.proposal.result.proposed.feasible) this.choice = "proposed"
        }
        this.render(); return true
      } catch (error) { if (error.name !== "AbortError") this.notice("Sin actualización del estado. Se conserva tu preparación y se reintentará."); return false }
    }
    const pending = run()
    this.refreshing = pending
    try { return await pending } finally { if (this.refreshing === pending) this.refreshing = null }
  }
  async discardChanges() { if (!window.confirm("¿Descartar tu edición y cargar la versión del servidor?")) return; this.loadDestination(this.run?.published ? null : this.runId); this.conflictTarget.hidden = true; this.render() }

  hasUnsavedChanges() { return this.dirty || !!this.locating || this.quickController?.hasUnsavedChanges() }
  confirmDiscard() { return !this.hasUnsavedChanges() || window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y continuar?") }
  beforeVisit(event) { if (this.submitting) return; if (this.busy) { event.preventDefault(); this.notice("Esperá la confirmación del servidor antes de salir de esta vuelta."); return }; const url = new URL(event.detail.url, location.href); const context = url.searchParams.get("planning_date") === this.workspace.date || url.pathname.includes("/repartidores/") && url.searchParams.get("date") === this.workspace.date; if (context) { this.saveView(); return }; if (!this.confirmDiscard()) { event.preventDefault(); return }; this.prepareNavigation() }
  prepareNavigation() { if (this.dirty) { try { const key = sessionStorage.getItem(`${this.storageBase()}:last`); if (key?.startsWith(`${this.storageBase()}:`)) sessionStorage.removeItem(key); sessionStorage.removeItem(`${this.storageBase()}:last`) } catch { /* Storage is optional. */ }; this.skipSave = true } else this.saveView(); this.submitting = true }
  navigateDate(event) { event.preventDefault(); if (this.busy || !this.confirmDiscard()) return; this.prepareNavigation(); Turbo.visit(event.currentTarget.href) }
  selectDate(event) { this.navigateDate(event) }
  changeDate() { const value = this.dateTarget.value; if (!value || value === this.workspace.date) return; if (this.busy || !this.confirmDiscard()) { this.dateTarget.value = this.workspace.date; return }; this.prepareNavigation(); Turbo.visit(`${location.pathname}?date=${encodeURIComponent(value)}`) }
  updateUrl() { const url = new URL(location.href); ["quick_customer_id", "quick_kind", "driver_id", "order_ids[]"].forEach(key => url.searchParams.delete(key)); if (this.runId) { url.searchParams.set("run_id", this.runId); url.searchParams.delete("new") } else { url.searchParams.delete("run_id"); if (this.explicitNew) url.searchParams.set("new", "1"); else url.searchParams.delete("new") }; url.searchParams.set("date", this.workspace.date); history.replaceState(history.state, "", url) }
  storageBase() { return `planning:v2:${this.element.dataset.companyId}:${this.element.dataset.userId}:${this.workspace.date}` }
  saveView() {
    if (!this.settings || !this.connected) return
    try { const destination = this.runId ? `run:${this.runId}` : `new:${this.generationKey}`; const key = `${this.storageBase()}:${destination}`; sessionStorage.setItem(key, JSON.stringify({ runId: this.runId, revision: this.revision, ids: [...this.selectedIds], driverId: this.driverId, settings: this.settings, baseline: this.baseline, generationKey: this.generationKey, explicitNew: this.explicitNew, filters: this.filterState, scroll: this.editorScrollTarget.scrollTop, mobileMap: this.stageTarget.dataset.mobileMap === "true", picker: this.picker })); sessionStorage.setItem(`${this.storageBase()}:last`, key) } catch { /* Storage is optional. */ }
  }
  restoreView() {
    try {
      const key = sessionStorage.getItem(`${this.storageBase()}:last`)
      if (!key?.startsWith(`${this.storageBase()}:`)) return
      const saved = JSON.parse(sessionStorage.getItem(key))
      if (!saved || this.element.dataset.requestedRun && saved.runId !== this.element.dataset.requestedRun || this.element.dataset.explicitNew === "true" && saved.runId) return
      const requestedDriver = new URLSearchParams(location.search).get("driver_id")
      if (!this.element.dataset.requestedRun && requestedDriver && saved.driverId !== requestedDriver) return
      const run = this.workspace.runs.find(run => run.id === saved.runId && !run.published)
      if (saved.runId && (!run || run.revision !== saved.revision)) { this.notice("La vuelta guardada en este navegador cambió. Se cargó la versión actual; revisá la selección."); return }
      const allowed = new Set(this.workspace.orders.filter(order => !order.runId || order.runId === saved.runId).map(order => order.id))
      this.runId = saved.runId; this.revision = saved.revision; this.confirmedIds = new Set(run?.orderIds || []); this.selectedIds = new Set(saved.ids.filter(id => allowed.has(id))); this.driverId = this.workspace.drivers.some(driver => driver.id === saved.driverId) ? saved.driverId : ""; this.settings = saved.settings; this.baseline = saved.baseline; this.generationKey = saved.generationKey; this.explicitNew = saved.explicitNew; this.picker = saved.picker
      this.filterState = saved.filters || this.filterState
      this.searchTarget.value = this.filterState.query; this.linkFilterTarget.value = this.filterState.link; this.timeFilterTarget.value = this.filterState.time; this.unlocatedTarget.checked = this.filterState.unlocated
      requestAnimationFrame(() => { this.editorScrollTarget.scrollTop = saved.scroll || 0; if (saved.mobileMap) this.showMap() })
      if (saved.ids.some(id => !allowed.has(id))) this.notice("Algunos pedidos ya no están disponibles. Se conservaron solo los válidos; revisá la preparación.")
    } catch { /* Ignore invalid or unavailable browser storage. */ }
  }
  notice(message) { this.noticeTarget.textContent = message; this.noticeTarget.hidden = !message }
  fail(message) { this.actionErrorTarget.textContent = message }

  async initMap() {
    try {
      this.routeMap = await createRouteMap(this.mapTarget, { tilesUrl: this.tilesValue, tileError: () => { this.mapStatusTarget.textContent = "Teselas no disponibles. Podés seguir preparando y revisando la ruta." } })
      if (!this.connected) { this.routeMap?.destroy(); return }
      if (!this.routeMap) return
      this.L = this.routeMap.L; this.map = this.routeMap.map; this.map.zoomControl.setPosition("topright")
      this.mapLayer = this.L.layerGroup().addTo(this.map)
      this.mapResize = new ResizeObserver(() => {
        if (!this.mapTarget.clientWidth || !this.mapTarget.clientHeight) return
        cancelAnimationFrame(this.resizeFrame)
        this.resizeFrame = requestAnimationFrame(() => { if (this.connected) { this.map.invalidateSize({ pan: false }); this.fitMap() } })
      })
      this.mapResize.observe(this.mapTarget)
      this.map.on("click", event => { if (this.locating) this.setLocationPoint(event.latlng.lat, event.latlng.lng) })
      this.mapStatusTarget.textContent = ""; this.renderMap(); this.fitMap()
    } catch { if (this.connected) this.mapStatusTarget.textContent = "Mapa no disponible. La lista y la revisión siguen funcionando. Podés confirmar el punto por coordenadas." }
  }
  renderMap() {
    this.mapSelectionTarget.hidden = !this.picker
    this.mapSelectionTarget.textContent = this.selectionCountTarget.textContent
    const issues = this.groups().filter(orders => orders[0].issue)
    this.mapIssuesTarget.hidden = !issues.length || !!this.locating
    this.mapIssuesTarget.innerHTML = issues.map(orders => `<div><span><strong>${esc(orders[0].name)}</strong><small>${esc(orders[0].issueKind === "history" ? "La dirección del pedido difiere de la actual." : orders[0].issueKind === "coverage" ? "Punto fuera de cobertura vial." : "Falta marcar el punto para calcular el recorrido.")}</small></span><button type="button" class="btn btn-white" data-id="${orders[0].id}" data-action="daily-planning#locate">${orders[0].issueKind === "missing" ? "Ubicar" : "Revisar"}</button></div>`).join("")
    if (!this.mapLayer) return
    const focusedTitle = this.mapTarget.contains(document.activeElement) ? document.activeElement.title : null
    this.mapLayer.clearLayers(); this.mapPoints = []
    if (this.workspace.depot) { const point = [this.workspace.depot.latitude, this.workspace.depot.longitude]; this.L.marker(point, { icon: numberedIcon(this.L, "D", "depot"), title: "Depósito" }).bindTooltip("Depósito").addTo(this.mapLayer); this.mapPoints.push(point) }
    const groups = this.picker ? (() => { const byPoint = new Map(); this.visibleOrders().filter(order => validPoint(order.latitude, order.longitude)).forEach(order => { const key = `${order.latitude},${order.longitude}`; if (!byPoint.has(key)) byPoint.set(key, []); byPoint.get(key).push(order) }); return [...byPoint.values()] })() : this.groups()
    groups.forEach((orders, index) => {
      const order = orders[0]
      if (!validPoint(order.latitude, order.longitude)) return
      const selected = orders.filter(row => this.selectedIds.has(row.id)).length
      const label = this.picker ? selected === orders.length ? "✓" : orders.length : index + 1
      const marker = this.L.marker([order.latitude, order.longitude], { icon: numberedIcon(this.L, label, this.picker ? `daily-unassigned-pin ${selected === orders.length ? "chosen" : selected ? "partial" : ""}` : "planning-selected-pin"), title: this.picker ? `${plural(orders.length, "pedido")} · ${order.name}` : `${index + 1}. ${order.name}` }).addTo(this.mapLayer)
      const tooltip = document.createElement("span"); tooltip.textContent = order.name; marker.bindTooltip(tooltip)
      marker.on("click", () => { if (this.locating || this.busy) return; if (this.picker) { orders.forEach(row => { if (selected === orders.length) this.selectedIds.delete(row.id); else this.selectedIds.add(row.id) }); this.changed() } else { const row = [...this.stopsTarget.children].find(row => row.dataset.stopKey === order.key); row?.scrollIntoView({ block: "nearest" }); marker.openTooltip() } })
      this.mapPoints.push([order.latitude, order.longitude])
      if (focusedTitle && marker.options.title === focusedTitle) marker.getElement()?.focus({ preventScroll: true })
    })
    const metrics = this.visibleMetrics()
    if (!this.dirty && validLineGeometry(metrics?.geometry)) this.L.geoJSON(metrics.geometry, { style: { color: "#3B82F6", weight: 5, opacity: .85 } }).addTo(this.mapLayer)
    if (this.locating && this.locationPoint) this.locationMarker = this.L.marker([this.locationPoint.latitude, this.locationPoint.longitude], { icon: numberedIcon(this.L, "?", "planning-location-pin"), title: "Punto propuesto sin confirmar" }).addTo(this.mapLayer)
  }
  fitMap() { if (this.map && this.mapPoints?.length) this.map.fitBounds(this.mapPoints, { padding: [50, 50], maxZoom: 15, animate: false }) }
  showMap() { this.mapOpener = document.activeElement; this.stageTarget.dataset.mobileMap = "true"; requestAnimationFrame(() => { this.map?.invalidateSize({ pan: false }); this.fitMap(); this.mapPaneTarget.querySelector(".planning-mobile-back").focus({ preventScroll: true }) }); this.saveView() }
  showEditor() { this.stageTarget.dataset.mobileMap = "false"; this.mapOpener?.isConnected && this.mapOpener.focus({ preventScroll: true }); this.saveView() }

  locate(event) {
    if (this.busy || this.readonly) return
    const order = this.orderIndex.get(event.currentTarget.dataset.id)
    if (!order) return
    if (order.issueKind !== "missing") { this.notice(order.issue); this.noticeTarget.innerHTML += ` <a class="text-action" href="${esc(order.issueKind === "history" ? order.orderUrl : order.customerUrl)}">${order.issueKind === "history" ? "Revisar pedido" : "Revisar dirección"}</a>`; return }
    this.locationOpener = event.currentTarget
    this.locating = order; this.locationPoint = null
    this.locationTarget.hidden = false
    this.locationTarget.querySelector("[data-location-title]").textContent = `Ubicar a ${order.name} · ${order.address}`
    this.locationTarget.querySelector("[data-location-error]").textContent = ""
    this.locationTarget.querySelector("[data-location-lat]").value = order.customerLatitude ?? ""
    this.locationTarget.querySelector("[data-location-lng]").value = order.customerLongitude ?? ""
    if (innerWidth <= 760) this.showMap()
    this.renderMap(); this.locationTarget.querySelector("[data-location-lat]").focus()
  }
  setLocationPoint(latitude, longitude) { this.locationPoint = { latitude, longitude }; this.locationTarget.querySelector("[data-location-lat]").value = latitude.toFixed(6); this.locationTarget.querySelector("[data-location-lng]").value = longitude.toFixed(6); this.renderMap() }
  async confirmLocation(event) {
    event.preventDefault(); if (!this.locating || this.locatingBusy) return
    this.locatingBusy = true
    try { const result = await this.request(`/admin/planificar-rutas/clientes/${this.locating.customerId}/ubicacion`, "PATCH", { customer_revision: this.locating.customerRevision, latitude: this.locationTarget.querySelector("[data-location-lat]").value, longitude: this.locationTarget.querySelector("[data-location-lng]").value }); await this.refreshStatus(true); this.cancelLocation(); this.notice(result.message) }
    catch (error) { this.locationTarget.querySelector("[data-location-error]").textContent = error.message }
    finally { this.locatingBusy = false }
  }
  cancelLocation() {
    const id = this.locating?.id
    this.locating = null; this.locationPoint = null; this.locationTarget.hidden = true; this.renderMap()
    if (innerWidth <= 760) this.showEditor()
    const area = innerWidth <= 760 ? this.stopsTarget : this.mapIssuesTarget
    const button = [...area.querySelectorAll('[data-action="daily-planning#locate"]')].find(button => button.dataset.id === id)
    const stop = [...this.stopsTarget.querySelectorAll(".planning-stop")].find(row => JSON.parse(row.dataset.orderIds || "[]").includes(id))
    ;(button || stop?.querySelector("summary") || this.driverTarget).focus({ preventScroll: true })
  }

  openQuickStop(event) { if (this.busy || this.readonly) return; this.quickPanelTarget.dataset.integrated = "true"; this.quickController?.open(event) }
  openNewCustomerStop(event) { this.openQuickStop(event); this.quickController?.newCustomer() }
  openCustomerStop(event) { const row = event.currentTarget.dataset; this.openQuickStop(event); this.quickController?.chooseCustomer({ id: row.customerId, name: row.customerName, address: row.customerAddress, city: row.customerCity, located: row.customerLocated === "true", active: true, usual_preferred_time: row.customerPreferredTime, usual_window_start: row.customerWindowStart, usual_window_end: row.customerWindowEnd }); }
  async searchCustomers() {
    clearTimeout(this.customerTimer); this.customerRequest?.abort()
    this.customerTimer = setTimeout(async () => {
      const query = this.customerSearchTarget.value
      this.customerRequest = new AbortController()
      try { const response = await fetch(`/admin/planificar-rutas/clientes?${new URLSearchParams({ q: query })}`, { credentials: "same-origin", signal: this.customerRequest.signal }); if (!response.ok) throw new Error(); const rows = await response.json(); if (!this.connected || this.customerSearchTarget.value !== query) return; this.customerResultsTarget.innerHTML = rows.filter(row => row.active).map(row => `<button type="button" class="planning-customer-choice" data-customer-id="${row.id}" data-customer-name="${esc(row.name)}" data-customer-address="${esc(row.address)}" data-customer-city="${esc(row.city)}" data-customer-located="${row.located}" data-customer-preferred-time="${esc(row.usual_preferred_time)}" data-customer-window-start="${esc(row.usual_window_start)}" data-customer-window-end="${esc(row.usual_window_end)}" data-action="daily-planning#openCustomerStop"><strong>${esc(row.name)}</strong><small>${esc(row.address)}, ${esc(row.city)}</small></button>`).join("") || "<p>No encontramos clientes activos con esa búsqueda. Podés crear uno.</p>" }
      catch (error) { if (error.name !== "AbortError") this.customerResultsTarget.textContent = "No pudimos buscar clientes. Reintentá o creá uno nuevo." }
    }, 200)
  }
  async quickCreated(event) {
    const result = event.detail.result
    if (result.scheduled_date !== this.workspace.date) {
      this.notice(`Obligación creada para ${result.scheduled_date}; no se agregó a esta vuelta.`)
      this.noticeTarget.innerHTML += ` <a class="text-action" href="/admin/planificar-rutas?${new URLSearchParams({ date: result.scheduled_date, ...(result.run_id ? { run_id: result.run_id } : {}) })}">Ver preparación de esa fecha</a>`
      return
    }
    await this.refreshStatus(true)
    if (result.run_id) {
      if (String(result.run_id) === this.runId && this.run?.revision === result.run_revision) {
        this.revision = this.run.revision; this.confirmedIds = new Set(this.run.orderIds); this.selectedIds.add(String(result.order_id)); this.baseline = this.serverBaseline(this.run)
        this.conflicted = false; this.conflictTarget.hidden = true; this.changed()
      } else if (!this.dirty && !this.selectedIds.size) { this.loadDestination(String(result.run_id)); this.updateUrl(); this.render() }
      this.notice("La obligación se agregó al borrador elegido. Todavía no está publicada.")
      if (String(result.run_id) !== this.runId) this.noticeTarget.innerHTML += ` <a class="text-action" href="/admin/planificar-rutas?${new URLSearchParams({ date: this.workspace.date, run_id: result.run_id })}">Ver ese borrador</a>`
      return
    }
    const id = String(result.order_id)
    if (this.freeOrders.some(order => order.id === id)) { this.selectedIds.add(id); this.picker = false; this.changed(); this.notice("Obligación creada y sumada a la preparación. Guardá el borrador para incorporarla a esta vuelta.") }
  }
  quickLocation(event) { if (!this.map || event.detail.clear) { this.quickMarker?.remove(); return }; const { latitude, longitude } = event.detail; if (!validPoint(Number(latitude), Number(longitude))) return; this.quickMarker?.remove(); this.quickMarker = this.L.marker([latitude, longitude], { draggable: true, title: "Punto del cliente nuevo" }).addTo(this.map); this.quickMarker.on("dragend", () => { const point = this.quickMarker.getLatLng(); this.quickPanelTarget.dispatchEvent(new CustomEvent("quick-stop:location-adjusted", { detail: { latitude: point.lat, longitude: point.lng } })) }); this.map.setView([latitude, longitude], 15) }
  async prepareRecurring(event) { try { const result = await this.request(event.currentTarget.dataset.url, "POST", { date: this.workspace.date }); this.notice(result.queued ? "Preparando recurrentes. Todavía no se considera completo el día." : "La preparación ya está solicitada."); await this.refreshStatus(true) } catch (error) { this.fail(error.message) } }
}
