import { Controller } from "@hotwired/stimulus"
import { OfflineStore, unresolved } from "offline/store"
import { SyncEngine } from "offline/sync"
import { DriverRouteMap } from "driver_route_map"

export default class extends Controller {
  static targets = ["screen", "nav", "content", "delivery", "emptyList", "map", "mapMessage", "routeData", "fullMap", "nextMap", "pendingMap", "allMap", "nextSummary", "nextSummaryTitle", "nextSummaryBody", "pauseStatus", "pauseLabel", "recordButton", "connection", "notice", "noticeTitle", "noticeBody", "toast", "visitDialog", "saveButton", "syncStatus", "queue", "queueRows", "downloadedRoutes", "planUpdate", "runEventStatus", "startRoute", "finishRoute"]
  static values = { tilesUrl: String, invalidVisit: Number, account: String, runId: String, runProof: String, workRevision: String, paused: Boolean, initialTab: String,
    initialFilter: String, initialSearch: String, initialScroll: Number, mapView: Object, selectedStop: String, restored: Boolean }

  connect() {
    this.connected = true
    const routeData = JSON.parse(this.routeDataTarget.textContent)
    this.stops = routeData.stops || []
    this.routeGeometry = routeData.geometry
    this.workerChanged = () => this.checkWorker()
    navigator.serviceWorker?.addEventListener("controllerchange", this.workerChanged)
    this.filterName = this.hasInitialFilterValue ? this.initialFilterValue : "pending"
    this.query = this.hasInitialSearchValue ? this.initialSearchValue : ""
    this.element.querySelectorAll("[data-filter]").forEach(button => {
      button.classList.toggle("active", button.dataset.filter === this.filterName)
      button.setAttribute("aria-pressed", String(button.dataset.filter === this.filterName))
    })
    const searchInput = this.element.querySelector(".route-stops input[type=search]")
    if (searchInput) searchInput.value = this.query
    this.paused = this.pausedValue
    this.renderPause()
    this.filterDeliveries()
    this.visitDialogTargets.forEach(dialog => {
      const select = dialog.querySelector('[name="visit[status]"]')
      if (select) this.resultChanged({ target: select })
    })
    this.store = new OfflineStore()
    this.prepareOffline()
    this.connection()
    this.initMap()
    if (this.initialTabValue) this.tab({ currentTarget: { dataset: { tab: this.initialTabValue } } })
    if (this.hasInitialScrollValue) this.contentTarget.scrollTop = this.initialScrollValue
    if (this.invalidVisitValue) this.showVisit(this.invalidVisitValue)
    if ("serviceWorker" in navigator && window.isSecureContext) {
      navigator.serviceWorker.register("/repartidor/service-worker.js", { scope: "/repartidor" }).then(() => navigator.serviceWorker.ready).then(() => this.checkWorker())
        .catch(() => this.toast("No se pudo activar el acceso sin conexión. Podés seguir usando la app."))
    }
  }

  disconnect() {
    this.connected = false
    navigator.serviceWorker?.removeEventListener("controllerchange", this.workerChanged)
    clearTimeout(this.toastTimer)
    clearTimeout(this.syncTimer)
    this.channel?.close()
    this.store?.db?.close()
    this.routeMap?.disconnect()
  }

  async chooseRun(event) {
    event.preventDefault()
    const packages = await this.store.packages(this.accountValue)
    const pack = packages.find(pack => String(pack.id) === event.target.value)
    if (pack) {
      if (this.element.querySelector("[data-work-dirty]") && !window.confirm("Hay una visita sin guardar. ¿Descartar ese borrador y cambiar de ruta? Los registros guardados se conservan.")) return
      await this.replaceWork(pack)
    }
    else this.toast("Descargá esta ruta con conexión antes de abrirla")
  }

  tab(event) {
    const tab = event.currentTarget.dataset.tab
    this.screenTargets.forEach(screen => { screen.hidden = screen.id !== `screen-${tab === "deliveries" ? "route" : tab}` })
    this.navTargets.forEach(button => {
      button.classList.toggle("active", button.dataset.tab === tab)
      button.setAttribute("aria-current", button.dataset.tab === tab ? "page" : "false")
    })
    this.contentTarget.scrollTop = 0
    if (tab === "route" || tab === "deliveries") {
      this.routeMap?.shared?.map.invalidateSize()
      if (tab === "deliveries") this.element.querySelector("#driver-stops")?.scrollIntoView({ block: "start" })
    }
  }

  filter(event) {
    this.filterName = event.currentTarget.dataset.filter
    this.element.querySelectorAll("[data-filter]").forEach(button => {
      button.classList.toggle("active", button.dataset.filter === this.filterName)
      button.setAttribute("aria-pressed", String(button.dataset.filter === this.filterName))
    })
    this.filterDeliveries()
  }

