import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { createRouteMap, numberedIcon, validLineGeometry, validPoint } from "route_map"

const esc = value => String(value ?? "").replace(/[&<>"']/g, char => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[char])
const plural = (number, one, many = `${one}s`) => `${number} ${number === 1 ? one : many}`
const quantity = number => new Intl.NumberFormat("es-AR", { maximumFractionDigits: 3 }).format(number)
const units = { unit: ["unidad", "unidades"], pack: ["paquete", "paquetes"], bag: ["bolsa", "bolsas"], box: ["caja", "cajas"], kg: ["kg", "kg"], g: ["g", "g"], l: ["litro", "litros"] }

export default class extends Controller {
  static values = { state: Object, statusUrl: String, saveUrl: String, statusEtag: String, tiles: String }
  static targets = ["date", "daySummary", "stage", "editor", "editorScroll", "driver", "destinationLabel", "settingsSummary", "preparing", "stopsSection", "stops", "stopCount", "reviewLoad", "available", "availableButton", "availableOrders", "search", "cityFilter", "linkFilter", "timeFilter", "unlocated", "selectionCount", "pickFooter", "editFooter", "manualReview", "seeRoute", "frequency", "frequencyWeekly", "frequencyHint", "nextWeekLabel", "empty", "customerSearch", "customerResults", "complete", "published", "publishedFollow", "publishedNext", "onboarding", "driverStep", "driverStepTitle", "driverStepHelp", "customerStep", "customerStepTitle", "customerStepHelp", "followLink", "routeChoice", "calculation", "load", "footer", "footerHint", "save", "primary", "review", "map", "mapPane", "mapStatus", "mapSelection", "mapIssues", "location", "routesDialog", "routes", "runCount", "settingsDialog", "removeDraftAction", "stopWeeklyAction", "scopeDialog", "stopDialog", "stopFrom", "publishDialog", "driverDialog", "orderDialog", "notice", "conflict", "actionError", "quickPanel"]

  connect() {
    this.connected = true
    this.workspace = this.stateValue
    this.etag = this.statusEtagValue
    this.selectedIds = new Set()
    this.generationKey = crypto.randomUUID()
    this.filterState = { query: "", city: "", link: "", time: "", unlocated: false }
    this.areaMode = false
    this.areaStart = null
    this.areaKeydown = event => { if (event.key === "Escape" && this.areaMode) this.cancelArea() }
    document.addEventListener("keydown", this.areaKeydown)
    this.mode = "edit"
    this.choice = "current"
    this.loadDestination(this.element.dataset.initialRun || null, this.element.dataset.initialDriver || "", JSON.parse(this.element.dataset.initialIds || "[]"))
    this.destinationProblem = !!this.element.dataset.requestedRun && !this.workspace.runs.some(run => run.id === this.element.dataset.requestedRun && !run.published)
    this.restoreView()
    this.render()
    this.helpHashChanged = () => { if (location.hash === "#first-steps") this.openFirstSteps() }
    window.addEventListener("hashchange", this.helpHashChanged)
    this.helpClick = event => { if (!event.target.closest?.('.sidebar a[href$="#first-steps"]')) return; event.preventDefault(); history.replaceState(null, "", location.pathname + location.search + "#first-steps"); this.openFirstSteps() }
    document.addEventListener("click", this.helpClick)
    if (location.hash === "#first-steps") this.openFirstSteps()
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
    clearInterval(this.poll); clearTimeout(this.refreshTimer); clearTimeout(this.customerTimer); clearTimeout(this.mapFocusTimer)
    this.statusRequest?.abort(); this.customerRequest?.abort()
    this.mapResize?.disconnect(); cancelAnimationFrame(this.resizeFrame)
    this.routeMap?.destroy()
    document.removeEventListener("keydown", this.areaKeydown)
    window.removeEventListener("beforeunload", this.beforeUnload)
    window.removeEventListener("hashchange", this.helpHashChanged)
    document.removeEventListener("click", this.helpClick)
  }

  openFirstSteps() { const panel = this.element.querySelector("#first-steps"); if (panel) { panel.hidden = false; panel.querySelector("button")?.focus() } }
  closeFirstSteps() { const panel = this.element.querySelector("#first-steps"); if (panel) panel.hidden = true; if (location.hash === "#first-steps") history.replaceState(null, "", location.pathname + location.search); this.driverTarget.focus() }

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
    return JSON.stringify({ ids: [...this.selectedIds], runId: this.runId, driverId: this.driverId, frequency: this.frequency, ...this.settings })
  }

  serverBaseline(run) { return JSON.stringify({ ids: run.orderIds, runId: run.id, driverId: run.driverId || "", frequency: run.weekly ? "weekly" : "once", name: run.name, vehicleId: run.vehicleId || "", departure: run.departure, origin: run.origin, returnToDepot: run.returnToDepot }) }

  // A visit may contain several compatible orders. Their internal order is not part of the visible route.
  routeLayout(ids) {
    const index = this.orderIndex, groups = new Map()
    ids.forEach(id => { const key = index.get(id)?.key; if (!key) return; if (!groups.has(key)) groups.set(key, []); groups.get(key).push(id) })
    return JSON.stringify([...groups].map(([key, members]) => [key, members.sort()]))
  }

  matchesServer(run) {
    return !!run && run.id === this.runId && run.revision === this.revision &&
      this.sameContents(run)
  }

  sameContents(run, compareName = true) {
    const nameMatches = this.settings.name === run?.name || (run?.nameAuto && this.settings.name === JSON.parse(this.baseline || "{}").name)
    return !!run && JSON.stringify([...this.selectedIds].sort()) === JSON.stringify([...run.orderIds].sort()) &&
      this.routeLayout([...this.selectedIds]) === this.routeLayout(run.orderIds) &&
      this.driverId === (run.driverId || "") && this.frequency === (run.weekly ? "weekly" : "once") && (!compareName || nameMatches) &&
      this.settings.vehicleId === (run.vehicleId || "") && this.settings.departure === run.departure &&
      this.settings.origin === run.origin && this.settings.returnToDepot === run.returnToDepot
  }

  showConflict(message) {
    this.conflicted = true; this.conflictTarget.hidden = false
    this.conflictTarget.querySelector("span").textContent = message
    this.fail(message)
  }

  reviewSnapshot() {
    const run = this.run
    if (!run) return null
    const proposal = this.choice === "proposed" ? run.proposal : null
    return { runId: run.id, date: this.workspace.date, revision: run.revision, choice: this.choice,
      reviewKey: run.reviewKey, proposalId: proposal?.id || null, proposalFingerprint: proposal?.fingerprint || null,
      stopIds: (proposal?.result?.proposed?.visit_ids || run.stopIds).map(String), orderIds: [...run.orderIds].map(String),
      name: run.name, driverId: run.driverId, vehicleId: run.vehicleId, departure: run.departure,
      origin: run.origin, returnToDepot: run.returnToDepot }
  }

  captureReview() { const snapshot = this.reviewSnapshot(); if (!snapshot) return; snapshot.stopIds = Object.freeze(snapshot.stopIds); snapshot.orderIds = Object.freeze(snapshot.orderIds); this.reviewed = Object.freeze(snapshot) }
  reviewIsCurrent() { return !!this.reviewed && JSON.stringify(this.reviewed) === JSON.stringify(this.reviewSnapshot()) && this.matchesServer(this.run) }
  invalidateReview() {
    this.reviewed = null; this.dialogReview = null; this.mode = "edit"; this.choice = "current"
    if (this.publishDialogTarget.open) this.publishDialogTarget.close()
    this.fail("La ruta cambió mientras la revisabas. Volvé a revisarla antes de publicar")
  }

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
    this.frequency = run?.weekly ? "weekly" : "once"
    this.frequencyExplicit = false
    this.changeScope = null
    this.explicitNew = this.element.dataset.explicitNew === "true"
    this.baseline = run ? this.serverBaseline(run) : this.serialize()
    this.mode = "edit"; this.choice = "current"; this.picker = !run && !this.selectedIds.size && this.freeOrders.length > 0; this.conflicted = false
    this.publishedUrl = null; this.publishedSnapshot = null
    this.choiceExplicit = false; this.reviewIntent = null; this.pendingOptimize = null; this.needsAlternativeReview = false; this.pendingSaved = null; this.pendingUnknown = false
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

  addDays(iso, days) { const date = new Date(`${iso}T12:00:00Z`); date.setUTCDate(date.getUTCDate() + days); return date.toISOString().slice(0, 10) }
  dateLabel(iso) { return new Intl.DateTimeFormat("es-AR", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" }).format(new Date(`${iso}T12:00:00Z`)).replaceAll(",", "").replaceAll(".", "") }

  render() {
    if (!this.connected) return
    if (this.choice === "proposed" && !this.run?.proposal?.current) { this.choice = "current"; this.needsAlternativeReview = true }
    const groups = this.groups()
    const success = this.mode === "success"
    const complete = !this.freeOrders.length && !this.workspace.runs.some(run => !run.published) && this.workspace.runs.some(run => run.published) && !this.workspace.preparing && !this.explicitNew
    const onboarding = !this.workspace.drivers.length || !this.workspace.customersCount
    this.onboardingTarget.hidden = !onboarding || success
    this.publishedTarget.hidden = !success
    if (success) { this.publishedFollowTarget.href = this.publishedUrl; this.publishedNextTarget.href = `${location.pathname}?date=${this.addDays(this.workspace.date, 7)}` }
    this.driverStepTarget.textContent = this.workspace.drivers.length ? "✓" : "1"
    this.driverStepTarget.classList.toggle("done", !!this.workspace.drivers.length)
    this.driverStepTitleTarget.textContent = this.workspace.drivers.length ? `${this.workspace.drivers.length} repartidor${this.workspace.drivers.length === 1 ? "" : "es"}` : "Agregar repartidor"
    this.driverStepHelpTarget.textContent = this.workspace.drivers.length ? "Agregar otro" : "Quién hace el reparto"
    this.customerStepTarget.textContent = this.workspace.customersCount ? "✓" : "2"
    this.customerStepTarget.classList.toggle("done", !!this.workspace.customersCount)
    this.customerStepTitleTarget.textContent = this.workspace.customersCount ? `${this.workspace.customersCount} cliente${this.workspace.customersCount === 1 ? "" : "s"}` : "Agregar cliente"
    this.customerStepHelpTarget.textContent = this.workspace.customersCount ? "Agregar otro" : "Días, horario y tipo de visita"
    this.editorTarget.querySelector(".planning-editor-head").hidden = complete || onboarding || success || this.mode === "review"
    this.completeTarget.hidden = !complete || success
    this.routeChoiceTarget.hidden = complete || onboarding || success || !this.runChoiceRequired
    this.stopsSectionTarget.hidden = complete || onboarding || success || this.runChoiceRequired || this.picker
    this.availableTarget.hidden = !this.picker || complete || onboarding || success
    this.frequencyTarget.hidden = complete || onboarding || success || this.picker || this.runChoiceRequired || this.mode === "review" || !groups.length
    this.emptyTarget.hidden = complete || onboarding || success || this.picker || this.runChoiceRequired || groups.length > 0 || this.freeOrders.length > 0 || this.past
    this.footerTarget.hidden = complete || onboarding || success || this.runChoiceRequired
    this.pickFooterTarget.hidden = !this.picker
    this.editFooterTarget.hidden = this.picker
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
    this.reviewLoadTarget.hidden = this.mode !== "review" || !this.run
    if (this.run) this.reviewLoadTarget.href = this.run.loadUrl
    this.runCountTarget.textContent = this.workspace.runs.length
    const counts = this.workspace.dateCounts || {}, date = this.workspace.date
    const parts = [[counts.customers?.[date] ?? counts.orders?.[date], "cliente del día", "clientes del día"], [counts.unassigned?.[date], "sin ruta", "sin ruta"], [counts.drafts?.[date], "borrador", "borradores"], [counts.published?.[date], "publicada", "publicadas"]]
    this.daySummaryTarget.innerHTML = `<span class="planning-summary-counts">${parts.map(([number, one, many], index) => `<${index === 0 ? "strong" : "span"}>${esc(plural(Number(number || 0), one, many))}</${index === 0 ? "strong" : "span"}>`).join("")}</span><a class="planning-next-week" href="${esc(`${location.pathname}?date=${this.addDays(this.workspace.date, 7)}`)}" data-action="daily-planning#navigateDate">→ Próxima semana</a>`
    this.element.querySelectorAll(".planning-date-strip a").forEach(link => {
      const date = new URL(link.href).searchParams.get("date"), counts = this.workspace.dateCounts
      if (!counts) return
      link.querySelector("span").textContent = `${counts.orders[date] || 0} pedidos · ${counts.unassigned[date] || 0} sin ruta`
      link.querySelector("small").textContent = `${counts.drafts[date] || 0} borradores · ${counts.published[date] || 0} publicadas`
    })
    this.availableButtonTarget.textContent = `${plural(new Set(this.freeOrders.filter(order => !this.selectedIds.has(order.id)).map(order => order.customerId)).size, "cliente disponible", "clientes disponibles")} · Editar selección`
    this.availableButtonTarget.hidden = this.mode === "review" || !!this.readonly
    this.reviewTarget.hidden = complete || onboarding || success || this.mode !== "review"
    this.renderStops(groups)
    this.renderAvailable()
    const recurrent = this.selectedOrders.some(order => order.scheduleId)
    if (!this.frequencyExplicit && !this.run) this.frequency = recurrent ? "weekly" : "once"
    this.frequencyWeeklyTarget.disabled = !recurrent && !this.run?.weekly
    this.frequencyTarget.querySelectorAll('input[name="planning-frequency"]').forEach(input => { input.checked = input.value === this.frequency; input.disabled = !!this.run?.weekly || input.value === "weekly" && !recurrent })
    this.nextWeekLabelTarget.textContent = this.run?.weekly ? (this.run.nextWeeklyDate ? `${this.run.nextWeeklyPublished ? "Próxima hoja publicada" : "Próximo borrador"} · ${this.dateLabel(this.run.nextWeeklyDate)}` : "Sin próxima hoja programada") : `Próximo borrador · ${this.dateLabel(this.addDays(this.workspace.date, 7))}`
    this.frequencyHintTarget.textContent = this.run?.weekly ? "" : recurrent && this.selectedOrders.some(order => !order.scheduleId) ? "Los pedidos puntuales quedan solo en esta hoja; la próxima incluye únicamente las obligaciones semanales." : !recurrent ? "Seleccioná una obligación semanal para repetir la ruta." : ""
    this.renderRoutes()
    this.renderCalculation()
    this.renderReview()
    this.loadTarget.hidden = !this.run
    if (this.run) this.loadTarget.innerHTML = `${this.dirty ? "<p>El plan de carga corresponde al último borrador guardado.</p>" : ""}<a class="text-action" href="${esc(this.run.loadUrl)}">Plan de carga · imprimir o descargar CSV</a> · <a class="text-action" href="${esc(this.run.printUrl)}" target="_blank" rel="noopener">Imprimir hoja</a> · <a class="text-action" href="${esc(this.run.url)}">Ver hoja e historial</a>`
    const overLimit = groups.length > 100
    this.saveTarget.hidden = this.mode === "review" || !!this.readonly
    this.saveTarget.disabled = this.busy || !groups.length || overLimit || this.conflicted || this.past
    this.primaryTarget.disabled = this.busy || !!this.pendingOptimize || !!this.pendingSaved || !!this.pendingUnknown || this.needsAlternativeReview || !groups.length || overLimit || this.conflicted || this.past || (this.mode === "review" && !this.driverValid)
    this.manualReviewTarget.hidden = this.mode === "review" || groups.length < 2 || !this.canOptimize() || this.past || !!this.readonly
    this.primaryTarget.textContent = this.busy ? "Esperá…" : this.pendingOptimize ? "Calculando recorrido…" : this.mode === "review" ? "Publicar ruta" : this.canOptimize() ? "Optimizar y revisar →" : "Revisar ruta →"
    this.footerHintTarget.textContent = overLimit ? `Son ${groups.length} paradas. El límite es 100 por vuelta; no se recortó ningún pedido.` : this.mode === "review" ? `Se publica únicamente la hoja del ${this.dateLabel(this.workspace.date)}.` : groups.some(orders => orders[0].issue) ? "Podés continuar con el orden manual." : this.canOptimize() ? "Optimizar envía las coordenadas a OSRM." : "El repartidor verá la ruta cuando la publiques."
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
      return `<li class="planning-stop" data-stop-key="${esc(order.key)}" data-order-ids="${esc(JSON.stringify(orders.map(row => row.id)))}"><span class="planning-stop-number">${index + 1}</span><div class="planning-stop-body"><strong>${esc(order.name)}</strong><p>${esc(order.address)}</p><div class="planning-stop-meta"><small class="planning-stop-time"><svg class="ic" width="14" height="14" aria-hidden="true"><use href="#i-clock"></use></svg>${esc(order.time || "Sin horario")}</small><span class="planning-payload"><svg class="ic" width="14" height="14" aria-hidden="true"><use href="#${orders.some(row => row.kind === "delivery") ? "i-package" : "i-store"}"></use></svg>${esc(this.payload(orders))}</span></div>${this.stopTiming(order) ? `<small>${esc(this.stopTiming(order))}</small>` : ""}${order.issue ? `<div class="planning-row-warning"><span>${order.issueKind === "history" ? "Dirección histórica distinta" : order.issueKind === "coverage" ? "Fuera de cobertura vial" : "Ubicación pendiente"}</span>${editable ? `<button type="button" class="text-action" data-id="${order.id}" data-focus-key="locate-${order.id}" data-action="daily-planning#locate">${order.issueKind === "missing" ? "Ubicar" : "Revisar"}</button>` : ""}</div>` : ""}${orders.length > 1 ? `<small>${plural(orders.length, "pedido")} en esta parada · ${orders.map(row => row.scheduleId ? "Semanal" : "Puntual").join(" · ")}</small>` : ""}</div>${editable ? `<details class="planning-stop-menu"><summary aria-label="Opciones de ${esc(order.name)}" data-focus-key="options-${order.id}">···</summary><div><button type="button" data-id="${order.id}" data-action="daily-planning#orderDetails">Ver detalle y pedidos</button><button type="button" data-id="${order.id}" data-direction="-1" data-focus-key="up-${order.id}" data-action="daily-planning#moveStop" ${index === 0 ? "disabled" : ""}>Subir parada ${index + 1}</button><button type="button" data-id="${order.id}" data-direction="1" data-focus-key="down-${order.id}" data-action="daily-planning#moveStop" ${index === groups.length - 1 ? "disabled" : ""}>Bajar parada ${index + 1}</button><button type="button" data-id="${order.id}" data-action="daily-planning#removeStop">Quitar de la preparación</button></div></details>` : ""}</li>`
    }).join("") || '<li class="planning-no-stops">Todavía no hay paradas. Elegí un repartidor para ver sus sugerencias o sumá pedidos disponibles.</li>'
    if (this.mode !== "review" && !this.readonly) this.stopsTarget.querySelectorAll(".planning-stop").forEach(stop => {
      const menu = stop.querySelector(".planning-stop-menu > div")
      if (!menu) return
      JSON.parse(stop.dataset.orderIds).map(id => this.orderIndex.get(id)).filter(row => row?.scheduleId).forEach(row => {
        const button = document.createElement("button")
        button.type = "button"; button.dataset.id = row.id; button.dataset.action = "daily-planning#omitWeekly"
        button.textContent = `Omitir solo este ${this.dateLabel(this.workspace.date)} · ${row.kind === "visit" ? "visita" : "entrega"}`
        menu.append(button)
      })
    })
    this.stopsTarget.querySelectorAll("details summary").forEach(summary => { if (opened.has(summary.dataset.focusKey)) summary.closest("details").open = true })
    if (focus) {
      let button = [...this.stopsTarget.querySelectorAll("[data-focus-key]")].find(button => button.dataset.focusKey === focus)
      if (button?.disabled) button = button.closest("details").querySelector("button[data-focus-key]:not(:disabled)") || button.closest("details").querySelector("summary")
      if (button) { if (button.tagName !== "SUMMARY") button.closest("details")?.setAttribute("open", ""); button.focus({ preventScroll: true }) }
    }
  }

  visibleOrders() {
    const query = this.filterState.query.toLocaleLowerCase("es").trim()
    const collator = new Intl.Collator("es-AR", { sensitivity: "base", numeric: true })
    return this.workspace.orders.filter(order => !order.runId || order.runId === this.runId).filter(order => {
      const link = order.driverId ? order.driverId === this.driverId ? "linked" : "other" : order.profile ? "unlinked" : "unassigned"
      return (!query || `${order.name} ${order.address} ${order.city}`.toLocaleLowerCase("es").includes(query)) && (!this.filterState.city || order.city === this.filterState.city) && (!this.filterState.link || link === this.filterState.link) && (!this.filterState.time || order.timeGroup === this.filterState.time) && (!this.filterState.unlocated || !!order.issue)
    }).sort((a, b) => collator.compare(a.name, b.name) || collator.compare(a.address, b.address) || Number(a.id) - Number(b.id))
  }

  renderAvailable() {
    const focused = this.availableOrdersTarget.contains(document.activeElement) ? document.activeElement.value : null
    const rows = this.visibleOrders()
    const hidden = this.selectedOrders.filter(order => !rows.includes(order)).length
    const chosen = this.groups().length
    const clients = new Set(this.selectedOrders.map(order => order.customerId)).size
    this.selectionCountTarget.textContent = `${plural(clients, "cliente seleccionado", "clientes seleccionados")}${chosen ? ` · ${plural(chosen, "parada")} · ${plural(this.selectedOrders.length, "pedido")}` : ""}${hidden ? ` · ${hidden} fuera del filtro` : ""}`
    this.seeRouteTarget.disabled = chosen === 0 || this.busy || this.readonly
    this.availableOrdersTarget.innerHTML = rows.map(order => `<label class="planning-available-order choiceRow ${this.selectedIds.has(order.id) ? "chosen" : ""}" data-order-id="${order.id}" data-rh-ui="filaCliente"><input type="checkbox" value="${order.id}" ${this.selectedIds.has(order.id) ? "checked" : ""} data-action="change->daily-planning#toggleOrder"><span><b data-rh-ui="nombreCliente">${esc(order.name)}</b><small>${esc(order.address)}</small><small>${esc(order.time || "Sin horario")} · ${order.kind === "visit" ? "Visita" : order.scheduleId ? "Entrega fija" : "Pedido puntual"}</small>${order.issue ? `<small class="planning-warning">Ubicación pendiente · ${esc(order.issue)}</small>` : ""}</span></label>`).join("") || '<p class="planning-no-matches">No hay clientes con estos filtros. Limpiá los filtros o agregá una parada.</p>'
    const toggle = this.availableTarget.querySelector('[data-action="daily-planning#selectVisible"]')
    if (toggle) toggle.innerHTML = `<svg class="ic" width="14" height="14" aria-hidden="true"><use href="#ic-ListChecks"></use></svg> ${rows.length && rows.every(order => this.selectedIds.has(order.id)) ? "Desmarcar visibles" : "Seleccionar visibles"}`
    if (focused) [...this.availableOrdersTarget.querySelectorAll("input")].find(input => input.value === focused)?.focus({ preventScroll: true })
  }

  toggleOrder(event) { if (event.target.checked) this.selectedIds.add(event.target.value); else this.selectedIds.delete(event.target.value); this.changed() }
  changed() { this.mode = "edit"; this.choice = "current"; this.reviewed = null; this.pendingOptimize = null; this.actionErrorTarget.textContent = ""; this.render() }
  filter() { this.filterState = { query: this.searchTarget.value, city: this.cityFilterTarget.value, link: this.linkFilterTarget.value, time: this.timeFilterTarget.value, unlocated: this.unlocatedTarget.checked }; this.renderAvailable(); this.renderMap(); this.saveView() }
  clearFilters() { this.searchTarget.value = ""; this.cityFilterTarget.value = ""; this.linkFilterTarget.value = ""; this.timeFilterTarget.value = ""; this.unlocatedTarget.checked = false; this.filter() }
  selectVisible() { const rows = this.visibleOrders(); const clear = rows.length && rows.every(order => this.selectedIds.has(order.id)); rows.forEach(order => clear ? this.selectedIds.delete(order.id) : this.selectedIds.add(order.id)); this.changed() }
  clearSelection() { this.selectedIds.clear(); this.changed() }
  seeRoute() { if (!this.selectedIds.size || this.busy) return; this.picker = false; this.render(); this.fitMap(); this.editorScrollTarget.scrollTop = 0; this.stopsSectionTarget.querySelector("h2")?.focus({ preventScroll: true }) }
  frequencyChanged(event) { this.frequency = event.currentTarget.value; this.frequencyExplicit = true; this.changed() }
  openAvailable() { this.picker = true; this.mode = "edit"; this.render(); this.fitMap(); this.searchTarget.focus() }
  closeAvailable() { this.picker = false; this.render(); this.fitMap(); (this.availableButtonTarget.hidden ? this.stopsTarget.querySelector("summary") || this.driverTarget : this.availableButtonTarget).focus() }

  driverChanged() {
    if (this.driverTarget.value === "_add") { this.driverTarget.value = this.driverId; document.getElementById("modal").src = `/admin/repartidores/new?planning_date=${encodeURIComponent(this.workspace.date)}`; return }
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
    this.removeDraftActionTarget.hidden = !this.run?.editable
    this.stopWeeklyActionTarget.hidden = !this.run?.weekly || !this.run?.editable
  }
  settingsOriginChanged() { const form = this.settingsDialogTarget; const check = form.querySelector('[name="returnToDepot"]'); check.disabled = form.querySelector('[name="origin"]').value === "open" || !this.workspace.depot; if (check.disabled) check.checked = false }
  applySettings(event) { event.preventDefault(); const values = new FormData(event.currentTarget); this.settings = { name: values.get("name"), vehicleId: values.get("vehicleId"), departure: values.get("departure"), origin: values.get("origin"), returnToDepot: values.get("returnToDepot") === "on" }; this.settingsDialogTarget.close(); this.changed() }

  chooseScope() { return new Promise(resolve => { this.scopeResolver = resolve; this.openDialog(this.scopeDialogTarget) }) }
  selectScope(event) { const answer = event.currentTarget.dataset.scope; this.scopeDialogTarget.close(); this.scopeResolver?.(answer); this.scopeResolver = null; this.dialogOpener?.focus() }
  cancelScope(event) { event.preventDefault(); this.scopeDialogTarget.close(); this.scopeResolver?.(null); this.scopeResolver = null; this.dialogOpener?.focus() }

  async removeDraft() {
    if (!this.run?.editable || this.busy || !this.confirmDiscard()) return
    if (!window.confirm(`¿Quitar el borrador de ${this.workspace.date}? Las obligaciones volverán a estar disponibles para esa fecha.`)) return
    const run = this.run
    this.settingsDialogTarget.close()
    this.busy = true; this.render()
    try {
      const result = await this.request(run.removeDraftUrl, "DELETE", { run_revision: run.revision, template_revision: run.weeklyTemplateRevision })
      await this.refreshStatus(true, true)
      this.loadDestination(null); this.explicitNew = true; this.render(); this.updateUrl(); this.notice(result.message)
    } catch (error) { this.fail(error.message); await this.refreshStatus(true) }
    finally { this.busy = false; this.render() }
  }

  openStopWeekly() {
    if (!this.run?.weekly || this.busy) return
    this.settingsDialogTarget.close()
    this.stopFromTarget.min = this.addDays(this.workspace.date, 7)
    this.stopFromTarget.value = this.stopFromTarget.min
    this.openDialog(this.stopDialogTarget)
  }

  async stopWeekly() {
    if (!this.run?.weekly || this.busy || !this.stopFromTarget.validity.valid) return
    const run = this.run, from = this.stopFromTarget.value
    this.stopDialogTarget.close()
    this.busy = true; this.render()
    try {
      const result = await this.request(run.stopWeeklyUrl, "POST", { run_revision: run.revision, template_revision: run.weeklyTemplateRevision, from })
      await this.refreshStatus(true, true)
      this.notice(result.message)
    } catch (error) { this.fail(error.message); await this.refreshStatus(true) }
    finally { this.busy = false; this.render() }
  }

  renderRoutes() {
    this.routesTarget.innerHTML = this.workspace.runs.map(run => `<article class="planning-day-run" data-run-id="${run.id}"><strong>${esc(run.name)}</strong><p>Vuelta ${this.workspace.runs.filter(row => row.driverId === run.driverId && Number(row.id) <= Number(run.id)).length} · ${esc(run.driverName || "Sin repartidor")} · ${esc(run.departure)} · ${plural(run.stopCount, "parada")} · ${run.weekly ? "Ruta habitual · " : ""}${run.published ? "Publicada" : run.publication === "pending" ? "Publicación pendiente" : run.publication === "failed" ? `Publicación fallida: ${esc(run.publicationError || "No se pudo preparar el recorrido")}` : "Borrador"}</p>${run.weeklyWarning ? `<p class="planning-warning">${esc(run.weeklyWarning)}</p>` : ""}${run.published ? `<a class="text-action" href="${esc(run.followUrl)}">Ver en Seguimiento</a>` : `<button type="button" class="btn btn-white" data-id="${run.id}" data-action="daily-planning#resumeRun">Retomar esta vuelta</button>`}</article>`).join("") || "<p>Todavía no hay rutas guardadas en esta fecha.</p>"
    this.routesTarget.querySelectorAll("[data-run-id]").forEach(card => {
      const run = this.workspace.runs.find(row => row.id === card.dataset.runId)
      if (!run?.weekly) return
      const detail = document.createElement("p")
      detail.textContent = `Ruta habitual vigente desde ${this.dateLabel(run.weeklyEffectiveFrom)}${run.weeklyEffectiveUntil ? ` hasta ${this.dateLabel(run.weeklyEffectiveUntil)}` : ""}.`
      card.append(detail)
      if (run.nextWeeklyDate) {
        const link = document.createElement("a")
        link.className = "text-action"; link.href = run.nextWeeklyUrl || `/admin/planificar-rutas?date=${encodeURIComponent(run.nextWeeklyDate)}`
        link.textContent = `${run.nextWeeklyPublished ? "Ver en Seguimiento" : "Ver próxima hoja"} · ${this.dateLabel(run.nextWeeklyDate)}`
        card.append(link)
      }
    })
    if (this.workspace.omitted?.length) this.routesTarget.innerHTML += `<h3>Omitidas solo este día</h3>${this.workspace.omitted.map(row => `<article class="planning-day-run"><strong>${esc(row.name)}</strong><p>La obligación semanal no se incluye en esta fecha.</p><button type="button" class="text-action" data-url="${esc(row.recoverUrl)}" data-action="daily-planning#recoverWeekly">Recuperar</button></article>`).join("")}`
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
  async omitWeekly(event) {
    const order = this.orderIndex.get(event.currentTarget.dataset.id)
    if (!order?.scheduleId || this.busy || this.readonly) return
    const wasDirty = this.dirty, previousRunId = this.runId
    const local = { settings: this.settings, driverId: this.driverId, frequency: this.frequency,
      frequencyExplicit: this.frequencyExplicit, baseline: this.baseline }
    this.busy = true; this.render()
    try {
      const result = await this.request(`/admin/planificar-rutas/obligaciones/${order.id}/omitir`, "POST", {
        date: this.workspace.date, order_revision: order.revision, visit_id: order.visitId,
        run_id: order.runId, run_revision: order.runId === this.runId ? this.revision : null,
        review_key: order.runId === this.runId ? this.run?.reviewKey : null })
      this.selectedIds.delete(order.id)
      await this.refreshStatus(true, false, result.empty ? previousRunId : null)
      if (previousRunId && result.empty) {
        const retained = [...this.selectedIds]
        const conflict = this.conflicted
        this.loadDestination(null, local.driverId, retained)
        this.explicitNew = true
        if (retained.length) {
          this.settings = local.settings; this.frequency = local.frequency; this.frequencyExplicit = local.frequencyExplicit
          if (wasDirty) this.baseline = local.baseline
        }
        this.conflicted = conflict; this.conflictTarget.hidden = !conflict
        this.updateUrl(); this.saveView()
      } else if (previousRunId && this.run?.revision === result.run_revision) {
        this.revision = this.run.revision; this.confirmedIds = new Set(this.run.orderIds)
        this.baseline = this.serverBaseline(this.run); this.conflicted = false; this.conflictTarget.hidden = true
      }
      this.render(); this.notice(result.message)
    } catch (error) { this.fail(error.message); await this.refreshStatus(true) }
    finally { this.busy = false; this.render() }
  }
  async recoverWeekly(event) {
    if (this.busy || this.past) return
    this.busy = true; this.render()
    try {
      const result = await this.request(event.currentTarget.dataset.url, "DELETE", { date: this.workspace.date })
      await this.refreshStatus(true)
      this.renderRoutes(); this.notice(result.message)
    } catch (error) { this.fail(error.message); await this.refreshStatus(true) }
    finally { this.busy = false; this.render() }
  }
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
    if (proposal?.status === "queued" || proposal?.status === "processing") message += " Calculando recorrido… El borrador está guardado y sigue sin publicar."
    else if (proposal && !proposal.current) message += ` ${proposal.status === "failed" ? `No se pudo optimizar: ${proposal.error}` : "Propuesta vencida o desactualizada. Conservá el orden manual o solicitá otro cálculo."}`
    if (calculation?.state === "queued" || calculation?.state === "processing") message += " Calculando orden actual…"
    else if (calculation?.state === "failed") message += ` No se pudo calcular: ${calculation.error}. Podés revisar manualmente.`
    else if (calculation?.state === "ready" && !calculation.current) message += " Cálculo desactualizado. Volvé a calcular o revisá manualmente sin kilómetros ni ETA."
    this.calculationTarget.innerHTML = `${message ? `<p>${esc(message)}</p>` : ""}${this.pendingSaved ? '<button type="button" class="text-action" data-action="daily-planning#retrySavedDraft">Reintentar lectura</button>' : ""}${this.pendingUnknown ? '<button type="button" class="text-action" data-action="daily-planning#checkUnknownSave">Consultar estado del guardado</button>' : ""}${this.mode !== "review" && !this.pendingOptimize && this.canCalculate() ? '<button type="button" class="text-action" data-action="daily-planning#calculate">Calcular en este orden</button>' : ""}${!this.dirty && calculation?.current ? `<p>${esc(this.metricsText(calculation.result))} · ${esc(calculation.risk)} (estimado OSRM).</p>` : ""}`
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
    const driverName = this.workspace.drivers.find(driver => driver.id === this.driverId)?.name || this.run.driverName || "Sin repartidor"
    const initials = driverName.split(/\s+/).slice(0, 2).map(part => part[0] || "").join("").toUpperCase()
    this.reviewTarget.querySelector("[data-review-person]").innerHTML = `<span class="planning-review-avatar">${esc(initials)}</span><span><strong>${esc(driverName)}</strong><small>${esc(this.dateLabel(this.workspace.date))} · ${esc(this.settings.departure)} · ${esc(this.settings.origin === "open" ? "Primer cliente" : "Depósito")}${this.settings.returnToDepot && this.settings.origin !== "open" ? " · con regreso" : ""}</small></span>`
    this.reviewTarget.querySelector("[data-review-counts]").textContent = `${plural(this.groups().length, "parada")} · ${plural(deliveries, "entrega")} · ${plural(visits, "visita")}`
    this.reviewTarget.querySelector("[data-review-next]").innerHTML = this.run.weekly ? `<svg class="ic" width="16" height="16" aria-hidden="true"><use href="#ic-Repeat2"></use></svg> Ruta semanal${this.run.nextWeeklyDate ? ` · Próxima hoja ${esc(this.dateLabel(this.run.nextWeeklyDate))}` : " · Sin próxima hoja programada"}` : "Solo esta fecha"
    const comparison = this.reviewTarget.querySelector("[data-comparison]")
    comparison.hidden = !this.run.proposal?.current && !this.needsAlternativeReview
    comparison.querySelectorAll("button").forEach(button => { button.setAttribute("aria-pressed", String(button.dataset.choice === this.choice)); button.disabled = button.dataset.choice === "proposed" && (!this.run.proposal?.current || !this.run.proposal?.result?.proposed?.feasible) })
    const metrics = this.visibleMetrics()
    this.reviewTarget.querySelector("[data-review-notice]").textContent = metrics?.feasible === false ? "Recorrido inviable por ventanas o conexiones; revisá el orden manual." : metrics ? this.metricsText(metrics) : "ⓘ Orden manual sin cálculo vial."
    this.reviewTarget.querySelector("[data-review-metrics]").innerHTML = `${this.needsAlternativeReview ? '<p class="planning-warning">La propuesta dejó de estar vigente. Elegí explícitamente Orden actual antes de confirmar.</p>' : ""}${this.choice === "proposed" && this.run.proposal?.current ? `<p>${esc(this.run.proposal.message)}</p>` : ""}${metrics && this.workspace.workday && metrics.finish > metrics.departure + this.workspace.workday * 60 ? '<p class="planning-warning">Este orden supera la jornada máxima configurada. Revisá el riesgo antes de publicar.</p>' : ""}${left.length ? `<p class="planning-warning">${esc(plural(left.length, "pedido vinculado sin incluir", "pedidos vinculados sin incluir"))}.</p>` : ""}${this.groups().filter(orders => orders[0].issue).map(orders => `<p class="planning-warning">${esc(orders[0].name)} · ${esc(orders[0].issue)}</p>`).join("")}`
    this.reviewTarget.querySelector(".planning-review-calculate").hidden = !this.canCalculate() || !!this.busy
  }
  chooseAlternative(event) { this.choice = event.currentTarget.dataset.choice; this.choiceExplicit = true; this.needsAlternativeReview = false; this.captureReview(); this.render() }
  editRoute() { this.mode = "edit"; this.choice = "current"; this.reviewed = null; this.render(); this.driverTarget.focus() }

  async primaryAction() {
    if (this.busy) return
    if (this.mode === "review") return this.publish()
    if (!this.driverValid) { this.manualAfterDriver = false; this.reviewAfterDriver = true; this.notice("Elegí quién reparte para continuar a la revisión. Podés guardar sin repartidor."); this.driverTarget.focus(); try { this.driverTarget.showPicker?.() } catch { /* Focusing the native select remains available. */ }; return }
    await this.startReview()
  }
  reviewManual() { if (this.busy) return; this.pendingOptimize = null; if (!this.driverValid) { this.manualAfterDriver = true; this.reviewAfterDriver = true; this.driverTarget.focus(); return }; return this.startReview(false) }
  async startReview(optimize = this.canOptimize()) {
    if (this.readonly && this.dirty) { this.fail("Esta vuelta cambió. Revisá la versión del servidor antes de publicar."); return }
    if (!this.readonly && !await this.saveDraft()) return
    if (!this.matchesServer(this.run)) { this.showConflict("La preparación visible difiere del borrador confirmado. Compará la selección antes de revisar."); this.render(); return }
    this.reviewIntent = optimize ? "optimize" : "manual"
    this.choice = "current"; this.choiceExplicit = !optimize
    if (optimize) {
      this.pendingOptimize = { runId: this.runId, revision: this.revision }
      if (!await this.command("optimize")) { this.pendingOptimize = null; this.render(); return }
      if (this.mode === "review") return
      if (!this.pendingOptimize) { this.notice(this.run?.proposal?.error || "No se pudo obtener una propuesta. Podés reintentar o revisar el orden manual."); this.render(); return }
      if (this.run?.proposal?.current && this.run.proposal.status === "ready" && String(this.run.proposal.id) === this.pendingOptimize?.proposalId) {
        this.pendingOptimize = null
      } else { this.notice("Optimizando recorrido…"); this.render(); return }
    }
    this.mode = "review"; this.picker = false
    if (optimize && !this.choiceExplicit && this.run?.proposal?.current && this.run.proposal.result.improved && this.run.proposal.result.proposed.feasible) this.choice = "proposed"
    this.captureReview()
    this.render(); this.editorScrollTarget.scrollTop = 0; this.reviewTarget.querySelector("h2").setAttribute("tabindex", "-1"); this.reviewTarget.querySelector("h2").focus()
  }
  async saveDraft() {
    if (this.busy || this.conflicted || !this.selectedIds.size || this.past) return false
    if (this.pendingUnknown) return this.checkUnknownSave()
    if (this.pendingSaved) return this.confirmSavedDraft()
    if (this.run && !this.dirty && this.matchesServer(this.run)) { this.notice("El borrador ya está guardado. Todavía no está publicado."); return true }
    if (this.run?.weekly && !this.changeScope) {
      this.changeScope = await this.chooseScope()
      if (!this.changeScope) return false
    }
    this.busy = true; this.savingDraft = true; this.render()
    try {
      const result = await this.request(this.saveUrlValue, "POST", { date: this.workspace.date, run_id: this.runId, run_revision: this.revision, generation_key: this.generationKey, order_ids: [...this.selectedIds], repeat_weekly: this.frequency === "weekly", change_scope: this.changeScope, delivery_run: { name: this.settings.name, driver_id: this.driverId, vehicle_id: this.settings.vehicleId, planning_departure: this.settings.departure, routing_origin: this.settings.origin, routing_return_to_depot: this.settings.returnToDepot } })
      this.pendingSaved = { runId: String(result.run_id), revision: result.revision, message: result.message }
      return await this.confirmSavedDraft()
    } catch (error) { if (error.unknownOutcome) { this.pendingUnknown = true; this.notice("No pudimos confirmar si el POST se guardó. Consultá el estado antes de volver a enviar.") }; this.fail(error.message); return false }
    finally { this.savingDraft = false; this.busy = false; this.render() }
  }
  async confirmSavedDraft() {
    const expected = this.pendingSaved
    if (!expected) return false
    if (!await this.refreshStatus(true, true)) {
      this.notice("Borrador guardado. Falta actualizar la vista. Usá Reintentar lectura para continuar.")
      this.render(); return false
    }
    const run = this.workspace.runs.find(row => row.id === expected.runId)
    if (!run || run.revision !== expected.revision) {
      this.pendingSaved = null
      this.showConflict("El borrador cambió en otra sesión después de guardar. Se conserva tu preparación para comparar.")
      this.render(); return false
    }
    if (!this.sameContents(run, !!this.runId)) {
      this.pendingSaved = null
      this.showConflict("El servidor confirmó una preparación distinta de la visible. Revisá la selección y los horarios.")
      this.render(); return false
    }
    this.pendingSaved = null
    this.loadDestination(run.id); this.explicitNew = false; this.updateUrl(); this.notice(expected.message); return true
  }
  retrySavedDraft() { return this.confirmSavedDraft() }
  async checkUnknownSave() {
    if (!await this.refreshStatus(true, true)) { this.notice("Todavía no se pudo consultar el estado. La preparación y su clave se conservan."); return false }
    const candidates = this.runId ? this.workspace.runs.filter(run => run.id === this.runId) : this.workspace.runs.filter(run => !run.published && this.routeLayout(run.orderIds) === this.routeLayout([...this.selectedIds]))
    const run = candidates.length === 1 ? candidates[0] : null
    if (run && this.sameContents(run, !!this.runId)) {
      this.pendingUnknown = false; this.loadDestination(run.id); this.explicitNew = false; this.updateUrl(); this.notice("Borrador confirmado después de consultar el servidor. Todavía no está publicado."); this.render(); return true
    }
    if (run && this.runId && run.revision === this.revision) {
      this.pendingUnknown = false; this.notice("No se confirmó el cambio. Podés volver a guardar con la misma clave de generación."); this.render(); return false
    }
    if (run) { this.pendingUnknown = false; this.showConflict("El servidor tiene una preparación diferente. Se conserva tu edición para comparar."); this.render(); return false }
    this.pendingUnknown = false; this.notice("No se encontró un borrador confirmado. Podés volver a guardar con la misma clave de generación."); this.render(); return false
  }
  async command(kind) {
    if (!this.run || this.busy) return false
    this.busy = true; this.render()
    try { const result = await this.request(kind === "calculate" ? this.run.calculateUrl : this.run.optimizeUrl, "POST", { run_revision: this.revision }); if (kind === "optimize" && this.pendingOptimize) this.pendingOptimize.proposalId = String(result.proposal_id); this.notice(result.message); await this.refreshStatus(true); return true }
    catch (error) { if (kind === "optimize") this.pendingOptimize = null; this.fail(`Borrador guardado. ${error.message} Podés continuar con la revisión manual o reintentar la optimización.`); return false }
    finally { this.busy = false; this.render() }
  }
  async calculate() { if (await this.saveDraft()) await this.command("calculate") }
  async publish(confirmed = false) {
    if (!this.run || this.dirty || this.busy || this.publishing || this.conflicted || this.needsAlternativeReview || !this.reviewed) return
    this.publishing = true
    try {
    const reviewed = this.reviewed
    if (confirmed && this.dialogReview !== reviewed) { this.invalidateReview(); this.render(); return }
    if (!await this.refreshStatus(true) || this.mode !== "review" || !this.reviewIsCurrent() || this.reviewed !== reviewed) { this.invalidateReview(); this.render(); return }
    const proposal = this.run.proposal
    if (this.choice === "proposed" && (!proposal?.current || !proposal.result?.proposed?.feasible)) { this.invalidateReview(); this.render(); return }
    if (!confirmed) {
      const driver = this.workspace.drivers.find(row => row.id === this.driverId)
      const fullDate = new Date(`${this.workspace.date}T12:00:00Z`).toLocaleDateString("es-AR", { weekday: "long", day: "numeric", month: "long", year: "numeric", timeZone: "UTC" })
      this.publishDialogTarget.querySelector("[data-publish-identification]").textContent = `${this.run.name} · ${fullDate} · ${this.settings.departure} · ${driver?.name || "Sin repartidor"}`
      this.publishDialogTarget.querySelector("[data-publish-details]").textContent = `${plural(this.groups().length, "parada")} en el ${this.choice === "proposed" ? "orden propuesto" : "orden actual"}. Origen: ${this.settings.origin === "open" ? "primer cliente" : "depósito"}${this.settings.returnToDepot ? "; con regreso" : "; sin regreso"}.`
      this.dialogReview = reviewed
      this.openDialog(this.publishDialogTarget)
      return
    }
    this.busy = true; this.render()
    try {
      const body = { run_revision: reviewed.revision, review_key: reviewed.reviewKey }
      if (reviewed.choice === "proposed") { body.proposal_id = reviewed.proposalId; body.proposal_fingerprint = reviewed.proposalFingerprint; body.visit_ids = reviewed.stopIds }
      const result = await this.request(this.run.publishUrl, "POST", body)
      if (!result.follow_up_url) throw new Error("La publicación sigue pendiente. Revisá el estado en Rutas del día.")
      const publishedSnapshot = this.run
      await this.refreshStatus(true, true)
      this.loadDestination(null); this.explicitNew = false; this.baseline = this.serialize()
      this.publishedUrl = result.follow_up_url; this.publishedSnapshot = publishedSnapshot; this.mode = "success"; this.picker = false
      this.followLinkTarget.href = this.publishedUrl
      this.notice("Ruta publicada. El repartidor la recibirá al sincronizar.")
      if (this.freeOrders.length || this.workspace.runs.some(run => !run.published)) this.noticeTarget.innerHTML += ` <a class="text-action" href="${esc(this.publishedUrl)}">Ver seguimiento →</a>`
      this.updateUrl()
    } catch (error) { this.fail(error.message); await this.refreshStatus(true) }
    finally { this.busy = false; this.render() }
    } finally { this.publishing = false }
  }
  confirmPublish() { this.publishDialogTarget.close(); this.publish(true) }

  async request(url, method, data) {
    let response
    try { response = await fetch(url, { method, credentials: "same-origin", redirect: "error", headers: { Accept: "application/json", "Content-Type": "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }, body: JSON.stringify(data), signal: AbortSignal.timeout(20000) }) }
    catch { const error = new Error("Sin conexión con el servidor. Se conserva la preparación."); error.unknownOutcome = true; throw error }
    if (!response.headers.get("content-type")?.includes("application/json")) { const error = new Error("No pudimos confirmar la respuesta del servidor. Se conserva la preparación."); error.unknownOutcome = true; throw error }
    let result
    try { result = await response.json() } catch { const error = new Error("No pudimos leer la respuesta del servidor. Se conserva la preparación."); error.unknownOutcome = true; throw error }
    if (!response.ok) throw new Error(result.error || "No se pudo guardar; actualizá y revisá la preparación.")
    return result
  }

  scheduleRefresh() { clearTimeout(this.refreshTimer); this.refreshTimer = setTimeout(() => this.refreshStatus(), 300) }
  async refreshStatus(force = false, afterSave = false, expectedClosedRunId = null) {
    if (!this.connected) return false
    if (this.savingDraft && !afterSave) return false
    if ((this.pendingSaved || this.pendingUnknown) && !afterSave) return false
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
        if (this.publishDialogTarget.open && this.reviewed && !this.reviewIsCurrent()) {
          this.invalidateReview()
          this.notice("La ruta cambió en otra sesión. Revisá la hora, las paradas y el orden antes de publicar.")
        }
        if (afterSave) { this.render(); return true }
        if (!afterSave) {
          const allowed = new Set(next.orders.filter(order => !order.runId || order.runId === this.runId).map(order => order.id))
          const missing = [...this.selectedIds].filter(id => !allowed.has(id))
          missing.forEach(id => this.selectedIds.delete(id))
          if (missing.length) this.notice(`${plural(missing.length, "pedido dejó", "pedidos dejaron")} de estar disponible: ${missing.map(id => `#${id}`).join(", ")}. Revisá la selección; no se volvieron a incluir.`)
          if (this.runId && (!this.run || this.run.revision !== previousRevision) && !(expectedClosedRunId === this.runId && !this.run && !missing.length)) {
            if (edited || missing.length) { this.conflicted = true; this.conflictTarget.hidden = false; this.conflictTarget.querySelector("span").textContent = "Esta vuelta cambió en otra sesión. Se conserva tu edición; revisá el estado antes de guardar." }
            else if (this.run && !this.run.published) this.loadDestination(this.runId)
            else this.loadDestination(null)
          }
          if (this.pendingSaved && this.run?.revision !== this.pendingSaved.revision) this.showConflict("El borrador cambió después de guardar. Se conserva tu preparación para comparar.")
          if (this.pendingOptimize && this.pendingOptimize.runId === this.runId && this.pendingOptimize.revision === this.revision) {
            const proposal = this.run?.proposal
            if (proposal?.status === "ready" && proposal.current && String(proposal.id) === this.pendingOptimize.proposalId) {
              this.pendingOptimize = null; this.mode = "review"; this.picker = false
              if (!this.choiceExplicit && proposal.result.improved && proposal.result.proposed.feasible) this.choice = "proposed"
              this.captureReview()
            } else if (proposal && this.pendingOptimize.proposalId && Number(proposal.id) > Number(this.pendingOptimize.proposalId)) {
              this.pendingOptimize = null; this.notice("La propuesta fue reemplazada. Revisá el orden manual o solicitá una nueva optimización.")
            } else if (proposal && String(proposal.id) === this.pendingOptimize.proposalId && (proposal.status === "failed" || proposal.status === "expired" || proposal.status === "discarded" || proposal.status === "ready" && !proposal.current)) {
              this.pendingOptimize = null; this.notice(proposal.error || "No hay una propuesta vigente. Podés revisar el orden manual o volver a optimizar.")
            } else if (proposal && String(proposal.id) === this.pendingOptimize.proposalId && ["queued", "processing"].includes(proposal.status)) {
              this.notice("Optimizando recorrido…")
            }
          }
          if (this.mode === "review" && this.reviewed && !this.reviewIsCurrent()) this.invalidateReview()
        }
        this.render(); return true
      } catch (error) { if (error.name !== "AbortError") this.notice("Sin actualización del estado. Se conserva tu preparación y se reintentará."); return false }
    }
    const pending = run()
    this.refreshing = pending
    try { return await pending } finally { if (this.refreshing === pending) this.refreshing = null }
  }
  async discardChanges() { if (!window.confirm("¿Descartar tu edición y cargar la versión del servidor?")) return; this.loadDestination(this.run?.published ? null : this.runId); this.conflictTarget.hidden = true; this.render() }

  hasUnsavedChanges() { return this.dirty || !!this.pendingSaved || !!this.pendingUnknown || !!this.locating || this.quickController?.hasUnsavedChanges() }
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
    try { const destination = this.runId ? `run:${this.runId}` : `new:${this.generationKey}`; const key = `${this.storageBase()}:${destination}`; sessionStorage.setItem(key, JSON.stringify({ runId: this.runId, revision: this.revision, ids: [...this.selectedIds], driverId: this.driverId, frequency: this.frequency, frequencyExplicit: this.frequencyExplicit, settings: this.settings, baseline: this.baseline, generationKey: this.generationKey, pendingSaved: this.pendingSaved, pendingUnknown: this.pendingUnknown, explicitNew: this.explicitNew, filters: this.filterState, scroll: this.editorScrollTarget.scrollTop, mobileMap: this.stageTarget.dataset.mobileMap === "true", picker: this.picker })); sessionStorage.setItem(`${this.storageBase()}:last`, key) } catch { /* Storage is optional. */ }
  }
  restoreView(previous = null) {
    try {
      const key = sessionStorage.getItem(`${this.storageBase()}:last`)
      if (!key?.startsWith(`${this.storageBase()}:`)) return
      const saved = previous || JSON.parse(sessionStorage.getItem(key))
      // A deep link is an explicit request. Keep the previous edit in storage for later recovery.
      if (!previous && new URLSearchParams(location.search).has("order_ids[]")) {
        this.deferredSavedView = saved
        sessionStorage.setItem(`${this.storageBase()}:deferred`, JSON.stringify(saved))
        this.notice("Se aplicó la selección del enlace. Podés recuperar la preparación anterior si era otra vuelta.")
        this.noticeTarget.insertAdjacentHTML("beforeend", ' <button type="button" class="text-action" data-action="daily-planning#restorePreviousView">Recuperar preparación anterior</button>')
        return
      }
      if (!saved || !previous && (this.element.dataset.requestedRun && saved.runId !== this.element.dataset.requestedRun || this.element.dataset.explicitNew === "true" && saved.runId)) return
      const requestedDriver = new URLSearchParams(location.search).get("driver_id")
      if (!previous && !this.element.dataset.requestedRun && requestedDriver && saved.driverId !== requestedDriver) return
      const run = this.workspace.runs.find(run => run.id === saved.runId && !run.published)
      if (saved.runId && (!run || run.revision !== saved.revision)) { this.notice("La vuelta guardada en este navegador cambió. Se cargó la versión actual; revisá la selección."); return }
      const allowed = new Set(this.workspace.orders.filter(order => !order.runId || order.runId === saved.runId || order.runId === saved.pendingSaved?.runId).map(order => order.id))
      this.runId = saved.runId; this.revision = saved.revision; this.confirmedIds = new Set(run?.orderIds || []); this.selectedIds = new Set(saved.ids.filter(id => allowed.has(id))); this.driverId = this.workspace.drivers.some(driver => driver.id === saved.driverId) ? saved.driverId : ""; this.frequency = saved.frequency || (run?.weekly ? "weekly" : "once"); this.frequencyExplicit = !!saved.frequencyExplicit; this.settings = saved.settings; this.baseline = run ? this.serverBaseline(run) : saved.baseline; this.generationKey = saved.generationKey; this.pendingSaved = saved.pendingSaved || null; this.pendingUnknown = !!saved.pendingUnknown; this.explicitNew = saved.explicitNew; this.picker = saved.picker
      this.filterState = saved.filters || this.filterState
      this.searchTarget.value = this.filterState.query; this.cityFilterTarget.value = this.filterState.city || ""; this.linkFilterTarget.value = this.filterState.link; this.timeFilterTarget.value = this.filterState.time; this.unlocatedTarget.checked = this.filterState.unlocated
      requestAnimationFrame(() => { this.editorScrollTarget.scrollTop = saved.scroll || 0; if (saved.mobileMap) this.showMap() })
      if (saved.ids.some(id => !allowed.has(id))) this.notice("Algunos pedidos ya no están disponibles. Se conservaron solo los válidos; revisá la preparación.")
      if (!previous && sessionStorage.getItem(`${this.storageBase()}:deferred`)) {
        this.notice("Hay una preparación anterior guardada en esta pestaña.")
        this.noticeTarget.insertAdjacentHTML("beforeend", ' <button type="button" class="text-action" data-action="daily-planning#restorePreviousView">Recuperar preparación anterior</button>')
      }
    } catch { /* Ignore invalid or unavailable browser storage. */ }
  }
  restorePreviousView() {
    const previous = this.deferredSavedView || JSON.parse(sessionStorage.getItem(`${this.storageBase()}:deferred`) || "null")
    if (!previous || !this.confirmDiscard()) return
    this.deferredSavedView = null; sessionStorage.removeItem(`${this.storageBase()}:deferred`)
    this.restoreView(previous); this.updateUrl(); this.render()
  }
  notice(message) { this.noticeTarget.textContent = message; this.noticeTarget.hidden = !message }
  fail(message) { this.actionErrorTarget.textContent = message }

  async initMap() {
    try {
      this.routeMap = await createRouteMap(this.mapTarget, { tilesUrl: this.tilesValue, tileError: () => { this.mapStatusTarget.textContent = "Teselas no disponibles. Podés seguir preparando y revisando la ruta." } })
      if (!this.connected) { this.routeMap?.destroy(); return }
      if (!this.routeMap) return
      this.L = this.routeMap.L; this.map = this.routeMap.map; this.map.zoomControl.setPosition("bottomleft")
      this.mapLayer = this.L.layerGroup().addTo(this.map)
      this.mapResize = new ResizeObserver(() => {
        if (!this.mapTarget.clientWidth || !this.mapTarget.clientHeight) return
        cancelAnimationFrame(this.resizeFrame)
        this.resizeFrame = requestAnimationFrame(() => {
          if (!this.connected) return
          this.map.invalidateSize({ pan: false })
          this.fitMap()
        })
      })
      this.mapResize.observe(this.mapTarget)
      this.map.on("click", event => {
        if (this.locating) { this.setLocationPoint(event.latlng.lat, event.latlng.lng); return }
        if (!this.areaMode) return
        if (!this.areaStart) { this.areaStart = event.latlng; this.renderMapHelp(); return }
        const bounds = this.L.latLngBounds(this.areaStart, event.latlng)
        const ids = this.visibleOrders().filter(order => validPoint(order.latitude, order.longitude) && bounds.contains([order.latitude, order.longitude])).map(order => order.id)
        const previous = this.selectedIds.size
        ids.forEach(id => this.selectedIds.add(id))
        this.cancelArea(); this.changed()
        this.notice(`${plural(this.selectedIds.size - previous, "cliente agregado", "clientes agregados")} a la selección.`)
      })
      this.map.on("mousemove", event => {
        if (!this.areaMode || !this.areaStart) return
        const bounds = this.L.latLngBounds(this.areaStart, event.latlng)
        if (!this.areaRectangle) this.areaRectangle = this.L.rectangle(bounds, { color: "#285eda", weight: 2, dashArray: "5 5", fillOpacity: .12, interactive: false }).addTo(this.map)
        else this.areaRectangle.setBounds(bounds)
      })
      this.mapStatusTarget.textContent = ""; this.renderMap(); this.fitMap()
    } catch { if (this.connected) this.mapStatusTarget.textContent = "Mapa no disponible. La lista y la revisión siguen funcionando. Podés confirmar el punto por coordenadas." }
  }
  renderMap() {
    this.renderMapHelp()
    const issues = this.groups().filter(orders => orders[0].issue)
    this.mapIssuesTarget.hidden = !issues.length || !!this.locating
    this.mapIssuesTarget.innerHTML = issues.map(orders => `<div><span><strong>${esc(orders[0].name)}</strong><small>${esc(orders[0].issueKind === "history" ? "La dirección del pedido difiere de la actual." : orders[0].issueKind === "coverage" ? "Punto fuera de cobertura vial." : "Falta marcar el punto para calcular el recorrido.")}</small></span><button type="button" class="btn btn-white" data-id="${orders[0].id}" data-action="daily-planning#locate">${orders[0].issueKind === "missing" ? "Ubicar" : "Revisar"}</button></div>`).join("")
    if (!this.mapLayer) return
    const focusedTitle = this.mapTarget.contains(document.activeElement) ? document.activeElement.title : null
    this.mapLayer.clearLayers(); this.mapPoints = []
    if (this.workspace.depot && (this.mode === "success" ? this.publishedSnapshot?.origin : this.settings.origin) === "company") { const point = [this.workspace.depot.latitude, this.workspace.depot.longitude]; this.L.marker(point, { icon: this.referencePin("depot"), title: "Depósito", interactive: false }).bindTooltip("Depósito").addTo(this.mapLayer); this.mapPoints.push(point) }
    const groups = this.picker ? (() => { const byPoint = new Map(); this.visibleOrders().filter(order => validPoint(order.latitude, order.longitude)).forEach(order => { const key = `${order.latitude},${order.longitude}`; if (!byPoint.has(key)) byPoint.set(key, []); byPoint.get(key).push(order) }); return [...byPoint.values()] })() : this.mode === "success" && this.publishedSnapshot ? this.groups(this.publishedSnapshot.orderIds.map(id => this.orderIndex.get(id)).filter(Boolean)) : this.groups()
    groups.forEach((orders, index) => {
      const order = orders[0]
      if (!validPoint(order.latitude, order.longitude)) return
      const selected = orders.filter(row => this.selectedIds.has(row.id)).length
      const pinKind = this.picker ? selected === orders.length ? "picked" : "available" : "numbered"
      const marker = this.L.marker([order.latitude, order.longitude], { icon: this.referencePin(pinKind, index + 1, order.kind), title: this.picker ? `${plural(orders.length, "pedido")} · ${order.name}` : `${index + 1}. ${order.name}`, riseOnHover: true, zIndexOffset: selected ? 150 : 0 }).addTo(this.mapLayer)
      const tooltip = document.createElement("span"); tooltip.textContent = order.name; marker.bindTooltip(tooltip)
      marker.on("click", () => { if (this.locating || this.busy || this.areaMode) return; if (this.picker) { orders.forEach(row => { if (selected === orders.length) this.selectedIds.delete(row.id); else this.selectedIds.add(row.id) }); this.changed(); const row = [...this.availableOrdersTarget.children].find(row => row.dataset.orderId === order.id); row?.scrollIntoView({ block: "nearest" }); row?.querySelector("input")?.focus({ preventScroll: true }) } else this.focusStopFromMap(order.key, marker) })
      this.mapPoints.push([order.latitude, order.longitude])
      if (focusedTitle && marker.options.title === focusedTitle) marker.getElement()?.focus({ preventScroll: true })
    })
    const metrics = this.visibleMetrics()
    if (!this.dirty && validLineGeometry(metrics?.geometry)) this.L.geoJSON(metrics.geometry, { style: { color: "#3B82F6", weight: 5, opacity: .85 } }).addTo(this.mapLayer)
    if (this.locating && this.locationPoint) this.locationMarker = this.L.marker([this.locationPoint.latitude, this.locationPoint.longitude], { icon: numberedIcon(this.L, "?", "planning-location-pin"), title: "Punto propuesto sin confirmar" }).addTo(this.mapLayer)
  }
  referencePin(kind, label = "", operationKind = "delivery") {
    const symbols = { depot: "ic-Store", picked: "i-check", available: operationKind === "visit" ? "ic-Store" : "ic-Package" }
    const contents = kind === "numbered" ? String(label) : `<svg class="ic" width="${kind === "picked" ? 18 : 16}" height="${kind === "picked" ? 18 : 16}" viewBox="0 0 24 24" aria-hidden="true"><use href="#${symbols[kind]}"></use></svg>`
    return this.L.divIcon({ className: "realPin", iconSize: [34, 42], iconAnchor: [17, 38], tooltipAnchor: [0, -31], html: `<div class="markerBall ${kind}"><span>${contents}</span></div>` })
  }
  focusStopFromMap(key, marker) {
    if (this.stageTarget.dataset.mobileMap === "true") this.showEditor()
    const row = [...this.stopsTarget.children].find(stop => stop.dataset.stopKey === key)
    if (!row) return
    clearTimeout(this.mapFocusTimer)
    this.stopsTarget.querySelector(".map-focused")?.classList.remove("map-focused")
    row.scrollIntoView({ block: "nearest" })
    const pane = this.editorScrollTarget.getBoundingClientRect(), item = row.getBoundingClientRect()
    if (item.bottom > pane.bottom - 1) this.editorScrollTarget.scrollTop += Math.ceil(item.bottom - pane.bottom + 1)
    else if (item.top < pane.top + 1) this.editorScrollTarget.scrollTop -= Math.ceil(pane.top - item.top + 1)
    row.classList.add("map-focused")
    this.mapFocusTimer = setTimeout(() => row.classList.remove("map-focused"), 1700)
    marker.openTooltip()
  }
  renderMapHelp() {
    if (!this.picker && this.areaMode) this.cancelArea()
    const area = this.mapPaneTarget.querySelector(".planning-map-area"), help = this.mapPaneTarget.querySelector(".planning-area-help")
    area.hidden = !this.picker || !!this.locating
    area.querySelector("span").textContent = this.areaMode ? "Cancelar zona" : "Seleccionar zona"
    help.hidden = !this.areaMode
    help.querySelector("span").textContent = this.areaStart ? "Marcá la esquina opuesta" : "Tocá una esquina de la zona"
    this.mapSelectionTarget.hidden = !this.picker || this.areaMode
    const pending = this.visibleOrders().filter(order => !validPoint(order.latitude, order.longitude)).length
    this.mapSelectionTarget.querySelector("[data-pending-count]").textContent = pending ? `${pending} sin punto` : ""
    this.mapPaneTarget.querySelector("[data-back-label]").textContent = this.picker ? `${this.selectedIds.size} elegidos · Volver a la lista` : "Volver a la ruta"
    this.mapTarget.classList.toggle("planning-map-cross", this.areaMode)
  }
  toggleArea() { if (this.areaMode) this.cancelArea(); else { this.areaMode = true; this.renderMapHelp() } }
  cancelArea() { this.areaStart = null; this.areaMode = false; this.areaRectangle?.remove(); this.areaRectangle = null; this.renderMapHelp() }
  fitMap() { if (this.map && this.mapPoints?.length) this.map.fitBounds(this.mapPoints, { paddingTopLeft: [54, 86], paddingBottomRight: [48, 84], maxZoom: this.mapPoints.length === 1 ? 13 : 16, animate: false }) }
  showMap() { this.mapOpener = document.activeElement; this.stageTarget.dataset.mobileMap = "true"; requestAnimationFrame(() => { this.map?.invalidateSize({ pan: false }); this.fitMap(); this.mapPaneTarget.querySelector(".planning-mobile-back").focus({ preventScroll: true }) }); this.saveView() }
  showEditor() { this.stageTarget.dataset.mobileMap = "false"; this.mapOpener?.isConnected && this.mapOpener.focus({ preventScroll: true }); this.saveView() }
  toggleMobileMap() { this.stageTarget.dataset.mobileMap === "true" ? this.showEditor() : this.showMap() }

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
    clearTimeout(this.customerTimer); this.customerRequest?.abort(); this.customerEpoch = (this.customerEpoch || 0) + 1; this.customerLoading = false
    const epoch = this.customerEpoch
    this.customerTimer = setTimeout(() => this.loadEmptyCustomers(1, epoch), 200)
  }
  moreCustomers() { this.loadEmptyCustomers(this.emptyCustomerNext, this.customerEpoch) }
  async loadEmptyCustomers(page, epoch) {
    if (!page || this.customerLoading) return
    const query = this.customerSearchTarget.value
    this.customerRequest = new AbortController(); this.customerLoading = true
    try {
      const response = await fetch(`/admin/planificar-rutas/clientes?${new URLSearchParams({ picker: "1", q: query, page })}`, { credentials: "same-origin", signal: this.customerRequest.signal })
      if (!response.ok) throw new Error()
      const data = await response.json()
      if (!this.connected || epoch !== this.customerEpoch || this.customerSearchTarget.value !== query) return
      if (page === 1) this.customerResultsTarget.replaceChildren()
      const button = this.customerResultsTarget.querySelector("[data-more-customers]"); button?.remove()
      this.customerResultsTarget.insertAdjacentHTML("beforeend", data.customers.map(row => `<button type="button" class="planning-customer-choice" data-customer-id="${row.id}" data-customer-name="${esc(row.name)}" data-customer-address="${esc(row.address)}" data-customer-city="${esc(row.city)}" data-customer-located="${row.located}" data-customer-preferred-time="${esc(row.usual_preferred_time)}" data-customer-window-start="${esc(row.usual_window_start)}" data-customer-window-end="${esc(row.usual_window_end)}" data-action="daily-planning#openCustomerStop"><strong>${esc(row.name)}</strong><small>${esc(row.address)}, ${esc(row.city)}</small></button>`).join(""))
      this.emptyCustomerNext = data.next_page
      if (data.next_page) this.customerResultsTarget.insertAdjacentHTML("beforeend", '<button type="button" class="text-action" data-more-customers data-action="daily-planning#moreCustomers">Ver más clientes</button>')
      if (!data.total) this.customerResultsTarget.textContent = "No encontramos clientes activos con esa búsqueda. Podés crear uno."
    } catch (error) { if (error.name !== "AbortError" && epoch === this.customerEpoch) this.customerResultsTarget.textContent = "No pudimos buscar clientes. Reintentá o creá uno nuevo." }
    finally { this.customerLoading = false }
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