  search(event) { this.query = event.target.value.trim().toLocaleLowerCase("es-AR"); this.filterDeliveries() }

  filterDeliveries() {
    let visible = 0
    this.deliveryTargets.forEach(delivery => {
      const status = delivery.dataset.status, outcome = delivery.dataset.outcome
      const matches = this.filterName === "all" || this.filterName === "pending" && status === "pending" ||
        this.filterName === "completed" && status === "completed" ||
        this.filterName === "problems" && (delivery.dataset.localState === "conflict" || delivery.dataset.localState === "invalid" ||
          status !== "pending" && (status !== "completed" || outcome === "partial" || outcome === "attention"))
      delivery.hidden = !matches || !delivery.dataset.search.includes(this.query)
      if (!delivery.hidden) visible++
    })
    if (this.hasEmptyListTarget) this.emptyListTarget.hidden = visible !== 0
  }

  showVisit(id) {
    const dialog = this.visitDialogTargets.find(dialog => dialog.id === `visit-${id}`)
    if (dialog && !dialog.open) dialog.showModal()
  }

  openVisit(event) { const id = event.currentTarget.dataset.visitId; this.selectStop(id, true); this.showVisit(id) }
  openNextVisit() { const next = this.deliveryTargets.find(card => card.dataset.status === "pending"); if (next) this.showVisit(next.dataset.visitId) }
  closeDialog(event) { const dialog = event.currentTarget.closest("dialog"); dialog.close(); dialog.classList.remove("v4-report-open"); this.applyWorkUpdates() }

  resultChanged(event) {
    const form = event.target.form
    const completed = event.target.value === "completed"
    const quantities = form.querySelector("[data-quantities]")
    quantities.hidden = !completed
    quantities.querySelectorAll("input").forEach(input => { input.disabled = !completed })
    form.querySelector("textarea").required = !completed
    this.application.getControllerForElementAndIdentifier(form, "delivery-proof")?.resultChanged(event.target.value)
  }

  async submitVisit(event) {
    event.preventDefault()
    if (!this.routeStarted) { this.notice("Iniciá el recorrido", "Registrá el inicio antes de guardar visitas. No se requiere GPS."); return }
    if (this.routeFinished) { this.notice("Jornada cerrada", "El cierre ya está guardado. Revisá los registros del dispositivo antes de continuar."); return }
    if (this.paused) { this.notice("Jornada en pausa", "Reanudá la jornada para registrar una visita."); return }
    const form = event.target
    const button = form.querySelector("[type=submit]")
    button.disabled = true
    try {
      await this.ready
      // Keep the authorization paired with the plan displayed in this form,
      // even when another tab or a background download replaces stored work.
      const visit = JSON.parse(form.dataset.workSnapshot || "null")
      if (!visit?.proof || String(visit.id) !== form.dataset.visitId) throw new Error("Actualizá la pantalla con conexión antes de registrar esta visita. No se guardó la visita.")
      const status = form.querySelector("select").value
      const items = visit.items.map(item => {
        if (status !== "completed") return { id: item.id, delivered_quantity: "0" }
        const input = form.querySelector(`#quantity-${item.id}`)
        if (!input || input.value.trim() === "") throw new Error("Registrá la cantidad entregada de cada producto, incluso cero. Si falta un campo, actualizá la pantalla con conexión.")
        return { id: item.id, delivered_quantity: input.value }
      })
      const proofController = this.application.getControllerForElementAndIdentifier(form, "delivery-proof")
      const receipt = proofController ? await proofController.build(status, items, visit.items) : {}
      const operation = { ...receipt, operation_id: crypto.randomUUID(), visit_id: visit.id, status,
        notes: form.querySelector("textarea").value, recorded_at: new Date().toISOString(), proof: visit.proof,
        snapshot: { customer_name: visit.customer_name, customer_address: visit.customer_address, items: visit.items },
        items }
      const saved = await this.store.enqueue(this.accountValue, operation)
      if (!saved) throw new Error("Esta visita ya tiene un registro local. Revisá los registros de este dispositivo.")
      form.closest("dialog").close()
      await this.updateSyncStatus()
      this.toast("Visita guardada en este dispositivo. Se sincronizará cuando haya conexión")
      this.syncNow()
    } catch (error) { this.notice("No se guardó la visita", error.message) }
    finally { button.disabled = this.paused || !this.routeStarted || this.routeFinished || this.routeEventConflict }
  }

  pause() {
    this.paused = !this.paused
    this.renderPause()
    this.toast(this.paused ? "Jornada pausada en este dispositivo" : "Jornada reanudada")
  }

  async startRoute() { await this.recordRunEvent("start") }

  async finishRoute() {
    try {
      await this.ready
      if (!this.routeStarted || this.routeFinished) { this.notice("No se guardó el cierre", "Iniciá el recorrido primero o revisá el cierre ya guardado."); return }
      const rows = await this.store.operations(this.accountValue)
      const localVisits = rows.filter(row => !["workflow", "visit_checkpoint", "run_event"].includes(row.operation_type) && ["pending", "syncing", "conflict", "invalid"].includes(row.state)).length
      const pending = this.deliveryTargets.filter(card => card.dataset.serverStatus === "pending").length
      if (!window.confirm(`Quedan ${pending} paradas sin resultado confirmado en servidor y ${localVisits} registros locales por revisar. ¿Declarar finalizada tu jornada? No se marcarán como fallidas.`)) return
      await this.recordRunEvent("finish")
    } catch (error) { this.notice("No se guardó el cierre", error.message) }
  }

  async recordRunEvent(checkpoint) {
    try {
      await this.ready
      if (!this.runProofValue || this.runIdValue === "empty") throw new Error("Descargá una hoja vigente antes de registrar el evento.")
      if (checkpoint === "start" && (this.routeStarted || this.routeFinished || this.routeEventConflict)) throw new Error("El inicio ya está registrado o requiere revisión.")
      if (checkpoint === "finish" && (!this.routeStarted || this.routeFinished || this.routeEventConflict)) throw new Error("El recorrido debe estar iniciado y sin conflictos para cerrar.")
      const operation = { operation_id: crypto.randomUUID(), operation_type: "run_event", run_id: this.runIdValue,
        checkpoint, occurred_at: new Date().toISOString(), proof: this.runProofValue }
      const saved = await this.store.enqueue(this.accountValue, operation)
      if (!saved) throw new Error("Este evento ya está guardado en el dispositivo.")
      this.runEventStatusTarget.textContent = checkpoint === "start" ? "Inicio guardado en este dispositivo; esperando sincronización." : "Cierre guardado en este dispositivo; esperando sincronización."
      if (checkpoint === "start") this.startRouteTarget.disabled = true
      else this.finishRouteTarget.disabled = true
      await this.updateSyncStatus()
      this.syncNow()
    } catch (error) { this.notice("No se guardó el evento", error.message) }
  }

  renderPause() {
    this.pauseStatusTarget.textContent = this.paused ? "PAUSA LOCAL" : "ACTIVO LOCAL"
    this.pauseStatusTarget.classList.toggle("paused", this.paused)
    this.pauseStatusTarget.setAttribute("aria-pressed", String(this.paused))
    this.pauseLabelTarget.textContent = this.paused ? "Reanudar jornada" : "Pausar jornada"
    this.recordButtonTargets.forEach(button => { button.disabled = this.paused || !this.routeStarted || this.routeFinished || this.routeEventConflict })
    this.saveButtonTargets.forEach(button => { button.disabled = this.paused || !this.routeStarted || this.routeFinished || this.routeEventConflict })
  }

  connection() {
    this.connectionTarget.classList.toggle("visible", !navigator.onLine)
    this.saveButtonTargets.forEach(button => { button.disabled = this.paused || !this.routeStarted || this.routeFinished || this.routeEventConflict })
    if (this.engine && navigator.onLine) this.syncNow()
  }

  async checkWorker() {
    const worker = navigator.serviceWorker?.controller
    if (!worker) return
    this.workerReady = await new Promise(resolve => {
      const channel = new MessageChannel()
      const timer = setTimeout(() => { channel.port1.close(); resolve(false) }, 5000)
      channel.port1.onmessage = event => { clearTimeout(timer); channel.port1.close(); resolve(event.data.prepared === true) }
      worker.postMessage({ type: "OFFLINE_STATUS" }, [channel.port2])
    })
    await this.updateSyncStatus()
  }

  prepareOffline() {
    this.ready = this.initializeOffline().catch(error => {
      this.syncStatusTarget.textContent = `No se preparó el dispositivo: ${error.message}`
      throw error
    })
    this.ready.catch(() => {})
  }

  async initializeOffline() {
    await this.store.open()
    const active = await this.store.active()
    const verifiedPage = !this.restoredValue && document.querySelector('meta[name="offline-account"]')?.content === this.accountValue
    if (active !== this.accountValue) {
      if (verifiedPage) await this.store.activate(this.accountValue)
      else { this.lockAccount(); return }
    }
    if ("BroadcastChannel" in window) {
      this.channel = new BroadcastChannel("repartos-account")
      this.channel.onmessage = event => { if (event.data !== this.accountValue) this.lockAccount() }
    }
    this.engine = new SyncEngine({ store: this.store, account: this.accountValue, changed: () => this.updateSyncStatus() })
    await this.updateSyncStatus()
    navigator.storage?.persist?.().catch(() => {})
    this.syncNow()
  }

  lockAccount(message = "La cuenta está bloqueada o cambió. Volvé a iniciar sesión para recuperar sus registros.") {
    document.dispatchEvent(new CustomEvent("repartos:stop-location"))
    clearTimeout(this.syncTimer)
    this.locked = true
    this.element.replaceChildren()
    const text = document.createElement("p")
    text.textContent = message
    const link = document.createElement("a")
    link.href = "/session/new"
    link.textContent = "Iniciar sesión"
    this.element.append(text, link)
  }

  async resume() {
    if (document.visibilityState === "hidden" || this.locked || !this.engine) return
    if (await this.store.active() !== this.accountValue) { this.lockAccount(); return }
    this.syncNow()
  }

  async syncNow(event) {
    if (!this.engine || this.locked || this.syncing) return
    this.syncing = true
    clearTimeout(this.syncTimer)
    try {
      await this.updateSyncStatus()
      const result = await this.engine.run(event?.type === "click")
      if (this.locked) return
      if (result.locked) { this.lockAccount(result.message); return }
      this.networkError = result.ok ? null : result.message
      if (result.ok) await this.applyWorkUpdates()
      await this.updateSyncStatus()
    } finally {
      this.syncing = false
      await this.updateSyncStatus()
      if (!this.locked && this.connected) this.syncTimer = setTimeout(() => this.syncNow(), 15000)
    }
  }

  markDraft(event) {
    if (event.target.closest("[data-checkpoint]")) return
    const form = event.target.closest("form[data-visit-id], form[data-workflow-form]")
    if (form) form.dataset.workDirty = "true"
  }

  async discardDraftsAndUpdate() {
    if (!window.confirm("Se descartarán los campos, fotos y firmas que todavía no guardaste. Los registros guardados en este dispositivo se conservan. ¿Aplicar la ruta actualizada?")) return
    this.element.querySelectorAll("[data-work-dirty]").forEach(form => delete form.dataset.workDirty)
    this.element.querySelectorAll("dialog[open]").forEach(dialog => dialog.close())
    await this.applyWorkUpdates()
  }

  async applyWorkUpdates() {
    if (!this.connected || this.locked || !this.store || await this.store.active() !== this.accountValue) return
    const packages = await this.store.packages(this.accountValue)
    const pack = packages.find(pack => String(pack.id) === this.runIdValue) || packages[0]
    if (!pack?.revision || pack.revision === this.workRevisionValue) return
    await this.replaceWork(pack, { automatic: true })
  }

  async replaceWork(pack, { automatic = false } = {}) {
    const active = await this.store.active()
    if (!this.connected || this.locked || active !== this.accountValue) return
    if (automatic && this.element.querySelector("dialog[open], [data-work-dirty]")) {
      if (this.hasPlanUpdateTarget) this.planUpdateTarget.hidden = false
      return
    }
    const template = document.createElement("template")
    template.innerHTML = pack.html
    const root = template.content.firstElementChild
    root.dataset.repartidorPausedValue = String(this.paused)
    // A cached fragment must never reclaim a partition using the authentication
    // metadata of the older document after another tab changed accounts.
    root.dataset.repartidorRestoredValue = "true"
    root.dataset.repartidorInitialTabValue = this.navTargets.find(nav => nav.getAttribute("aria-current") === "page")?.dataset.tab || "route"
    root.dataset.repartidorInitialFilterValue = this.filterName
    root.dataset.repartidorInitialSearchValue = this.query
    root.dataset.repartidorInitialScrollValue = String(this.contentTarget.scrollTop)
    if (String(pack.id) === this.runIdValue && this.routeMap?.shared) {
      const map = this.routeMap.shared.map
      root.dataset.repartidorMapViewValue = JSON.stringify({ center: map.getCenter(), zoom: map.getZoom() })
      if (this.routeMap.selected) root.dataset.repartidorSelectedStopValue = this.routeMap.selected
    }
    history.replaceState(null, "", pack.id === "empty" ? "/repartidor" : `/repartidor?run_id=${pack.id}`)
    this.element.replaceWith(root)
  }

  async updateSyncStatus() {
    if (!this.connected || this.locked || !this.store) return
    if (await this.store.active() !== this.accountValue) { this.lockAccount(); return }
    const rows = await this.store.operations(this.accountValue)
    if (!this.connected || this.locked) return
    const waiting = rows.filter(row => ["pending", "syncing"].includes(row.state)).length
    const conflicts = rows.filter(row => ["conflict", "invalid"].includes(row.state)).length
    const packs = await this.store.packages(this.accountValue)
    this.downloadedRoutesTarget.replaceChildren(...packs.map(pack => {
      const option = document.createElement("option")
      option.value = pack.id
      option.textContent = `${pack.name || "Sin ruta hoy"} ${pack.scheduled_date || ""}`
      option.selected = String(pack.id) === this.runIdValue
      return option
    }))
    const downloaded = packs.length ? `Datos descargados ${new Date(packs.at(-1).downloaded_at).toLocaleString("es-AR")}. ` : "Datos aún sin descargar. "
    this.syncStatusTarget.textContent = `${downloaded}${waiting} pendientes · ${conflicts} requieren atención. ${this.syncing ? "Sincronizando…" : this.networkError ? "Sin confirmar conexión con el servidor." : rows.length && !waiting && !conflicts ? "Sincronizado." : ""}${this.workerReady ? " Acceso offline preparado." : ""}`
    this.syncStatusTarget.dataset.pendingCount = String(waiting)
    this.syncStatusTarget.dataset.attentionCount = String(conflicts)
    this.syncStatusTarget.dataset.syncState = this.syncing ? "syncing" : this.networkError ? "error" : "ready"
    this.syncStatusTarget.parentElement.dataset.error = String(conflicts > 0)
    this.deliveryTargets.forEach(card => {
      card.dataset.status = card.dataset.serverStatus
      card.dataset.outcome = card.dataset.serverOutcome || ""
      delete card.dataset.localState
    })
    for (const row of rows) this.overlayOperation(row)
    this.updateRunEventState(rows)
    this.filterDeliveries()
    const states = this.deliveryTargets.map(card => card.dataset.serverStatus)
    const total = states.length, pending = states.filter(status => status === "pending").length
    const counts = { total, pending, completed: states.filter(status => status === "completed").length,
      failed: states.filter(status => status !== "pending" && status !== "completed").length,
      local: rows.filter(row => !["visit_checkpoint", "workflow", "run_event"].includes(row.operation_type) && ["pending", "syncing"].includes(row.state) && this.deliveryTargets.some(card => card.dataset.visitId === String(row.visit_id))).length,
      "full-orders": this.deliveryTargets.reduce((sum, card) => sum + Number(card.dataset.serverFullOrders || 0), 0),
      "partial-orders": this.deliveryTargets.reduce((sum, card) => sum + Number(card.dataset.serverPartialOrders || 0), 0) }
    Object.entries(counts).forEach(([name, value]) => { const target = this.element.querySelector(`[data-count="${name}"]`); if (target) target.textContent = String(value) })
    const progress = total ? Math.round((total - pending) * 100 / total) : 0
    const bar = this.element.querySelector(".progress-track")
    if (bar) { bar.setAttribute("aria-valuenow", progress); bar.firstElementChild.style.width = `${progress}%` }
    const label = this.element.querySelector(".progress-meta strong")
    if (label) label.textContent = `${total - pending} de ${total} confirmadas · ${counts.local} locales sin enviar`
    this.updateMapStops()
    this.updateNextSummary()
  }

  updateRunEventState(rows) {
    if (!this.hasRunEventStatusTarget) return
    const server = this.runEventStatusTarget.closest(".run-event-actions")
    const events = rows.filter(row => row.operation_type === "run_event" && String(row.run_id) === this.runIdValue)
    const start = events.find(row => row.checkpoint === "start" && !["conflict", "invalid"].includes(row.state))
    const finish = events.find(row => row.checkpoint === "finish")
    this.routeEventConflict = events.some(row => ["conflict", "invalid"].includes(row.state))
    this.routeStarted = !!server?.dataset.runStarted || !!start
    this.routeFinished = !!server?.dataset.runFinished || !!finish
    this.startRouteTarget.disabled = this.routeStarted || this.routeFinished || this.routeEventConflict
    this.finishRouteTarget.disabled = !this.routeStarted || this.routeFinished || this.routeEventConflict
    this.saveButtonTargets.forEach(button => { button.disabled = this.paused || !this.routeStarted || this.routeFinished || this.routeEventConflict })
    this.recordButtonTargets.forEach(button => { button.disabled = this.paused || !this.routeStarted || this.routeFinished || this.routeEventConflict })
    this.visitDialogTargets.forEach(dialog => dialog.querySelectorAll('[data-controller~="visit-timing"]').forEach(form =>
      this.application.getControllerForElementAndIdentifier(form, "visit-timing")?.render()))
    if (events.length) {
      const last = events.at(-1)
      this.runEventStatusTarget.textContent = `${last.checkpoint === "start" ? "Inicio" : "Cierre"}: ${ { pending: "guardado en dispositivo", syncing: "sincronizando", synced: "confirmado por servidor", conflict: "en conflicto; revisar con administración", invalid: "rechazado; revisar con administración" }[last.state] }.`
    }
  }

  overlayOperation(row) {
    if (["visit_checkpoint", "workflow", "run_event"].includes(row.operation_type)) return
    const statusLabels = { completed: "Visita realizada", not_attended: "No atendido", closed: "Cerrado", rescheduled: "Reprogramar", rejected: "Rechazada" }
    const stateLabels = { pending: "Guardada en el dispositivo", syncing: "Sincronizando", synced: "Sincronizada", conflict: "Conflicto: requiere administración", invalid: "Error de validación: requiere revisión" }
    const card = this.deliveryTargets.find(card => card.dataset.visitId === String(row.visit_id))
    if (card) {
      card.dataset.localState = row.state
      card.dataset.status = row.status
      const orderResults = row.receipt?.result?.orders || []
      const quantities = (row.items || []).map(item => ({ delivered: Number(item.delivered_quantity),
        planned: Number(row.snapshot?.items?.find(original => String(original.id) === String(item.id))?.planned_quantity) }))
      const outcome = row.status !== "completed" ? "attention" : orderResults.length ?
        orderResults.some(order => order.fulfillment === "partial") ? "partial" : orderResults.some(order => order.fulfillment !== "full") ? "attention" : "full" :
        quantities.length === 0 ? "no_merchandise" :
        quantities.length && quantities.every(item => Number.isFinite(item.planned) && item.delivered === item.planned) ? "full" :
          quantities.some(item => item.delivered > 0) && quantities.some(item => item.delivered < item.planned) ? "partial" : "attention"
      card.dataset.outcome = outcome
      if (row.state === "synced" && row.receipt?.result?.visit_status) {
        card.dataset.serverStatus = row.receipt.result.visit_status
        card.dataset.serverOutcome = card.dataset.outcome
        card.dataset.serverFullOrders = String(orderResults.filter(order => order.fulfillment === "full" && order.status === "completed").length)
        card.dataset.serverPartialOrders = String(orderResults.filter(order => order.fulfillment === "partial").length)
      }
      const badge = card.querySelector(".delivery-state")
      badge.textContent = `${statusLabels[row.status]}${outcome === "partial" ? " · entrega parcial" : outcome === "no_merchandise" ? " · sin mercadería" : outcome === "attention" && row.status === "completed" ? " · requiere revisión" : ""} · ${stateLabels[row.state]}`
      badge.className = `delivery-state ${row.state === "synced" && row.status === "completed" && ["full", "no_merchandise"].includes(outcome) ? "state-done" : "state-issue"}`
    }
    const dialog = this.visitDialogTargets.find(dialog => dialog.id === `visit-${row.visit_id}`)
    if (dialog) {
      const form = dialog.querySelector("form[data-visit-id]")
      if (form) form.remove()
      let result = dialog.querySelector(".local-result")
      if (!result) { result = document.createElement("p"); result.className = "local-result"; dialog.append(result) }
      result.textContent = `${statusLabels[row.status]} · ${stateLabels[row.state]}. ${row.error || ""} Cantidades: ${row.items.map(item => {
        const planned = row.snapshot?.items.find(original => String(original.id) === String(item.id))
        return planned ? `${planned.description}: ${item.delivered_quantity} / ${planned.planned_quantity} ${planned.unit}` : `#${item.id}: ${item.delivered_quantity}`
      }).join("; ")}. ${row.notes || ""}`
      this.localEvidence(dialog, row)
    }
    if (row.state !== "conflict" && row.state !== "invalid") this.element.querySelectorAll(`.next-card [data-visit-id="${row.visit_id}"], .mini-stop[data-visit-id="${row.visit_id}"]`).forEach(button => {
      button.closest(".next-card, .mini-stop")?.setAttribute("hidden", "")
    })
  }

  async showQueue() {
    const rows = await this.store.operations(this.accountValue)
    this.queueRowsTarget.replaceChildren()
    for (const row of rows) {
      const block = document.createElement("div")
      block.className = "queue-row"
      const title = document.createElement("strong")
      title.textContent = `${row.operation_type === "workflow" ? "Comunicación interna" : row.operation_type === "visit_checkpoint" ? `Horario: ${row.checkpoint}` : "Visita"} ${row.visit_id ? `#${row.visit_id}` : ""} · ${ { pending: "Pendiente", syncing: "Sincronizando", synced: "Sincronizada", conflict: "Conflicto", invalid: "Error de validación" }[row.state] }`
      const details = document.createElement("pre")
      details.textContent = `${row.snapshot?.customer_name || ""}\n${row.recorded_at}\n${row.operation_id}\n${row.error || ""}\n${row.notes || ""}\n${row.items.map(item => {
        const planned = row.snapshot?.items.find(original => String(original.id) === String(item.id))
        return planned ? `${planned.description}: ${item.delivered_quantity} / ${planned.planned_quantity} ${planned.unit}` : `Producto #${item.id}: ${item.delivered_quantity}`
      }).join("\n")}`
      block.append(title, details)
      this.localEvidence(block, row)
      this.queueRowsTarget.append(block)
    }
    if (!rows.length) this.queueRowsTarget.textContent = "No hay registros locales."
    this.queueTarget.showModal()
  }

  async exportQueue() {
    const rows = await this.store.operations(this.accountValue)
    const data = await Promise.all(rows.map(async ({ proof, key, account, owner, files, ...row }) => ({ ...row, files: await Promise.all((files || []).map(async ({ blob, ...file }) => ({ ...file, data_url: await new Promise((resolve, reject) => {
      const reader = new FileReader()
      reader.onload = () => resolve(reader.result)
      reader.onerror = () => reject(reader.error)
      reader.readAsDataURL(blob)
    }) }))) })))
    const url = URL.createObjectURL(new Blob([JSON.stringify({ version: 1, account: this.accountValue, operations: data }, null, 2)], { type: "application/json" }))
    const link = document.createElement("a")
    link.href = url
    link.download = `repartos-registros-${Date.now()}.json`
    link.click()
    setTimeout(() => URL.revokeObjectURL(url), 1000)
  }

  localEvidence(container, row) {
    if (["visit_checkpoint", "workflow"].includes(row.operation_type)) return
    container.querySelectorAll(".local-evidence").forEach(node => node.remove())
    const section = document.createElement("div")
    section.className = "local-evidence"
    const info = document.createElement("p")
    info.textContent = `${row.evidence?.length || 0} archivos de evidencia. ${row.receiver_name ? `Receptor: ${row.receiver_name}. ` : ""}${row.location ? "Ubicación registrada." : "Sin ubicación registrada."}`
    section.append(info)
    if (row.state === "synced") {
      const link = document.createElement("a")
      link.href = `/comprobantes/${row.visit_id}`
      link.textContent = "Ver comprobante con conexión"
      section.append(link)
    } else if (row.files?.length) {
      const download = document.createElement("button")
      download.type = "button"
      download.className = "btn btn-secondary"
      download.textContent = "Descargar evidencias guardadas"
      download.addEventListener("click", () => {
        row.files.forEach(file => {
          const url = URL.createObjectURL(file.blob)
          const link = document.createElement("a")
          link.href = url
          link.download = `${file.kind}-${file.id}.${file.blob.type === "image/png" ? "png" : "jpg"}`
          link.click()
          setTimeout(() => URL.revokeObjectURL(url), 1000)
        })
      })
      section.append(download)
    }
    container.append(section)
  }

  async logout(event) {
    event.preventDefault()
    const rows = await this.store.operations(this.accountValue)
    const count = rows.filter(unresolved).length
    if (count && !window.confirm(`Hay ${count} registros sin sincronizar o para revisar. Se conservarán en este dispositivo y solamente se recuperarán al ingresar con esta misma cuenta. Podés cancelar para revisarlos o exportarlos. ¿Cerrar sesión conservándolos?`)) return
    document.dispatchEvent(new CustomEvent("repartos:stop-location"))
    try {
      const response = await fetch("/session", { method: "DELETE", credentials: "same-origin", headers: { "X-CSRF-Token": this.engine?.csrf || document.querySelector('meta[name="csrf-token"]')?.content || "" }, signal: AbortSignal.timeout(12000) })
      if (!response.ok) throw new Error("No se pudo cerrar la sesión. Conservá los registros y reintentá con conexión.")
      await response.text()
      await this.store.activate(null)
      location.assign("/session/new")
    } catch (error) { this.notice("Sesión todavía activa", error.message) }
  }

  notifications() { this.tab({ currentTarget: { dataset: { tab: "inbox" } } }) }

  notice(title, body) {
    this.noticeTitleTarget.textContent = title
    this.noticeBodyTarget.textContent = body
    if (!this.noticeTarget.open) this.noticeTarget.showModal()
  }

  toast(message) {
    this.toastTarget.textContent = message
    this.toastTarget.classList.add("show")
    clearTimeout(this.toastTimer)
    this.toastTimer = setTimeout(() => this.toastTarget.classList.remove("show"), 4000)
  }

  prepareInstall(event) { event.preventDefault(); this.installEvent = event }

  async install() {
    if (window.matchMedia("(display-mode: standalone)").matches || navigator.standalone) {
      this.notice("Repartos ya está instalada", "Podés abrir la app desde tu pantalla de inicio.")
    } else if (this.installEvent) {
      await this.installEvent.prompt()
      await this.installEvent.userChoice
      this.installEvent = null
    } else {
      this.notice("Instalar Repartos", "En iPhone: abrí esta página en Safari, tocá Compartir y Agregar a inicio. En Android: abrí el menú de Chrome y elegí Instalar app o Agregar a pantalla principal. La instalación requiere HTTPS o localhost.")
    }
  }

  async initMap() {
    if (!this.hasMapTarget) return
    try {
      this.routeMap = new DriverRouteMap({ element: this.mapTarget, tilesUrl: this.tilesUrlValue,
        stops: this.mapStops(), geometry: this.routeGeometry,
        onSelect: id => this.highlightStop(id), onOpen: id => this.showVisit(id),
        onTileError: () => { if (this.connected) this.mapMessageTarget.textContent = "No se cargaron las teselas. La lista y los registros siguen disponibles." } })
      await this.routeMap.connect()
      if (!this.connected) { this.routeMap.disconnect(); return }
      if (this.hasMapViewValue && this.mapViewValue.center && Number.isFinite(this.mapViewValue.zoom)) {
        const { lat, lng } = this.mapViewValue.center
        if (Number.isFinite(lat) && Number.isFinite(lng)) this.routeMap.shared?.map.setView([lat, lng], this.mapViewValue.zoom)
      }
      if (this.hasSelectedStopValue && this.stops.some(stop => String(stop.id) === this.selectedStopValue)) this.routeMap.select(this.selectedStopValue)
      if (!this.stops.some(stop => Number.isFinite(stop.latitude) && Number.isFinite(stop.longitude))) {
        this.mapMessageTarget.textContent = "Las paradas no tienen coordenadas verificadas. Consultá las direcciones en la lista."
      }
    } catch (error) {
      console.error("No se pudo inicializar el mapa del repartidor", error)
      if (this.connected) this.mapMessageTarget.textContent = "El mapa no está disponible. Podés consultar las direcciones de tus entregas."
    }
  }

  mapStops() {
    return this.stops.map(stop => {
      const card = this.deliveryTargets.find(row => row.dataset.visitId === String(stop.id))
      return card ? { ...stop, status: card.dataset.status, outcome: card.dataset.outcome, localState: card.dataset.localState } : stop
    })
  }

  updateMapStops() { this.routeMap?.update(this.mapStops()) }

  highlightStop(id) {
    this.deliveryTargets.forEach(card => card.classList.toggle("selected", card.dataset.visitId === String(id)))
    this.deliveryTargets.find(card => card.dataset.visitId === String(id))?.scrollIntoView({ block: "nearest" })
  }

  selectStop(id, center = false) { this.routeMap?.select(id, { center }); this.highlightStop(id) }

  updateNextSummary() {
    if (!this.hasNextSummaryTarget) return
    const first = this.deliveryTargets.find(card => card.dataset.status === "pending")
    const original = this.element.querySelector(".next-card")
    if (original) original.hidden = !first || original.querySelector(`[data-visit-id="${first.dataset.visitId}"]`) === null
    this.nextSummaryTarget.hidden = !!original && !original.hidden
    if (!this.nextSummaryTarget.hidden) {
      this.nextSummaryTitleTarget.textContent = first ? `Próxima parada: ${first.querySelector(".delivery-info strong")?.textContent}` : "Todas las visitas tienen un registro local o confirmado"
      this.nextSummaryBodyTarget.textContent = first ? "Podés registrar la siguiente visita. El avance se confirma en administración después de sincronizar." : "Revisá los registros sin sincronizar o con conflicto antes de cerrar la jornada."
      this.nextSummaryTarget.querySelector("button").hidden = !first
    }
  }

  fitRoute() {
    if (!this.routeMap) return
    this.fullMapTarget.classList.add("active")
    this.nextMapTarget.classList.remove("active")
    this.routeMap.fit()
  }

  nextStop() {
    if (!this.routeMap?.next()) { this.toast("La próxima parada no tiene ubicación disponible"); return }
    this.fullMapTarget.classList.remove("active")
    this.nextMapTarget.classList.add("active")
  }

  togglePendingMap() { this.routeMap?.setPendingOnly(true); this.pendingMapTarget.setAttribute("aria-pressed", "true"); this.allMapTarget.setAttribute("aria-pressed", "false") }
  showAllMap() { this.routeMap?.setPendingOnly(false); this.pendingMapTarget.setAttribute("aria-pressed", "false"); this.allMapTarget.setAttribute("aria-pressed", "true") }

}
