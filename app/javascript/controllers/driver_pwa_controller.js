import { Controller } from "@hotwired/stimulus"
import { DirectUpload } from "@rails/activestorage"
import { OfflineDB, generateUuid } from "lib/offline_db"
import { compressImageFile } from "lib/image_compressor"
import { syncStyledSelect } from "lib/styled_select"
import { operationalDateIsCurrent } from "lib/operational_date"

const MAX_EVIDENCE_FILE_SIZE = 10 * 1024 * 1024
const ALLOWED_EVIDENCE_TYPES = ["image/jpeg", "image/png", "image/webp", "application/pdf"]

function moneyToCents(value) {
  const match = String(value ?? "0").match(/^(-?)(\d+)(?:\.(\d{1,2}))?$/)
  if (!match) throw new Error("Importe inválido")
  const cents = BigInt(match[2]) * 100n + BigInt((match[3] || "").padEnd(2, "0") || "0")
  return match[1] ? -cents : cents
}

function centsToMoney(cents) {
  const sign = cents < 0n ? "-" : ""
  const positive = cents < 0n ? -cents : cents
  return `${sign}${positive / 100n}.${String(positive % 100n).padStart(2, "0")}`
}

function waterSaleCents(stop, quantities = stop) {
  return BigInt(quantities.water_delivered_20l || 0) * moneyToCents(stop.water_unit_price_20l || 0) +
    BigInt(quantities.water_delivered_12l || 0) * moneyToCents(stop.water_unit_price_12l || 0)
}

export default class extends Controller {
  static targets = [
    "statusBanner", "avatar", "dateInput", "dateLabel", "datePrevious", "dateNext", "dateToday", "errorBanner", "errorMessage", "loginLink", "pendingBadge", "routesContainer", "driverName", "companyDate",
    "closeDialog", "closeTitle", "stopId", "statusInput",
    "failureBox", "failureReason", "partialBox", "pendingPackages", "pendingMerchandise", "rescheduleBox", "rescheduleDate",
    "collectedAmount", "paymentMethod", "collectionException", "collectionExceptionConfirm", "collectionExceptionReason", "receiverName", "driverNotes", "attachmentsInput",
    "waterBox", "waterBalances", "waterPending", "waterDelivered20", "waterDelivered12", "waterReturned20", "waterReturned12",
    "waterAddProduct", "dynamicWater", "legacyWater", "waterSaleTotal", "waterPartialBox", "waterPending20", "waterPending12", "genericCollectionBox", "waterAccountSummary", "waterCash", "waterTransfer", "waterTransferReference", "waterOverpaymentReason", "waterOverpaymentConfirm"
  ]
  static values = {
    companyId: Number,
    userId: Number,
    businessType: String,
    date: String,
    operationalDate: String,
    timeZone: String,
    todayUrl: String,
    syncUrl: String,
    directUploadUrl: String
  }

  async connect() {
    this.active = true
    try {
      OfflineDB.setIdentity(this.companyIdValue, this.userIdValue)
    } catch (_error) {
      // Turbo conserva módulos JS entre cuentas; una recarga descarta la identidad en memoria.
      window.location.reload()
      return
    }
    this.snapshot = null
    this.loadGeneration = 0
    this.dateSelectionGeneration = 0
    this.section = "stops"
    this.showCompleted = false
    this.stopSearch = ""
    this.selectedStopId = null
    this.syncing = false
    this.retryDelay = 1000
    this.accountChanged = false
    this.syncIssues = []
    this.serverClock = null
    this.logoutChannel = "BroadcastChannel" in window ? new BroadcastChannel("rutahoy-driver-session") : null
    if (this.logoutChannel) this.logoutChannel.onmessage = (event) => {
      if (event.data?.type === "logout" && event.data.companyId === this.companyIdValue && event.data.userId === this.userIdValue) {
        this.lockForAccountChange()
        OfflineDB.closeConnection()
      }
      if (event.data?.type === "login" && (event.data.companyId !== this.companyIdValue || event.data.userId !== this.userIdValue)) this.lockForAccountChange()
    }
    this.logoutChannel?.postMessage({ type: "login", companyId: this.companyIdValue, userId: this.userIdValue })
    this.onContextChanged = (event) => {
      if (event.key !== "rutahoy:offline-context") return
      try {
        const next = JSON.parse(event.newValue)
        if (!next || next.companyId !== this.companyIdValue || next.userId !== this.userIdValue) this.lockForAccountChange()
      } catch (_) { this.lockForAccountChange() }
    }
    window.addEventListener("storage", this.onContextChanged)
    this.onPageShow = (event) => {
      if (!event.persisted) return
      try {
        const context = JSON.parse(localStorage.getItem("rutahoy:offline-context"))
        if (!context || context.companyId !== this.companyIdValue || context.userId !== this.userIdValue) this.lockForAccountChange()
      } catch (_) { this.lockForAccountChange() }
    }
    this.beforePageCache = () => this.lockForAccountChange()
    window.addEventListener("pageshow", this.onPageShow)
    document.addEventListener("turbo:before-cache", this.beforePageCache)
    this.onVisible = () => {
      if (document.hidden) return
      this.refreshOperationalState()
      if (navigator.onLine) this.syncNow()
    }
    this.resolutionTimer = setInterval(this.onVisible, 30000)
    document.addEventListener("visibilitychange", this.onVisible)

    this.onOnline = () => {
      this.updateNetworkStatus()
      this.updatePendingBadge()
      this.syncNow()
    }
    this.onOffline = () => { this.updateNetworkStatus(); this.updatePendingBadge() }
    window.addEventListener("online", this.onOnline)
    window.addEventListener("offline", this.onOffline)

    this.updateNetworkStatus()
    if (await OfflineDB.legacyPendingCount() > 0) {
      this.accountChanged = true
      this.routesContainerTarget.innerHTML = "<div class='rh-card p-6'>Hay cierres de una versión anterior sin dueño verificable. Contactá a soporte antes de seguir usando este navegador.</div>"
      this.showError("No se borraron las operaciones anteriores. Soporte debe conciliarlas antes de continuar.")
      return
    }
    await this.loadRoutes()
    await this.updatePendingBadge()
    if (navigator.onLine) this.syncNow()
  }

  disconnect() {
    this.active = false
    this.loadGeneration++
    this.destroyMap()
    clearTimeout(this.retryTimer)
    clearInterval(this.resolutionTimer)
    document.removeEventListener("visibilitychange", this.onVisible)
    this.logoutChannel?.close()
    window.removeEventListener("online", this.onOnline)
    window.removeEventListener("offline", this.onOffline)
    window.removeEventListener("storage", this.onContextChanged)
    window.removeEventListener("pageshow", this.onPageShow)
    document.removeEventListener("turbo:before-cache", this.beforePageCache)
  }

  updateNetworkStatus() {
    if (!this.hasStatusBannerTarget) return
    this.updateDateControls()
    if (navigator.onLine) {
      this.statusBannerTarget.hidden = true
      this.statusBannerTarget.textContent = "Conectado · Sincronización automática activa"
      this.statusBannerTarget.style.background = "var(--okbg)"
      this.statusBannerTarget.style.color = "var(--ok)"
    } else {
      this.statusBannerTarget.hidden = false
      this.statusBannerTarget.textContent = this.operationalDateIsCurrent() ? "Sin conexión · Los cierres se guardan en tu teléfono." :
        "Sin conexión · Conectate para validar la jornada antes de registrar nuevos cierres."
      this.statusBannerTarget.style.background = "var(--amberbg)"
      this.statusBannerTarget.style.color = "var(--amber)"
    }
  }

  updateDateControls() {
    if (!this.hasDateInputTarget) return
    this.dateInputTarget.value = this.dateValue
    this.dateLabelTarget.textContent = this.dateValue === this.operationalDateValue ? `Hoy, ${this.formatDate(this.dateValue).replace(/^\S+\s+/, "")}` : this.formatDate(this.dateValue)
    this.dateTodayTarget.hidden = !this.operationalDateValue || this.dateValue === this.operationalDateValue
    this.dateInputTarget.disabled = this.accountChanged
    this.datePreviousTarget.disabled = this.accountChanged
    this.dateNextTarget.disabled = this.accountChanged
    this.dateTodayTarget.disabled = this.accountChanged
  }

  previousDate() { this.shiftDate(-1) }
  nextDate() { this.shiftDate(1) }
  goToday() { this.changeDate(this.operationalDateValue) }
  selectDate(event) { this.changeDate(event.currentTarget.value) }

  shiftDate(days) {
    const date = new Date(`${this.dateValue}T12:00:00Z`)
    date.setUTCDate(date.getUTCDate() + days)
    this.changeDate(date.toISOString().slice(0, 10))
  }

  async changeDate(date) {
    this.dateSelectionGeneration++
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || date === this.dateValue || this.accountChanged) {
      this.updateDateControls()
      return
    }
    this.dateValue = date
    this.snapshot = null
    this.selectedStopId = null
    this.showCompleted = date < this.operationalDateValue
    this.stopSearch = ""
    this.destroyMap()
    this.dismissError()
    this.updateDateControls()
    this.saveOfflineContext(date)
    this.routesContainerTarget.innerHTML = '<div class="rh-card p-6 text-center">Cargando la jornada…</div>'
    await this.loadRoutes()
  }

  saveOfflineContext(date) {
    if (this.accountChanged) return
    try {
      localStorage.setItem("rutahoy:offline-context", JSON.stringify({ companyId: this.companyIdValue,
        userId: this.userIdValue, businessType: this.businessTypeValue, date, operationalDate: this.operationalDateValue, timeZone: this.timeZoneValue }))
    } catch (_error) {
      this.showError("No se pudo guardar la jornada para reabrirla sin conexión.")
    }
  }

  isOperationalDate() {
    return this.dateValue === this.operationalDateValue && this.operationalDateIsCurrent()
  }

  operationalDateIsCurrent() {
    const elapsed = this.serverClock ? performance.now() - this.serverClock.monotonic : 0
    const now = Math.max(Date.now(), this.serverClock ? this.serverClock.time + elapsed : 0)
    return operationalDateIsCurrent(this.operationalDateValue, this.timeZoneValue, now)
  }

  rememberServerTime(value) {
    const time = Date.parse(value)
    if (!Number.isFinite(time)) return
    const monotonic = performance.now()
    const previous = this.serverClock ? this.serverClock.time + monotonic - this.serverClock.monotonic : 0
    this.serverClock = { time: Math.max(time, previous), monotonic }
  }

  refreshOperationalState() {
    this.updateNetworkStatus()
    if (this.snapshot) this.renderRoutes()
  }

  async loadRoutes() {
    if (this.accountChanged) return
    const date = this.dateValue
    const generation = ++this.loadGeneration
    const current = () => this.active && !this.accountChanged && this.dateValue === date && this.loadGeneration === generation
    const cached = await OfflineDB.loadSnapshot(date)
    if (!current()) return
    const compatibleCache = cached && (cached.business_type === this.businessTypeValue ||
      (this.businessTypeValue === "general_delivery" && !cached.business_type)) &&
      (this.businessTypeValue !== "water_delivery" || cached.snapshot_version === 2)
    if (compatibleCache) {
      this.rememberServerTime(cached.fetched_at)
      const merged = await this.mergePendingIntoSnapshot(cached)
      if (!current()) return
      this.snapshot = merged
      if (this.element.dataset.offlineShell === "true") {
        if (!this.operationalDateValue) this.operationalDateValue = cached.operational_date || ""
        if (!this.timeZoneValue) this.timeZoneValue = cached.time_zone || ""
        this.updateNetworkStatus()
        if (!this.operationalDateValue) this.showError("Conectate para validar la fecha de esta hoja. Los registros pendientes siguen guardados.")
        this.driverNameTarget.textContent = cached.driver_name || "Repartidor"
        this.avatarTarget.textContent = (cached.driver_name || "R").trim().split(/\s+/).slice(0, 2).map((part) => part[0]).join("").toUpperCase()
        this.companyDateTarget.textContent = `${date} · ${cached.company_name || ""}`
      }
      this.updateDateControls()
      this.renderRoutes()
    } else if (cached) {
      this.showError("La ruta guardada usa una versión anterior. Conectate para actualizarla; tus cierres pendientes siguen guardados.")
    }

    if (navigator.onLine) {
      try {
        const url = new URL(this.todayUrlValue, window.location.origin)
        url.searchParams.set("date", date)
        const res = await fetch(url, { headers: { Accept: "application/json" }, redirect: "manual", signal: AbortSignal.timeout(15000) })
        if (!current()) return
        if (res.ok) {
          const fresh = await res.json()
          if (!current()) return
          if (!this.identityMatches(fresh)) return this.lockForAccountChange()
          if (fresh.date !== date) throw new Error("La fecha recibida no coincide")
          this.rememberServerTime(fresh.fetched_at)
          const merged = await this.mergePendingIntoSnapshot(structuredClone(fresh))
          if (!current()) return
          this.operationalDateValue = fresh.operational_date
          this.timeZoneValue = fresh.time_zone || ""
          if (this.errorMessageTarget.textContent === "Conectate para validar la fecha de esta hoja. Los registros pendientes siguen guardados.") this.dismissError()
          this.snapshot = merged
          this.updateDateControls()
          this.renderRoutes()
          try {
            await OfflineDB.saveFreshSnapshot(date, fresh,
              (snapshot, operations) => this.mergeOperationsIntoSnapshot(snapshot, operations), current)
            if (current()) this.saveOfflineContext(date)
          } catch (_error) {
            if (current()) this.showError("No se pudo guardar la hoja de ruta para usarla sin conexión. Recargá la página y revisá el almacenamiento del navegador.")
          }
        }
      } catch (_err) {
        // Se conserva únicamente el snapshot correspondiente a la fecha solicitada.
      }
    }

    if (current() && !this.snapshot) {
      if (this.section === "issues") this.renderRoutes()
      else this.routesContainerTarget.innerHTML = `<div class="rh-card p-8 text-center"><div class="font-bold text-[15px] mb-1">No hay datos guardados para esta fecha</div><p class="text-[13px]" style="color:var(--muted);">Conectate para descargar la jornada.</p></div>`
    }
  }

  async mergePendingIntoSnapshot(snapshot) {
    return this.mergeOperationsIntoSnapshot(snapshot, await OfflineDB.listOperations())
  }

  mergeOperationsIntoSnapshot(snapshot, pendingOps) {
    pendingOps.forEach((op) => {
      if (op.sync_state === "superseded") return
      if (op.sync_state === "rejected") {
        if (op.action_type === "close_stop") {
          snapshot.routes.forEach((route) => {
            const stop = route.stops.find((item) => item.id === op.payload.stop_id)
            if (stop) {
              stop.pending_sync = false
              stop.sync_error = op.error_message || "Operación rechazada"
            }
          })
        }
        return
      }
      if (op.action_type === "close_stop") {
        const p = op.payload
        if (snapshot.business_type === "water_delivery" && (p.payload_version === 3 || Array.isArray(p.product_lines))) {
          snapshot.routes.forEach((route) => {
            const stop = route.stops.find((item) => Number(item.id) === Number(p.stop_id))
            if (stop) {
              this.applyLocalDynamicOperation(snapshot, stop, p)
              stop.pending_sync = true
            }
          })
          return
        }
        if (snapshot.business_type === "water_delivery") this.applyLocalWaterOperation(snapshot, p)
        snapshot.routes.forEach((r) => {
          const stop = r.stops.find((s) => s.id === p.stop_id)
          if (stop) {
            stop.status = p.status
            stop.collected_amount = p.collected_amount
            stop.payment_method = p.payment_method
            stop.failure_reason = p.failure_reason
            stop.rescheduled_to_date = p.rescheduled_to_date
            stop.receiver_name = p.receiver_name
            stop.driver_notes = p.driver_notes
            stop.water_delivered_20l = p.water_delivered_20l
            stop.water_delivered_12l = p.water_delivered_12l
            stop.water_returned_20l = p.water_returned_20l
            stop.water_returned_12l = p.water_returned_12l
            stop.water_pending_20l = p.water_pending_20l || 0
            stop.water_pending_12l = p.water_pending_12l || 0
            stop.pending_sync = true
          }
        })
      } else if (op.action_type === "start_route") {
        const route = snapshot.routes.find((r) => r.id === op.payload.delivery_route_id)
        if (route && route.status === "published") {
          route.status = "in_progress"
          route.pending_sync = true
        }
      } else if (op.action_type === "finish_route") {
        const route = snapshot.routes.find((r) => r.id === op.payload.delivery_route_id)
        if (route && ["published", "in_progress"].includes(route.status)) {
          route.status = "completed"
          route.pending_sync = true
        }
      }
    })
    return snapshot
  }

  applyLocalWaterOperation(snapshot, payload) {
    const allStops = (snapshot.routes || []).flatMap((route) => route.stops || [])
    const target = allStops.find((stop) => stop.id === Number(payload.stop_id))
    if (!target || target.status !== "pending") return
    const sale = waterSaleCents(target, payload)
    target.actual_sale = centsToMoney(sale)
    const cash = moneyToCents(payload.payments?.cash || 0)
    const transfer = moneyToCents(payload.payments?.transfer || 0)
    allStops.filter((stop) => stop.customer_id === target.customer_id).forEach((stop) => {
      stop.local_account_projection = true
      stop.account_balance = centsToMoney(moneyToCents(stop.account_balance || 0) + sale - cash)
      stop.pending_transfers = centsToMoney(moneyToCents(stop.pending_transfers || 0) + transfer)
      stop.projected_balance = centsToMoney(moneyToCents(stop.account_balance) - moneyToCents(stop.pending_transfers))
      stop.water_balance_20l = Number(stop.water_balance_20l || 0) + Number(payload.water_delivered_20l || 0) - Number(payload.water_returned_20l || 0)
      stop.water_balance_12l = Number(stop.water_balance_12l || 0) + Number(payload.water_delivered_12l || 0) - Number(payload.water_returned_12l || 0)
    })
  }

  selectSection(event) {
    this.section = event.currentTarget.dataset.section
    this.backToStops()
    this.selectedStopId = null
    this.renderRoutes()
  }

  toggleCompleted(event) {
    this.showCompleted = event.currentTarget.checked
    this.renderRoutes()
  }

  searchStops(event) {
    this.stopSearch = event.currentTarget.value.trim().toLocaleLowerCase("es-AR")
    this.renderStopGroups()
  }

  selectStop(event) {
    this.selectedStopId = Number(event.currentTarget.dataset.stopId)
    this.showStopSheet()
  }

  openMapStop() {
    this.showStopSheet()
  }

  backToStops() {
    if (this.section !== "map") this.selectedStopId = null
    const backdrop = this.element.querySelector("[data-driver-detail-backdrop]")
    if (backdrop) backdrop.hidden = true
  }

  closeStopSheet(event) {
    if (event.target === event.currentTarget) this.backToStops()
  }

  keepStopSheet(event) {
    event.stopPropagation()
  }

  showStopSheet() {
    const routes = this.snapshot?.routes || []
    const selected = routes.flatMap((route) => route.stops.map((stop, index) => ({ stop, route, index }))).find(({ stop }) => stop.id === this.selectedStopId)
    const backdrop = this.element.querySelector("[data-driver-detail-backdrop]")
    if (!backdrop) return
    if (!selected) return this.backToStops()
    backdrop.querySelector("[data-driver-detail-title]").textContent = selected.stop.customer_name
    backdrop.querySelector("[data-driver-detail-body]").innerHTML = this.renderStopCard(selected.stop, selected.index, selected.route, routes.length)
    backdrop.hidden = false
    backdrop.querySelector("[aria-label='Volver']")?.focus()
  }

  renderRoutes() {
    this.destroyMap()
    const routes = this.snapshot?.routes || []
    const incidents = this.snapshot?.incidents || []
    this.element.querySelectorAll(".driver-nav").forEach((button) => {
      const selected = button.dataset.section === this.section
      button.setAttribute("aria-pressed", String(selected))
      button.style.background = selected ? "#e8f1ff" : "transparent"
      button.style.color = selected ? "#245fd8" : "var(--muted)"
      if (button.dataset.section === "issues") {
        const count = incidents.filter((incident) => ["open", "in_progress"].includes(incident.status)).length
        const badge = button.querySelector(".driver-incident-count")
        badge.hidden = !count
        badge.textContent = count
      }
    })
    if (this.section === "issues") {
      const syncIssues = this.syncIssues.map((item) => `<div class="rh-card p-4 mb-2"><strong>${item.resolved_at ? "Cierre conciliado" : "Cierre rechazado"}</strong>${item.customer_name ? `<div class="text-[13px]">${this.esc(item.customer_name)}</div>` : ""}<div class="text-[13px]">Jornada: ${this.esc(item.date || "No disponible")}</div><div class="text-[13px]">Motivo del rechazo: ${this.esc(item.error_message || "No disponible")}</div>${item.resolved_at ? `<div class="text-[13px]">Resolución: ${this.esc(item.resolution_reason || "Conciliado como duplicado")}</div>` : '<div class="text-[13px]">Avisá a administración para resolverlo.</div>'}</div>`).join("")
      this.routesContainerTarget.innerHTML = `<h1 class="font-bold text-[22px] mb-4">Mis incidencias</h1>${syncIssues}${!Array.isArray(this.snapshot?.incidents) ? '<div class="rh-card p-6 text-center">Conectate para actualizar las incidencias.</div>' : incidents.length ? incidents.map((incident) => `<div class="rh-card p-4 mb-2"><strong>${this.esc(incident.subject)}</strong><div class="text-[13px]" style="color:var(--muted);">${this.esc(incident.cause)} · ${this.esc(incident.status_label)}</div></div>`).join("") : '<div class="rh-card p-6 text-center">No tenés incidencias para esta jornada.</div>'}`
      return
    }
    if (!this.snapshot) {
      this.routesContainerTarget.innerHTML = '<div class="rh-card p-8 text-center"><div class="font-bold text-[15px] mb-1">No hay datos guardados para esta fecha</div><p class="text-[13px]" style="color:var(--muted);">Conectate para descargar la jornada.</p></div>'
      return
    }
    if (!routes.length) {
      this.routesContainerTarget.innerHTML = `<div class="rh-card p-8 text-center"><div class="font-bold">No tenés rutas publicadas para ${this.isOperationalDate() ? "hoy" : "esta fecha"}</div></div>`
      return
    }
    const doneStatuses = ["delivered", "no_purchase", "partially_delivered", "not_delivered", "rescheduled"]
    const allStops = routes.flatMap((route) => route.stops.map((stop, index) => ({ stop, route, index })))
    const done = allStops.filter(({ stop }) => doneStatuses.includes(stop.status)).length
    const header = `<div class="driver-progress-head"><h1>Mis visitas</h1><span>${done} de ${allStops.length} con resultado</span></div><div class="driver-progress rounded-full" role="progressbar" aria-label="Visitas realizadas" aria-valuenow="${done}" aria-valuemin="0" aria-valuemax="${allStops.length}" style="background:#dfe6ef;"><div class="h-full rounded-full" style="background:#245fd8;width:${allStops.length ? done / allStops.length * 100 : 0}%"></div></div>`
    if (this.section === "map") {
      this.routesContainerTarget.innerHTML = `<div class="driver-map-screen">${header}<div class="driver-map" data-driver-map aria-label="Mapa de visitas"></div><button type="button" class="driver-map-center" data-action="driver-pwa#centerMap" aria-label="Centrar mapa">◎</button><div class="driver-map-card" data-driver-map-card></div></div>`
      this.renderMap(routes)
      if (!this.element.querySelector("[data-driver-detail-backdrop]")?.hidden) this.showStopSheet()
      return
    }
    this.routesContainerTarget.innerHTML = `${header}<label class="driver-search"><svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6.5"/><path d="m16 16 5 5"/></svg><input type="search" placeholder="Buscar cliente o domicilio" aria-label="Buscar nombre o domicilio" value="${this.esc(this.stopSearch)}" data-action="input->driver-pwa#searchStops"></label><div class="driver-list-tools"><strong>${allStops.length - done} pendientes</strong><label class="driver-completed-toggle"><input type="checkbox" aria-label="Mostrar realizadas" ${this.showCompleted ? "checked" : ""} data-action="change->driver-pwa#toggleCompleted"><span>Ver realizadas</span></label></div><div data-driver-stop-groups></div>`
    this.renderStopGroups()
    if (!this.element.querySelector("[data-driver-detail-backdrop]")?.hidden) this.showStopSheet()
  }

  renderStopGroups() {
    const container = this.routesContainerTarget.querySelector("[data-driver-stop-groups]")
    if (!container || !this.snapshot) return
    const routes = this.snapshot.routes || []
    const doneStatuses = ["delivered", "no_purchase", "partially_delivered", "not_delivered", "rescheduled"]
    const query = this.stopSearch
    const groups = routes.map((route, routeIndex) => {
      const stops = route.stops.map((stop, index) => ({ stop, index })).filter(({ stop }) =>
        (this.showCompleted || !doneStatuses.includes(stop.status)) &&
        (!query || `${stop.customer_name} ${stop.address}`.toLocaleLowerCase("es-AR").includes(query)))
      const action = !this.isOperationalDate() ? "" : route.status === "published" ? `<button type="button" class="driver-route-action" data-action="driver-pwa#startRoute" data-route-id="${route.id}">Iniciar ruta</button>` : route.status === "in_progress" ? `<button type="button" class="driver-route-action" data-action="driver-pwa#finishRoute" data-route-id="${route.id}">Finalizar ruta</button>` : ""
      if (!stops.length && !action) return ""
      const heading = routes.length > 1 || action ? `<div class="driver-route-heading">${routes.length > 1 ? `<div><strong>Ruta ${routeIndex + 1}</strong>${route.vehicle || route.departure_time ? `<small>${[route.vehicle, route.departure_time].filter(Boolean).map((part) => this.esc(part)).join(" · ")}</small>` : ""}</div>` : "<span></span>"}${action}</div>` : ""
      return `<section class="driver-route-group">${heading}${stops.length ? `<div class="driver-stop-list">${stops.map(({ stop, index }) => `<button type="button" class="driver-stop" data-action="driver-pwa#selectStop" data-stop-id="${stop.id}"><span class="driver-stop-number ${doneStatuses.includes(stop.status) ? "is-done" : ""}">${doneStatuses.includes(stop.status) ? "✓" : index + 1}</span><span class="driver-stop-info"><strong>${this.esc(stop.customer_name)}</strong><span class="driver-stop-address">${this.esc(stop.address)}</span>${stop.sync_error || stop.pending_sync || (stop.time_window && stop.time_window !== "Sin horario") ? `<span class="driver-time">${this.esc(stop.sync_error ? "Requiere atención" : stop.pending_sync ? "Sin confirmar" : stop.time_window)}</span>` : ""}</span><span class="driver-stop-chevron" aria-hidden="true">›</span></button>`).join("")}</div>` : ""}</section>`
    }).join("")
    container.innerHTML = groups || `<div class="rh-card p-5 text-center text-[13px]">${query ? "No encontramos visitas con esa búsqueda." : this.showCompleted ? "No hay visitas para mostrar." : "No quedan visitas pendientes."}</div>`
  }

  formatDate(value) {
    const date = new Date(`${value}T12:00:00`)
    return Number.isNaN(date.getTime()) ? value : new Intl.DateTimeFormat("es-AR", { weekday: "short", day: "numeric", month: "short" }).format(date).replaceAll(".", "")
  }

  destroyMap() {
    this.mapGeneration = (this.mapGeneration || 0) + 1
    this.mapResizeObserver?.disconnect()
    this.mapResizeObserver = null
    if (this.map) this.map.remove()
    this.map = null
    this.mapBounds = null
    this.geolocateControl = null
    this.userMarker = null
  }

  async renderMap(routes) {
    const generation = this.mapGeneration
    const container = this.element.querySelector("[data-driver-map]")
    const located = routes.flatMap((route, routeIndex) => route.stops.map((stop, index) => ({ stop, index, routeIndex }))).filter(({ stop }) =>
      stop.latitude != null && stop.longitude != null && Number.isFinite(Number(stop.latitude)) && Number.isFinite(Number(stop.longitude)) && Math.abs(Number(stop.latitude)) <= 90 && Math.abs(Number(stop.longitude)) <= 180)
    this.mapStops = located
    if (located.length && !located.some(({ stop }) => stop.id === this.selectedStopId)) this.selectedStopId = (located.find(({ stop }) => stop.status === "pending") || located[0]).stop.id
    const unlocatedCount = routes.reduce((count, route) => count + route.stops.length, 0) - located.length
    this.renderMapCard(unlocatedCount)
    if (!located.length) {
      container.textContent = "No hay visitas con ubicación disponible. Consultalas en Lista."
      return
    }
    try {
      const { createMapLibreMap, maplibregl } = await import("lib/maplibre_setup")
      if (!this.active || generation !== this.mapGeneration || !container.isConnected) return
      const coords = located.map(({ stop }) => [Number(stop.longitude), Number(stop.latitude)])
      this.map = createMapLibreMap(container, { center: coords[0], zoom: 13 })
      const map = this.map
      const bounds = new maplibregl.LngLatBounds()
      const doneStatuses = ["delivered", "no_purchase", "partially_delivered", "not_delivered", "rescheduled"]
      const duplicatePins = new Map()
      located.forEach(({ stop, index, routeIndex }, i) => {
        const marker = document.createElement("button")
        marker.type = "button"
        const done = doneStatuses.includes(stop.status)
        marker.className = `driver-map-pin${done ? " is-done" : ""}`
        marker.style.setProperty("--route-color", ["#245fd8", "#187653", "#9b6315", "#8b4bc4"][routeIndex % 4])
        const label = document.createElement("span")
        label.textContent = done ? "✓" : String(index + 1)
        marker.appendChild(label)
        marker.setAttribute("aria-label", `${index + 1}. ${stop.customer_name}${done ? ", realizada" : ", pendiente"}`)
        marker.addEventListener("click", () => { this.selectedStopId = stop.id; this.renderMapCard(unlocatedCount) })
        const key = coords[i].join(",")
        const duplicate = duplicatePins.get(key) || 0
        duplicatePins.set(key, duplicate + 1)
        new maplibregl.Marker({ element: marker, anchor: "bottom", offset: [duplicate * 36, 0] }).setLngLat(coords[i]).addTo(map)
        marker.setAttribute("aria-label", `${index + 1}. ${stop.customer_name}${done ? ", realizada" : ", pendiente"}`)
        bounds.extend(coords[i])
      })
      if (coords.length > 1) map.fitBounds(bounds, { padding: { top: 48, right: 80, bottom: 185, left: 48 }, maxZoom: 15, duration: 0 })
      this.mapBounds = bounds
      this.mapResizeObserver = new ResizeObserver(() => {
        if (generation !== this.mapGeneration || !container.isConnected) return
        map.resize()
        if (coords.length > 1) map.fitBounds(bounds, { padding: { top: 48, right: 80, bottom: 185, left: 48 }, maxZoom: 15, duration: 0 })
      })
      this.mapResizeObserver.observe(container)
      if (navigator.geolocation) {
        this.geolocateControl = new maplibregl.GeolocateControl({ positionOptions: { enableHighAccuracy: true }, trackUserLocation: true, showUserHeading: true })
        map.addControl(this.geolocateControl, "top-right")
        map.once("load", () => {
          navigator.permissions?.query({ name: "geolocation" }).then((permission) => {
            if (permission.state !== "granted" || generation !== this.mapGeneration) return
            navigator.geolocation.getCurrentPosition((position) => {
              if (generation !== this.mapGeneration) return
              const dot = document.createElement("div")
              dot.className = "driver-user-pin"
              dot.setAttribute("aria-label", "Tu ubicación")
              this.userMarker = new maplibregl.Marker({ element: dot }).setLngLat([position.coords.longitude, position.coords.latitude]).addTo(map)
            }, () => {}, { enableHighAccuracy: true, timeout: 5000 })
          }).catch(() => {})
        })
      }
    } catch (_error) {
      if (container.isConnected) container.textContent = "No se pudo cargar el mapa. Revisá tu conexión."
    }
  }

  centerMap() {
    if (!this.map) return
    const fitVisits = () => { if (this.mapBounds) this.map.fitBounds(this.mapBounds, { padding: { top: 48, right: 80, bottom: 185, left: 48 }, maxZoom: 15 }) }
    if (!this.geolocateControl) return fitVisits()
    if (!navigator.permissions?.query) return this.geolocateControl.trigger()
    navigator.permissions.query({ name: "geolocation" }).then((permission) => {
      if (permission.state === "denied") fitVisits()
      else this.geolocateControl?.trigger()
    }).catch(() => this.geolocateControl?.trigger())
  }

  renderMapCard(unlocatedCount = 0) {
    const card = this.element.querySelector("[data-driver-map-card]")
    if (!card || !this.snapshot) return
    const selected = this.mapStops?.find(({ stop }) => stop.id === this.selectedStopId)
    const stop = selected?.stop
    const hint = unlocatedCount ? `<p>${unlocatedCount} ${unlocatedCount === 1 ? "visita sin ubicación disponible" : "visitas sin ubicación disponible"} en Lista</p>` : ""
    const totalStops = this.snapshot.routes.reduce((total, route) => total + route.stops.length, 0)
    const done = stop && ["delivered", "no_purchase", "partially_delivered", "not_delivered", "rescheduled"].includes(stop.status)
    card.innerHTML = stop ? `<div class="driver-map-card-main"><span class="driver-stop-number ${done ? "is-done" : ""}">${done ? "✓" : selected.index + 1}</span><div class="driver-map-card-info"><strong>${this.esc(stop.customer_name)}</strong><span>${this.esc(stop.address)}</span></div><span class="driver-map-card-status">${done ? "Con resultado" : "Pendiente"}</span></div><div class="driver-map-card-actions"><button type="button" class="driver-map-step" aria-label="Visita anterior" data-direction="-1" data-action="driver-pwa#cycleMapStop">‹</button><button type="button" class="btn-primary" data-action="driver-pwa#openMapStop">Ver visita</button><button type="button" class="driver-map-step" aria-label="Visita siguiente" data-direction="1" data-action="driver-pwa#cycleMapStop">›</button></div>${hint}` : `${hint}<span>${unlocatedCount === totalStops ? "Todas las visitas están disponibles en Lista." : "Tocá un pin para ver la visita."}</span>`
  }

  cycleMapStop(event) {
    if (!this.mapStops?.length) return
    const current = this.mapStops.findIndex(({ stop }) => stop.id === this.selectedStopId)
    const next = (current + Number(event.currentTarget.dataset.direction) + this.mapStops.length) % this.mapStops.length
    this.selectedStopId = this.mapStops[next].stop.id
    const unlocatedCount = (this.snapshot?.routes || []).reduce((count, route) => count + route.stops.length, 0) - this.mapStops.length
    this.renderMapCard(unlocatedCount)
  }

  renderStopCard(stop, idx, route, routeCount) {
    const waterProfile = this.isWaterDelivery()
    const isClosed = ["delivered", "no_purchase", "partially_delivered", "not_delivered", "rescheduled"].includes(stop.status)
    const statusMap = {
      pending: ["Pendiente", "pill-blue"],
      delivered: ["Entregado", "pill-green"],
      no_purchase: ["Sin compra", "pill-green"],
      partially_delivered: ["Entrega parcial", "pill-amber"],
      not_delivered: ["No entregado", "pill-amber"],
      rescheduled: ["Reprogramado", "pill-amber"]
    }
    const [statusLabel, statusClass] = statusMap[stop.status] || ["Pendiente", "pill-grey"]

    const navButtons = stop.google_maps_url
      ? `<div class="grid grid-cols-2 gap-2 mt-3">
           <a href="${this.esc(stop.google_maps_url)}" target="_blank" rel="noopener" class="btn-ghost text-[12.5px] min-h-[38px]">Google Maps</a>
           <a href="${this.esc(stop.waze_url)}" target="_blank" rel="noopener" class="btn-ghost text-[12.5px] min-h-[38px]">Waze</a>
         </div>`
      : ""
    const waterContact = waterProfile ? `<div class="driver-water-links">${stop.google_maps_url ? `<a href="${this.esc(stop.google_maps_url)}" target="_blank" rel="noopener" class="btn-ghost">Google Maps</a><a href="${this.esc(stop.waze_url)}" target="_blank" rel="noopener" class="btn-ghost">Waze</a>` : ""}${stop.customer_phone ? `<a href="tel:${this.esc(stop.customer_phone)}" class="btn-ghost">Llamar · ${this.esc(stop.customer_phone)}</a>` : ""}</div>` : ""

    const metaParts = []
    if (!waterProfile && stop.remito_number && !stop.deliveries?.length) metaParts.push(`Remito ${this.esc(stop.remito_number)}`)
    if (!waterProfile && stop.deliveries?.length > 1) metaParts.push(`${stop.deliveries.length} entregas`)
    if (!waterProfile && stop.packages_count) metaParts.push(`${stop.packages_count} bultos`)
    if (!waterProfile && stop.weight_kg) metaParts.push(`${stop.weight_kg} kg`)
    if (!waterProfile && stop.amount_to_collect) metaParts.push(`Cobrar $${Number(stop.amount_to_collect).toLocaleString("es-AR")}`)
    if ((!waterProfile || !isClosed) && !stop.dynamic_catalog?.additional_products_enabled && (stop.water_planned_20l || stop.water_planned_12l)) {
      metaParts.push(`Previsto: ${stop.water_planned_20l || 0} × 20 L · ${stop.water_planned_12l || 0} × 12 L`)
    }
    if (waterProfile && !isClosed && stop.dynamic_catalog?.additional_products_enabled) {
      const planned = stop.dynamic_catalog.products.filter((product) => Number(product.planned_quantity) > 0)
      if (planned.length) metaParts.push(`Previsto: ${planned.map((product) => `${this.esc(product.name)} × ${product.planned_quantity}`).join(" · ")}`)
    }
    if (waterProfile) {
      const balance = Number(stop.account_balance || 0)
      const balanceLabel = stop.account_opening_known !== true ? "Saldo previo pendiente de confirmar" : balance > 0 ? `Deuda $${balance.toLocaleString("es-AR")}` : balance < 0 ? `Saldo a favor $${(-balance).toLocaleString("es-AR")}` : "Cuenta al día"
      const canCalculateSale = (stop.water_delivered_20l || 0) === 0 || stop.water_unit_price_20l != null
      const canCalculateSale12 = (stop.water_delivered_12l || 0) === 0 || stop.water_unit_price_12l != null
      const actualSale = stop.actual_sale ?? (stop.local_dynamic_payload || stop.dynamic_catalog?.additional_products_enabled ? null : (canCalculateSale && canCalculateSale12 ? centsToMoney(waterSaleCents(stop)) : null))
      const plannedProducts = stop.dynamic_catalog?.additional_products_enabled ? stop.dynamic_catalog.products.filter((p) => Number(p.planned_quantity) > 0) : null
      const dynamicEstimate = plannedProducts && plannedProducts.every((p) => p.unit_price != null) ?
        centsToMoney(plannedProducts.reduce((sum, p) => sum + BigInt(p.planned_quantity) * moneyToCents(p.unit_price), 0n)) : null
      const estimate = plannedProducts ? dynamicEstimate : stop.estimated_sale
      const saleDescription = stop.sync_error ? "Venta declarada para revisión" : (stop.pending_sync ? "Venta guardada en teléfono" : "Venta realizada")
      const saleLabel = isClosed
        ? (actualSale == null ? `${saleDescription} no disponible sin conexión` : `${saleDescription} $${Number(actualSale).toLocaleString("es-AR")}`)
        : (estimate == null ? "Venta estimada sin precio" : `Venta estimada $${Number(estimate).toLocaleString("es-AR")}`)
      metaParts.push(`${saleLabel} · ${stop.local_account_projection ? "Saldo proyectado: " : isClosed ? "Saldo actual: " : "Saldo anterior: "}${balanceLabel}`)
    }

    const usualWater = [[stop.water_planned_20l, "20 L"], [stop.water_planned_12l, "12 L"]].filter(([quantity]) => Number(quantity) > 0).map(([quantity, size]) => `${quantity} × ${size}`).join(" · ") || "Sin consumo previsto"
    const waterSummary = waterProfile ? `<div class="driver-water-summary"><div class="driver-water-consumption"><span>Consumo habitual</span><strong>${stop.dynamic_catalog?.additional_products_enabled ? (stop.dynamic_catalog.products.filter((p) => Number(p.planned_quantity) > 0).map((p) => `${this.esc(p.name)} × ${p.planned_quantity}`).join(" · ") || "Sin consumo previsto") : usualWater}</strong></div><div class="driver-water-stats"><div><span>${stop.local_account_projection ? "Saldo proyectado" : "Deuda actual"}</span><strong>${stop.account_opening_known === true ? `$${Number(stop.account_balance || 0).toLocaleString("es-AR")}` : "Pendiente de confirmar"}</strong></div><div><span>Envases en poder</span><strong>${stop.water_balance_20l_known === false ? "?" : stop.water_balance_20l || 0} de 20 L · ${stop.water_balance_12l_known === false ? "?" : stop.water_balance_12l || 0} de 12 L</strong></div></div></div>` : ""
    return `
      <article class="rh-card p-4 driver-visit-card" style="${isClosed ? "opacity:0.86;" : ""}">
        <div class="flex items-start justify-between gap-2 driver-visit-heading">
          <div class="flex items-start gap-2.5 min-w-0">
            <span class="driver-stop-number ${isClosed ? "is-done" : ""}">${isClosed ? "✓" : idx + 1}</span>
            <div class="min-w-0">
              <div class="font-bold text-[15px]">${this.esc(stop.customer_name)}</div>
              <div class="text-[13px]" style="color:var(--muted);">${this.esc(stop.address)}${stop.address_details ? ` · ${this.esc(stop.address_details)}` : ""}</div>
            </div>
          </div>
          <div class="flex flex-col items-end gap-1 shrink-0">
            <span class="pill ${statusClass}">${statusLabel}</span>
            ${stop.pending_sync ? `<span class="pill pill-grey text-[10.5px]">Sin confirmar</span>` : ""}
            ${stop.sync_error ? `<span class="pill pill-amber text-[10.5px]">Requiere atención</span>` : ""}
          </div>
        </div>

        ${routeCount > 1 ? `<div class="driver-detail-route">Ruta ${this.snapshot.routes.indexOf(route) + 1} · Visita ${idx + 1}</div>` : ""}
        ${waterContact}
        ${waterSummary}
        <div class="mt-2 text-[12.5px] space-y-1" style="color:var(--muted);">
          ${stop.time_window && stop.time_window !== "Sin horario" ? `<div>Horario: <strong>${this.esc(stop.time_window)}</strong>${stop.estimated_arrival_time ? ` · ETA ${this.esc(stop.estimated_arrival_time)}` : ""}</div>` : ""}
          ${!waterProfile && metaParts.length ? `<div>${metaParts.join(" · ")}</div>` : ""}
          ${waterProfile && isClosed && metaParts.length ? `<div>${metaParts.join(" · ")}</div>` : ""}
          ${!waterProfile && stop.deliveries?.length ? `<div>${stop.deliveries.map(delivery => `Remito ${this.esc(delivery.remito_number || "s/n")}${delivery.external_code ? ` · ${this.esc(delivery.external_code)}` : ""} · ${delivery.packages_count} bultos${delivery.notes ? ` · ${this.esc(delivery.notes)}` : ""}`).join("<br>")}</div>` : ""}
          ${!waterProfile && stop.merchandise_summary ? `<div style="color:var(--text);">${this.esc(stop.merchandise_summary)}</div>` : ""}
          ${waterProfile && Number(stop.pending_transfers || 0) > 0 ? `<div>Transferencias pendientes de confirmación: $${Number(stop.pending_transfers).toLocaleString("es-AR")}</div>` : ""}
          ${stop.notes ? `<div>Nota: ${this.esc(stop.notes)}</div>` : ""}
          ${!stop.local_dynamic_payload && stop.dynamic_catalog?.additional_products_enabled && isClosed ? `<div>Productos: ${stop.dynamic_catalog.products.filter(p => Number(p.delivered_quantity) > 0).map(p => `${this.esc(p.name)} × ${p.delivered_quantity}`).join(" · ") || "Sin compra"}</div>` : ""}
          ${stop.local_dynamic_payload ? `<div>Productos: ${stop.local_dynamic_payload.product_lines.filter(p => Number(p.delivered_quantity) > 0).map(p => `${this.esc(p.name)} × ${p.delivered_quantity}`).join(" · ") || "Sin compra"}</div><div>Cobrado: efectivo $${this.esc(stop.local_dynamic_payload.payments?.cash || "0")} · transferencia pendiente $${this.esc(stop.local_dynamic_payload.payments?.transfer || "0")}</div><div>Envases devueltos: ${stop.local_dynamic_payload.container_returns.map(r => `${this.esc(r.name)} × ${r.quantity}`).join(" · ") || "ninguno"}</div>` : ""}
          ${!stop.local_dynamic_payload && !stop.dynamic_catalog?.additional_products_enabled && (stop.water_planned_20l || stop.water_planned_12l || stop.water_returned_20l || stop.water_returned_12l) && isClosed ? `<div>Entregados: ${stop.water_delivered_20l || 0} × 20 L · ${stop.water_delivered_12l || 0} × 12 L · Vacíos: ${stop.water_returned_20l || 0} / ${stop.water_returned_12l || 0}</div>` : ""}
          ${!waterProfile && stop.customer_phone ? `<div>Tel: <a href="tel:${this.esc(stop.customer_phone)}" class="underline">${this.esc(stop.customer_phone)}</a></div>` : ""}
        </div>

        ${!waterProfile ? navButtons : ""}

        <div class="mt-3 pt-3 border-t driver-detail-actions" style="border-color:var(--stroke);">
          <button type="button" class="btn-primary flex-1 min-h-[42px]" ${isClosed || stop.pending_sync || stop.sync_error || !this.isOperationalDate() ? "disabled" : ""}
                  data-action="click->driver-pwa#openCloseModal"
                  data-stop-id="${stop.id}"
                  data-default-status="delivered">
            ${isClosed ? "Cierre registrado" : !this.isOperationalDate() ? "Solo consulta" : stop.sync_error ? "Requiere atención" : waterProfile ? "Registrar venta" : "Cerrar parada"}
          </button>
          ${waterProfile && !isClosed && !stop.pending_sync && !stop.sync_error && this.isOperationalDate() ? `<button type="button" class="btn-ghost min-h-[42px]" data-action="click->driver-pwa#openCloseModal" data-stop-id="${stop.id}" data-default-status="no_purchase">No necesitaba agua</button><button type="button" class="btn-ghost min-h-[42px]" data-action="click->driver-pwa#openCloseModal" data-stop-id="${stop.id}" data-default-status="not_delivered">No atendió / Otro motivo</button>` : ""}
          ${stop.sync_error && !isClosed && this.isOperationalDate() ? `<button type="button" class="btn-ghost min-h-[42px]" data-action="click->driver-pwa#reviewRejectedClosure" data-stop-id="${stop.id}">${waterProfile ? "Revisar cierre" : "Reintentar cierre"}</button>` : ""}
        </div>
      </article>
    `
  }

  openCloseModal(event) {
    this.openCloseModalForStop(parseInt(event.currentTarget.dataset.stopId, 10), event.currentTarget.dataset.defaultStatus)
  }

  openCloseModalForStop(stopId, defaultStatus = "delivered") {
    if (!this.isOperationalDate()) return
    const stop = this.findStop(stopId)
    if (!stop) return

    this.dynamicMode = this.isWaterDelivery() && stop.dynamic_catalog?.additional_products_enabled === true
    this.closureVisitVersion = stop.water_visit_version
    this.stopIdTarget.value = stop.id
    this.closeTitleTarget.textContent = stop.customer_name
    this.statusInputTarget.value = ["delivered", "no_purchase", "partially_delivered", "not_delivered", "rescheduled"].includes(stop.status) ? stop.status : defaultStatus
    this.collectedAmountTarget.value = stop.collected_amount ?? ""
    this.paymentMethodTarget.value = stop.payment_method || ""
    this.failureReasonTarget.value = stop.failure_reason || "absent"
    this.syncClosureSelects()
    this.rescheduleDateTarget.value = stop.rescheduled_to_date || ""
    this.pendingPackagesTarget.value = ""
    this.pendingMerchandiseTarget.value = ""
    this.waterBoxTarget.hidden = !this.snapshot?.water_enabled
    if (this.isWaterDelivery()) {
      this.waterExtraConfirmed = false
      this.genericCollectionBoxTarget.hidden = true
      this.waterCashTarget.value = ""
      this.waterTransferTarget.value = ""
      this.waterTransferReferenceTarget.value = ""
      this.waterOverpaymentReasonTarget.value = ""
      this.waterOverpaymentConfirmTarget.checked = false
      this.waterPending20Target.value = 0
      this.waterPending12Target.value = 0
    }
    if (this.snapshot?.water_enabled) {
      const balance20 = stop.water_balance_20l_known === false ? "Pendiente" : (stop.water_balance_20l || 0)
      const balance12 = stop.water_balance_12l_known === false ? "Pendiente" : (stop.water_balance_12l || 0)
      this.waterBalancesTarget.textContent = `En poder del cliente: ${balance20} de 20 L · ${balance12} de 12 L`
      this.waterDelivered20Target.value = stop.water_delivered_20l || stop.water_planned_20l || 0
      this.waterDelivered12Target.value = stop.water_delivered_12l || stop.water_planned_12l || 0
      this.waterReturned20Target.value = stop.water_returned_20l || 0
      this.waterReturned12Target.value = stop.water_returned_12l || 0
      if (this.isWaterDelivery()) {
        this.dynamicWaterTarget.hidden = !this.dynamicMode
        this.legacyWaterTarget.hidden = this.dynamicMode
        if (this.dynamicMode) this.setupDynamicWater(stop)
        else this.renderWaterProducts(stop)
      }
      this.updateWaterPending()
    }
    this.collectionExceptionConfirmTarget.checked = false
    this.collectionExceptionReasonTarget.value = ""
    this.updateCollectionWarning()
    this.receiverNameTarget.value = stop.receiver_name || ""
    this.driverNotesTarget.value = stop.driver_notes || ""
    this.attachmentsInputTarget.value = ""

    this.toggleClosureFields()
    this.closeDialogTarget.showModal()

    const sigCtrl = this.application.getControllerForElementAndIdentifier(
      this.closeDialogTarget.querySelector('[data-controller="signature-pad"]'),
      "signature-pad"
    )
    sigCtrl?.setupCanvas()
    sigCtrl?.clear()
  }

  syncClosureSelects() {
    [this.statusInputTarget, this.paymentMethodTarget, this.failureReasonTarget].forEach((element) => {
      if (element.tagName === "SELECT") syncStyledSelect(element)
    })
  }

  closeModal() {
    this.closeDialogTarget.close()
    this.revisingOperationId = null
  }

  toggleClosureFields() {
    const st = this.statusInputTarget.value
    const waterProfile = this.isWaterDelivery()
    const isDelivered = st === "delivered"
    this.failureBoxTarget.hidden = isDelivered || st === "partially_delivered" || st === "no_purchase"
    this.partialBoxTarget.hidden = waterProfile || st !== "partially_delivered"
    if (waterProfile) this.waterPartialBoxTarget.hidden = this.dynamicMode || st !== "partially_delivered"
    this.rescheduleBoxTarget.hidden = st !== "rescheduled" && !(waterProfile && st === "partially_delivered")
    this.rescheduleDateTarget.required = st === "rescheduled" || (waterProfile && st === "partially_delivered")
    if (this.snapshot?.water_enabled && ["not_delivered", "rescheduled", "no_purchase"].includes(st)) {
      this.waterDelivered20Target.value = 0
      this.waterDelivered12Target.value = 0
      if (this.dynamicMode) {
        this.dynamicProducts.forEach((product) => { product.delivered = 0; product.pending = 0 })
        this.renderDynamicWater()
      }
    }
    if (this.dynamicMode) this.renderDynamicWater()
    this.updateCollectionWarning()
    this.updateWaterPending()
  }

  setupDynamicWater(stop) {
    this.dynamicCatalog = stop.dynamic_catalog
    this.dynamicProducts = this.dynamicCatalog.products.filter((product) => Number(product.planned_quantity) > 0).map((product) => ({
      ...product, delivered: Number(product.planned_quantity), pending: 0
    }))
    this.dynamicReturns = this.dynamicCatalog.container_types.map((type) => ({ ...type, returned: 0 }))
    this.renderDynamicWater()
  }

  renderDynamicWater() {
    const partial = this.statusInputTarget.value === "partially_delivered"
    const addable = this.dynamicCatalog.products.filter((product) => product.available_for_delivery && !this.dynamicProducts.some((item) => item.id === product.id))
    const quantityControl = (kind, id, value, label) => `<div class="flex items-center gap-2"><button type="button" class="btn-ghost min-h-[44px] min-w-[44px]" aria-label="Disminuir ${this.esc(label)}" data-dynamic-kind="${kind}" data-dynamic-id="${id}" data-delta="-1" data-action="driver-pwa#changeDynamicQuantity">−</button><input type="number" min="0" step="1" inputmode="numeric" class="rh-input text-center" aria-label="${this.esc(label)}" value="${value}" data-dynamic-kind="${kind}" data-dynamic-id="${id}" data-action="input->driver-pwa#inputDynamicQuantity"><button type="button" class="btn-ghost min-h-[44px] min-w-[44px]" aria-label="Aumentar ${this.esc(label)}" data-dynamic-kind="${kind}" data-dynamic-id="${id}" data-delta="1" data-action="driver-pwa#changeDynamicQuantity">+</button></div>`
    this.dynamicWaterTarget.innerHTML = `<div class="space-y-3"><div class="font-bold text-[13px]">Productos entregados</div>
      ${this.dynamicProducts.map((p) => `<div class="rounded-xl border p-3 space-y-2" style="border-color:var(--stroke)"><div class="font-semibold">${this.esc(p.name)}</div><div class="text-[12px]" style="color:var(--muted)">Previstos: ${p.planned_quantity} · ${p.unit_price == null ? "Precio sin configurar" : `$${this.esc(p.unit_price)} por ${this.esc({ unit: "unidad", pack: "pack", crate: "cajón" }[p.sale_unit] || p.sale_unit)}`}</div>${quantityControl("delivered", p.id, p.delivered, `Entregados ${p.name}`)}${partial ? `<div class="text-[12px]">Pendientes confirmados</div>${quantityControl("pending", p.id, p.pending, `Pendientes ${p.name}`)}` : ""}</div>`).join("")}
      ${addable.length ? `<details><summary class="btn-ghost min-h-[44px] cursor-pointer">+ Agregar producto</summary><label class="rh-field"><span>Buscar producto</span><input type="search" class="rh-input" data-action="input->driver-pwa#filterDynamicProducts"></label><div>${addable.map((p) => `<button type="button" class="btn-ghost w-full min-h-[44px]" data-dynamic-add="${p.id}" data-search-name="${this.esc(p.name.toLocaleLowerCase())}" data-action="driver-pwa#addDynamicProduct">${this.esc(p.name)} · $${this.esc(p.unit_price)}</button>`).join("")}</div></details>` : ""}
      <div class="font-bold text-[13px]">Envases devueltos</div>${this.dynamicReturns.map((type) => `<div class="rounded-xl border p-3 space-y-2" style="border-color:var(--stroke)"><div class="font-semibold">${this.esc(type.name)}</div><div class="text-[12px]" data-dynamic-balance="${type.id}"></div>${quantityControl("returned", type.id, type.returned, `Devueltos ${type.name}`)}</div>`).join("")}</div>`
    this.updateDynamicBalances()
  }

  filterDynamicProducts(event) {
    const query = event.currentTarget.value.trim().toLocaleLowerCase()
    this.dynamicWaterTarget.querySelectorAll("[data-dynamic-add]").forEach((button) => { button.hidden = !button.dataset.searchName.includes(query) })
  }

  addDynamicProduct(event) {
    const product = this.dynamicCatalog.products.find((p) => p.id === Number(event.currentTarget.dataset.dynamicAdd))
    if (!product || this.dynamicProducts.some((p) => p.id === product.id)) return
    this.dynamicProducts.push({ ...product, delivered: 0, pending: 0 })
    this.renderDynamicWater()
    this.updateWaterAccountSummary()
  }

  inputDynamicQuantity(event) {
    const input = event.currentTarget
    const value = Number(input.value || 0)
    const item = input.dataset.dynamicKind === "returned" ? this.dynamicReturns.find((p) => p.id === Number(input.dataset.dynamicId)) : this.dynamicProducts.find((p) => p.id === Number(input.dataset.dynamicId))
    if (!item) return
    item[input.dataset.dynamicKind] = Number.isSafeInteger(value) && value >= 0 && value <= 2147483647 ? value : -1
    this.updateDynamicBalances()
    this.updateWaterAccountSummary()
  }

  changeDynamicQuantity(event) {
    const button = event.currentTarget
    const input = button.parentElement.querySelector("input")
    input.value = Math.max(0, Number(input.value || 0) + Number(button.dataset.delta))
    this.inputDynamicQuantity({ currentTarget: input })
  }

  updateDynamicBalances() {
    for (const type of this.dynamicReturns) {
      const delivered = this.dynamicProducts.filter((p) => p.returnable_container_type_id === type.id).reduce((sum, p) => sum + p.delivered * Number(p.containers_per_unit || 0), 0)
      const element = this.dynamicWaterTarget.querySelector(`[data-dynamic-balance="${type.id}"]`)
      if (element) element.textContent = type.opening_known ? `Saldo: ${type.quantity} antes · ${Number(type.quantity) + delivered - type.returned} después` : (type.requires_initial_balance ? "Saldo inicial sin confirmar; pedí su apertura antes de usar este envase." : "Saldo inicial desconocido")
    }
  }

  dynamicSaleCents() {
    return this.dynamicProducts.reduce((sum, p) => sum + BigInt(p.delivered) * moneyToCents(p.unit_price || 0), 0n)
  }

  dynamicClosureIsValid(status) {
    const products = this.dynamicProducts
    if (products.some((p) => !Number.isSafeInteger(p.delivered) || p.delivered < 0 || !Number.isSafeInteger(p.pending) || p.pending < 0 || (p.delivered > 0 && p.unit_price == null)) || this.dynamicReturns.some((t) => !Number.isSafeInteger(t.returned) || t.returned < 0)) {
      this.showError("Revisá las cantidades y los precios de los productos.")
      return false
    }
    const delivered = products.reduce((sum, p) => sum + p.delivered, 0)
    const pending = products.reduce((sum, p) => sum + p.pending, 0)
    if ((status === "delivered" && !delivered) || (status === "no_purchase" && delivered) || (["not_delivered", "rescheduled"].includes(status) && delivered) || (status === "partially_delivered" && (!delivered || !pending))) {
      this.showError("Revisá el resultado y las cantidades entregadas y pendientes.")
      return false
    }
    for (const type of this.dynamicReturns) {
      const incoming = products.filter((p) => p.returnable_container_type_id === type.id).reduce((sum, p) => sum + p.delivered * Number(p.containers_per_unit || 0), 0)
      if ((type.requires_initial_balance && (incoming || type.returned)) || (type.opening_known && type.returned > Number(type.quantity) + incoming)) {
        this.showError(`Revisá el saldo inicial y las devoluciones de ${type.name}.`)
        return false
      }
    }
    const extra = products.some((p) => p.delivered > Number(p.planned_quantity || 0))
    if (extra && !window.confirm("La entrega supera lo habitual. ¿Confirmás las cantidades reales?")) return false
    this.waterExtraConfirmed = extra
    return true
  }

  dynamicProductPayload(status) {
    if (["rescheduled", "not_delivered", "no_purchase"].includes(status)) return []
    return this.dynamicProducts.map((p) => ({ product_id: p.id, name: p.name, delivered_quantity: p.delivered,
      pending_quantity: status === "partially_delivered" ? p.pending : 0, unit_price: p.unit_price, snapshot_token: p.snapshot_token,
      returnable_container_type_id: p.returnable_container_type_id, containers_per_unit: p.containers_per_unit }))
  }

  dynamicReturnPayload() {
    return this.dynamicReturns.filter((type) => type.returned > 0).map((type) => ({ container_type_id: type.id, name: type.name, quantity: type.returned }))
  }

  applyLocalDynamicOperation(snapshot, target, payload) {
    const lines = payload.product_lines || []
    const sale = lines.some((p) => Number(p.delivered_quantity) > 0 && p.unit_price == null) ? null :
      lines.reduce((sum, p) => sum + BigInt(p.delivered_quantity || 0) * moneyToCents(p.unit_price || 0), 0n)
    target.actual_sale = sale == null ? null : centsToMoney(sale)
    if (target.status === "pending" && sale != null) {
      const cash = moneyToCents(payload.payments?.cash || 0)
      const transfer = moneyToCents(payload.payments?.transfer || 0)
      const stops = (snapshot.routes || []).flatMap((route) => route.stops || [])
      stops.filter((stop) => stop.customer_id === target.customer_id).forEach((stop) => {
        stop.local_account_projection = true
        stop.account_balance = centsToMoney(moneyToCents(stop.account_balance || 0) + sale - cash)
        stop.pending_transfers = centsToMoney(moneyToCents(stop.pending_transfers || 0) + transfer)
        stop.projected_balance = centsToMoney(moneyToCents(stop.account_balance) - moneyToCents(stop.pending_transfers))
        for (const type of stop.dynamic_catalog?.container_types || []) {
          if (!type.opening_known) continue
          const delivered = (payload.product_lines || []).filter((p) => p.returnable_container_type_id === type.id).reduce((sum, p) => sum + Number(p.delivered_quantity) * Number(p.containers_per_unit || 0), 0)
          const returned = (payload.container_returns || []).filter((r) => r.container_type_id === type.id).reduce((sum, r) => sum + Number(r.quantity), 0)
          type.quantity = Number(type.quantity) + delivered - returned
        }
      })
    }
    target.local_dynamic_payload = structuredClone(payload)
    target.status = payload.status
    target.pending_sync = true
  }

  renderWaterProducts(stop) {
    if (!this.hasWaterAddProductTarget) return
    const products = stop.dynamic_catalog?.products || []
    let addable = 0
    for (const size of [20, 12]) {
      if (this.element.dataset.offlineShell === "true") {
        const pendingLabel = this[`waterPending${size}Target`].closest("label")
        if (pendingLabel) pendingLabel.hidden = !this.snapshot?.water_sizes?.includes(size)
      }
      const row = this.waterBoxTarget.querySelector(`[data-water-product-row="${size}"]`)
      const addButton = this.waterBoxTarget.querySelector(`[data-water-add-size="${size}"]`)
      if (!row || !addButton) continue
      if (!this.snapshot?.water_sizes?.includes(size)) {
        row.hidden = true
        addButton.hidden = true
        continue
      }
      const product = products.find((entry) => entry.historical_key === `water_${size}l` && entry.available_for_delivery)
      const planned = Number(stop[`water_planned_${size}l`] || 0)
      const delivered = Number(this[`waterDelivered${size}Target`].value || 0)
      const name = product?.name || `Bidón de ${size} L`
      const price = product ? product.unit_price : stop[`water_unit_price_${size}l`]
      row.querySelector(`[data-water-product-name="${size}"]`).textContent = name
      row.querySelector(`[data-water-product-info="${size}"]`).textContent = `Previstos: ${planned} · ${price == null ? "Precio sin configurar" : `$${Number(price).toLocaleString("es-AR")} por unidad`}`
      row.hidden = planned === 0 && delivered === 0
      addButton.hidden = !row.hidden
      addButton.textContent = name
      if (row.hidden) addable += 1
    }
    this.waterAddProductTarget.hidden = addable === 0
    this.waterAddProductTarget.open = false
  }

  addWaterProduct(event) {
    const size = event.currentTarget.dataset.waterAddSize
    const row = this.waterBoxTarget.querySelector(`[data-water-product-row="${size}"]`)
    if (!row) return
    row.hidden = false
    event.currentTarget.hidden = true
    this.waterAddProductTarget.open = false
    this.waterAddProductTarget.hidden = !this.waterAddProductTarget.querySelector("[data-water-add-size]:not([hidden])")
    this[`waterDelivered${size}Target`].focus()
  }

  changeWaterQuantity(event) {
    const input = this[`${event.currentTarget.dataset.waterInput}Target`]
    const value = Number(input.value || 0)
    input.value = Math.max(0, (Number.isSafeInteger(value) ? value : 0) + Number(event.currentTarget.dataset.waterDelta))
    this.updateWaterPending()
  }

  updateWaterBalances(stop) {
    const parts = [20, 12].map((size) => {
      if (stop[`water_balance_${size}l_known`] !== true) return `${size} L: saldo desconocido`
      const before = Number(stop[`water_balance_${size}l`] || 0)
      const delivered = Number(this[`waterDelivered${size}Target`].value || 0)
      const returned = Number(this[`waterReturned${size}Target`].value || 0)
      return `${size} L: ${before} antes · ${before + delivered - returned} después`
    })
    this.waterBalancesTarget.textContent = parts.join(" · ")
  }

  updateWaterPending() {
    if (this.waterBoxTarget.hidden) return
    if (this.dynamicMode) {
      this.updateDynamicBalances()
      this.updateWaterAccountSummary()
      return
    }
    const stop = this.findStop(Number(this.stopIdTarget.value))
    if (!stop) return
    const pending20 = Math.max(0, Number(stop.water_planned_20l || 0) - Number(this.waterDelivered20Target.value || 0))
    const pending12 = Math.max(0, Number(stop.water_planned_12l || 0) - Number(this.waterDelivered12Target.value || 0))
    this.waterPendingTarget.textContent = this.isWaterDelivery()
      ? `Diferencia respecto de lo habitual: ${pending20} de 20 L · ${pending12} de 12 L. Sólo anotá pendientes si quedaron confirmados.`
      : `Pendientes: ${pending20} de 20 L · ${pending12} de 12 L`
    if (this.isWaterDelivery()) {
      this.updateWaterBalances(stop)
      this.updateWaterAccountSummary()
    }
  }

  updateWaterAccountSummary() {
    const stop = this.findStop(Number(this.stopIdTarget.value))
    if (!stop || !this.isWaterDelivery()) return
    try {
      if (this.dynamicMode ? this.dynamicProducts.some((p) => p.delivered > 0 && p.unit_price == null) : [20, 12].some((size) => Number(this[`waterDelivered${size}Target`].value || 0) > 0 && stop[`water_unit_price_${size}l`] == null)) {
        this.waterAccountSummaryTarget.textContent = "Falta el precio de un producto para calcular la venta."
        if (this.hasWaterSaleTotalTarget) this.waterSaleTotalTarget.textContent = "Venta: sin precio"
        return
      }
      const previous = moneyToCents(stop.account_balance || 0)
      const sale = this.dynamicMode ? this.dynamicSaleCents() : BigInt(this.waterDelivered20Target.value || 0) * moneyToCents(stop.water_unit_price_20l || 0) +
        BigInt(this.waterDelivered12Target.value || 0) * moneyToCents(stop.water_unit_price_12l || 0)
      const cash = moneyToCents(this.waterCashTarget.value || 0)
      const transfer = moneyToCents(this.waterTransferTarget.value || 0)
      const due = previous + sale
      const remaining = due - cash
      const ars = (cents) => `$${Number(centsToMoney(cents)).toLocaleString("es-AR", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
      if (this.hasWaterSaleTotalTarget) this.waterSaleTotalTarget.textContent = `Venta: ${ars(sale)}`
      const previousLabel = stop.local_account_projection ? (previous < 0n ? "Saldo a favor proyectado" : "Deuda anterior proyectada") : (previous < 0n ? "Saldo a favor anterior" : "Deuda anterior")
      const lines = [
        `${previousLabel}: ${stop.account_opening_known !== true ? "pendiente de confirmar" : ars(previous < 0n ? -previous : previous)}`,
        `Entrega actual: ${ars(sale)}`,
        `Total pendiente: ${stop.account_opening_known !== true ? "provisorio " : ""}${ars(due > 0n ? due : 0n)}`,
        `Pago recibido en efectivo: ${ars(cash)}`,
        `Deuda ${stop.local_account_projection ? "proyectada" : "restante"}: ${stop.account_opening_known !== true ? "provisoria " : ""}${ars(remaining > 0n ? remaining : 0n)}`
      ]
      if (transfer > 0n || moneyToCents(stop.pending_transfers || 0) > 0n) lines.push(`Transferencias a revisar: ${ars(transfer + moneyToCents(stop.pending_transfers || 0))}; no reducen la deuda confirmada.`)
      if (remaining < 0n) lines.push(`Saldo a favor resultante: ${ars(-remaining)}`)
      lines.push(`Datos actualizados: ${this.snapshot.fetched_at || "sin conexión"}`)
      this.waterAccountSummaryTarget.textContent = lines.join("\n")
    } catch (_error) {
      this.waterAccountSummaryTarget.textContent = "Revisá los importes para calcular el saldo."
      if (this.hasWaterSaleTotalTarget) this.waterSaleTotalTarget.textContent = "Venta: revisar"
    }
  }

  collectionAmountChanged() {
    this.updateCollectionWarning()
  }

  collectFullAmount() {
    const stop = this.findStop(Number(this.stopIdTarget.value))
    if (stop?.amount_to_collect == null) return
    this.collectedAmountTarget.value = stop.amount_to_collect
    this.updateCollectionWarning()
    this.paymentMethodTarget.focus()
  }

  collectionIsValid() {
    const amount = Number(this.collectedAmountTarget.value || 0)
    if (amount > 0 && !this.paymentMethodTarget.value) {
      this.showError("Elegí un medio de pago para el importe cobrado.")
      this.paymentMethodTarget.focus()
      return false
    }
    if (amount <= 0 && this.paymentMethodTarget.value) {
      this.showError("Indicá un importe cobrado positivo o quitá el medio de pago.")
      this.collectedAmountTarget.focus()
      return false
    }
    return true
  }

  async startRoute(event) {
    const routeId = parseInt(event.currentTarget.dataset.routeId, 10)
    await this.enqueueRouteAction(routeId, "start_route", "in_progress")
  }

  async finishRoute(event) {
    const routeId = parseInt(event.currentTarget.dataset.routeId, 10)
    await this.enqueueRouteAction(routeId, "finish_route", "completed")
  }

  async enqueueRouteAction(routeId, actionType, nextStatus) {
    if (!this.isOperationalDate()) return
    if (!routeId) return
    const date = this.dateValue
    await OfflineDB.enqueueOperation({
      operation_id: generateUuid(),
      action_type: actionType,
      date,
      client_recorded_at: new Date().toISOString(),
      payload: { delivery_route_id: routeId },
      created_at: Date.now()
    }, (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))

    if (this.dateValue === date) await this.loadRoutes()

    await this.updatePendingBadge()
    if (navigator.onLine) this.syncNow()
  }

  async submitClosure(event) {
    event.preventDefault()
    if (!this.isWaterDelivery()) return this.performClosure()
    if (this.closureSubmitting) return
    this.closureSubmitting = true
    const button = event.currentTarget.querySelector('[type="submit"]')
    if (button) button.disabled = true
    try {
      await this.performClosure()
    } finally {
      this.closureSubmitting = false
      if (button) button.disabled = false
    }
  }

  async performClosure() {
    if (!this.isOperationalDate()) return
    const operationDate = this.dateValue
    const stopId = parseInt(this.stopIdTarget.value, 10)
    const status = this.statusInputTarget.value
    const waterProfile = this.isWaterDelivery()
    this.updateCollectionWarning()
    if (!waterProfile && !this.collectionIsValid()) return
    if (!waterProfile && !this.collectionExceptionTarget.hidden &&
        (!this.collectionExceptionConfirmTarget.checked || !this.collectionExceptionReasonTarget.value.trim())) {
      this.showError("Confirmá el cobro superior o no previsto e indicá un motivo breve.")
      return
    }
    if ((status === "rescheduled" || (waterProfile && status === "partially_delivered")) && !this.rescheduleDateTarget.value) {
      this.rescheduleDateTarget.reportValidity()
      return
    }
    if (!waterProfile && status === "partially_delivered" &&
        !this.pendingPackagesTarget.value && !this.pendingMerchandiseTarget.value.trim() &&
        (!this.snapshot?.water_enabled || !this.waterHasPending())) {
      this.showError("Indicá los bultos pendientes o qué mercadería faltó entregar.")
      this.pendingPackagesTarget.focus()
      return
    }
    if (this.snapshot?.water_enabled && !(this.dynamicMode ? this.dynamicClosureIsValid(status) : this.waterClosureIsValid(status))) return
    if (waterProfile) {
      let cash, transfer, sale, due
      try {
        cash = moneyToCents(this.waterCashTarget.value || 0)
        transfer = moneyToCents(this.waterTransferTarget.value || 0)
        const stop = this.findStop(stopId)
        sale = this.dynamicMode ? this.dynamicSaleCents() : BigInt(this.waterDelivered20Target.value || 0) * moneyToCents(stop.water_unit_price_20l || 0) +
          BigInt(this.waterDelivered12Target.value || 0) * moneyToCents(stop.water_unit_price_12l || 0)
        due = moneyToCents(stop.projected_balance || 0) + sale
      } catch (_error) {
        this.showError("Revisá los importes cobrados.")
        return
      }
      if (cash < 0n || transfer < 0n) {
        this.showError("Revisá los importes cobrados.")
        return
      }
      if (due < 0n) due = 0n
      if (cash + transfer > due && (!this.waterOverpaymentConfirmTarget.checked || !this.waterOverpaymentReasonTarget.value.trim())) {
        this.showError("Revisá las transferencias pendientes o el saldo a favor. Confirmá el cobro e indicá un motivo.")
        return
      }
    }

    const selectedFiles = Array.from(this.attachmentsInputTarget.files || [])
    const invalidFile = selectedFiles.find((file) =>
      !ALLOWED_EVIDENCE_TYPES.includes(file.type) || file.size > MAX_EVIDENCE_FILE_SIZE
    )
    if (invalidFile) {
      this.showError("Adjuntá fotos JPEG, PNG o WebP, o archivos PDF de hasta 10 MB.")
      return
    }

    const operationId = generateUuid()
    const nowIso = new Date().toISOString()
    const queuedEvidences = []

    for (const [index, file] of selectedFiles.entries()) {
      const blob = file.type.startsWith("image/") ? await compressImageFile(file) : file
      const filename = blob.type === "image/jpeg" && blob !== file
        ? `${file.name.replace(/\.[^.]+$/, "")}.jpg`
        : file.name

      queuedEvidences.push({
        evidence_uuid: generateUuid(),
        operation_id: operationId,
        stop_id: stopId,
        kind: "attachment",
        filename: filename || `parada_${stopId}_${index + 1}`,
        blob,
        created_at: Date.now()
      })
    }

    // Firma opcional
    const sigEl = this.closeDialogTarget.querySelector('[data-controller="signature-pad"]')
    const sigCtrl = sigEl && this.application.getControllerForElementAndIdentifier(sigEl, "signature-pad")
    const sigBlob = sigCtrl ? await sigCtrl.toBlob() : null
    if (sigBlob) {
      queuedEvidences.push({
        evidence_uuid: generateUuid(),
        operation_id: operationId,
        stop_id: stopId,
        kind: "signature",
        filename: `firma_${stopId}.png`,
        blob: sigBlob,
        created_at: Date.now()
      })
    }

    // Capturar GPS opcional sin bloquear si el teléfono no responde rápido
    const coords = await this.captureQuickPosition()

    const payload = {
      stop_id: stopId,
      ...(waterProfile ? { payload_version: this.dynamicMode ? 3 : 2, water_visit_version: this.closureVisitVersion } : {}),
      status,
      failure_reason: ["delivered", "no_purchase", "partially_delivered"].includes(status) ? null : this.failureReasonTarget.value,
      ...(this.dynamicMode ? {
        product_lines: this.dynamicProductPayload(status),
        container_returns: this.dynamicReturnPayload(),
        water_extra_confirmed: this.waterExtraConfirmed || false
      } : !waterProfile ? {
        pending_packages_count: status === "partially_delivered" ? (this.pendingPackagesTarget.value || null) : null,
        pending_merchandise_summary: status === "partially_delivered" ? (this.pendingMerchandiseTarget.value.trim() || this.waterPendingSummary() || null) : null
      } : {
        water_pending_20l: status === "partially_delivered" ? Number(this.waterPending20Target.value || 0) : 0,
        water_pending_12l: status === "partially_delivered" ? Number(this.waterPending12Target.value || 0) : 0,
        water_extra_confirmed: this.waterExtraConfirmed || false
      }),
      ...(!this.dynamicMode ? {
      water_delivered_20l: this.snapshot?.water_enabled ? Number(this.waterDelivered20Target.value || 0) : 0,
      water_delivered_12l: this.snapshot?.water_enabled ? Number(this.waterDelivered12Target.value || 0) : 0,
      water_returned_20l: this.snapshot?.water_enabled ? Number(this.waterReturned20Target.value || 0) : 0,
      water_returned_12l: this.snapshot?.water_enabled ? Number(this.waterReturned12Target.value || 0) : 0
      } : {}),
      rescheduled_to_date: status === "rescheduled" || (waterProfile && status === "partially_delivered") ? this.rescheduleDateTarget.value : null,
      ...(!waterProfile ? {
        collected_amount: this.collectedAmountTarget.value || null,
        collection_exception_confirmed: !this.collectionExceptionTarget.hidden && this.collectionExceptionConfirmTarget.checked,
        collection_exception_reason: this.collectionExceptionTarget.hidden ? null : this.collectionExceptionReasonTarget.value.trim(),
        payment_method: this.paymentMethodTarget.value || null
      } : {
        payments: { cash: this.waterCashTarget.value || "0", transfer: this.waterTransferTarget.value || "0" },
        transfer_reference: this.waterTransferReferenceTarget.value.trim() || null,
        overpayment_confirmed: this.waterOverpaymentConfirmTarget.checked,
        overpayment_reason: this.waterOverpaymentReasonTarget.value.trim() || null
      }),
      receiver_name: this.receiverNameTarget.value.trim() || null,
      driver_notes: this.driverNotesTarget.value.trim() || null,
      recorded_latitude: coords?.lat ?? null,
      recorded_longitude: coords?.lon ?? null
    }

    if (!this.isOperationalDate() || this.dateValue !== operationDate) {
      this.showError("Cambió la jornada. Conectate para validar la fecha antes de registrar un cierre.")
      return
    }
    await OfflineDB.enqueueClosure({
      operation_id: operationId,
      action_type: "close_stop",
      date: operationDate,
      client_recorded_at: nowIso,
      payload,
      created_at: Date.now()
    }, queuedEvidences, this.revisingOperationId,
    (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))

    if (this.dateValue === operationDate) await this.loadRoutes()

    this.closeModal()
    this.backToStops()
    await this.updatePendingBadge()
    if (navigator.onLine) this.syncNow()
  }

  waterPendingSummary() {
    if (!this.snapshot?.water_enabled) return ""
    const stop = this.findStop(Number(this.stopIdTarget.value))
    if (!stop) return ""
    const pending20 = Math.max(0, Number(stop.water_planned_20l || 0) - Number(this.waterDelivered20Target.value || 0))
    const pending12 = Math.max(0, Number(stop.water_planned_12l || 0) - Number(this.waterDelivered12Target.value || 0))
    return [pending20 ? `${pending20} bidones de 20 L` : "", pending12 ? `${pending12} bidones de 12 L` : ""].filter(Boolean).join(" y ")
  }

  waterHasPending() {
    return this.waterPendingSummary().length > 0
  }

  waterClosureIsValid(status) {
    const stop = this.findStop(Number(this.stopIdTarget.value))
    if (!stop) return false
    const waterProfile = this.isWaterDelivery()
    let deliveredTotal = 0
    let extra = false
    for (const [size, deliveredTarget, returnedTarget] of [
      [20, this.waterDelivered20Target, this.waterReturned20Target],
      [12, this.waterDelivered12Target, this.waterReturned12Target]
    ]) {
      const delivered = Number(deliveredTarget.value || 0)
      const returned = Number(returnedTarget.value || 0)
      const planned = Number(stop[`water_planned_${size}l`] || 0)
      const balance = Number(stop[`water_balance_${size}l`] || 0)
      deliveredTotal += delivered
      if (![delivered, returned].every(Number.isInteger) || delivered < 0 || returned < 0 || (!waterProfile && delivered > planned)) {
        this.showError(`Revisá las cantidades de ${size} L.`)
        deliveredTarget.focus()
        return false
      }
      if (waterProfile && delivered > 0 && stop[`water_unit_price_${size}l`] == null) {
        this.showError(`Falta el precio de ${size} L. Pedí revisión a administración.`)
        return false
      }
      if (waterProfile && delivered > 0 && !this.snapshot.water_sizes.includes(size)) {
        this.showError(`El formato de ${size} L no está habilitado para venta.`)
        return false
      }
      if (waterProfile && delivered > planned) extra = true
      if (returned > balance + delivered) {
        const unknown = waterProfile && stop[`water_balance_${size}l_known`] !== true
        this.showError(unknown ? `El saldo inicial de ${size} L es desconocido. Pedí revisión antes de registrar esa devolución.` :
          `Revisá los vacíos de ${size} L: el cliente tiene ${balance} y recibe ${delivered}.`)
        returnedTarget.focus()
        return false
      }
      if (["not_delivered", "rescheduled"].includes(status) && delivered > 0) {
        this.showError(`Si dejaste bidones de ${size} L, elegí Entregado o Entrega parcial.`)
        return false
      }
      if (!waterProfile && status === "delivered" && delivered !== planned) {
        this.showError(`Quedan bidones de ${size} L pendientes. Elegí Entrega parcial.`)
        return false
      }
    }
    if (waterProfile) {
      if (status === "delivered" && deliveredTotal === 0) {
        this.showError("Si no hubo compra, elegí No necesitaba agua.")
        return false
      }
      if (status === "no_purchase" && deliveredTotal > 0) {
        this.showError("Si entregaste bidones, elegí Entregado.")
        return false
      }
      const pending20 = Number(this.waterPending20Target.value || 0)
      const pending12 = Number(this.waterPending12Target.value || 0)
      if (status === "partially_delivered" && (!Number.isInteger(pending20) || !Number.isInteger(pending12) || pending20 + pending12 <= 0 || deliveredTotal <= 0)) {
        this.showError("Indicá bidones entregados y pendientes confirmados.")
        return false
      }
      if (extra && !window.confirm("La entrega supera lo habitual. ¿Confirmás las cantidades reales?")) return false
      this.waterExtraConfirmed = extra
      return true
    }
    if (status === "partially_delivered" && !this.waterHasPending() &&
        !this.pendingPackagesTarget.value && !this.pendingMerchandiseTarget.value.trim()) {
      this.showError("No quedan bidones pendientes. Elegí Entregado.")
      return false
    }
    return true
  }

  updateCollectionWarning() {
    if (this.isWaterDelivery()) {
      this.collectionExceptionTarget.hidden = true
      return
    }
    const stop = this.findStop(Number(this.stopIdTarget.value))
    const amount = this.collectedAmountTarget.value
    const expected = stop?.amount_to_collect
    const unusual = amount !== "" && Number(amount) > 0 &&
      (expected == null || Number(amount) > Number(expected))
    this.collectionExceptionTarget.hidden = !unusual
    this.collectionExceptionConfirmTarget.required = unusual
    this.collectionExceptionReasonTarget.required = unusual
  }

  async syncNow() {
    if (!this.active || !navigator.onLine || this.accountChanged) return
    if (this.syncing) { this.syncRequested = true; return }
    clearTimeout(this.retryTimer)
    this.syncing = true
    this.syncRequested = false
    let retryExpiredBlobs = false
    let transientFailure = false
    let initialIds = new Set()
    try {
      if (!await this.verifyIdentity()) { transientFailure = !this.accountChanged; return }
      if (this.element.dataset.offlineShell === "true" && !await this.refreshOfflineCsrf()) {
        transientFailure = !this.accountChanged
        return
      }
      const csrf = document.querySelector('meta[name="csrf-token"]')?.content
      if (!csrf && this.csrfRequired()) { this.showSessionExpired(); return }
      const ops = await OfflineDB.listOperations()
      initialIds = new Set(ops.map((op) => op.operation_id))
      let resolvedIds = []
      {
        const url = new URL(`${this.syncUrlValue}/resoluciones`, window.location.origin)
        try {
          const response = await fetch(url, { headers: { Accept: "application/json" }, redirect: "manual", signal: AbortSignal.timeout(15000) })
          if (response.status === 401 || response.type === "opaqueredirect") {
            this.showSessionExpired()
            transientFailure = true
            return
          }
          if (!response.ok) { transientFailure = true; return }
          const resolutions = await response.json()
          if (this.accountChanged) return
          resolvedIds = resolutions.resolved || []
          await OfflineDB.saveResolutions((resolutions.details || []).map((item) => ({ ...item,
            date: item.date || ops.find((op) => op.operation_id === item.operation_id)?.date })))
        } catch (_error) {
          transientFailure = true
          return
        }
      }
      for (const op of ops) {
        if (this.accountChanged) break
        if (["rejected", "superseded"].includes(op.sync_state)) continue
        try {
          const res = await fetch(this.syncUrlValue, {
            method: "POST",
            redirect: "manual",
            signal: AbortSignal.timeout(15000),
            headers: {
              "Content-Type": "application/json",
              "X-CSRF-Token": csrf,
              Accept: "application/json"
            },
            body: JSON.stringify({
              client_company_id: this.companyIdValue,
              client_user_id: this.userIdValue,
              operation_id: op.operation_id,
              action_type: op.action_type,
              client_recorded_at: op.client_recorded_at,
              payload: op.payload
            })
          })
          if (res.status === 401 || res.type === "opaqueredirect") {
            this.showSessionExpired()
            transientFailure = true
            break
          }
          if (res.ok) {
            const data = await res.json()
            if (data.status !== "applied" || String(data.operation_id || "").toLowerCase() !== String(op.operation_id).toLowerCase()) throw new Error("Confirmación inválida")
            await this.refreshAndCompleteOperation(op, data.scheduled_date)
          } else if ([400, 404, 409, 422].includes(res.status)) {
            const data = await res.json().catch(() => ({}))
            if (data.code === "session_changed") {
              this.lockForAccountChange()
              break
            }
            const message = data.error_message || data.error || "No se pudo aplicar una operación por datos inválidos."
            this.showError(`${message} Avisá a administración; el registro permanece en este teléfono.`)
            const date = data.scheduled_date || await OfflineDB.findOperationDate(op)
            this.loadGeneration++
            await OfflineDB.rejectOperationWithSnapshot(op, message, date)
            this.loadGeneration++
          } else {
            this.showTransientSyncError(`Error al sincronizar (${res.status}). Los cambios pendientes se reintentarán automáticamente.`)
            transientFailure = true
            break
          }
        } catch (_opErr) {
          this.showTransientSyncError("Error de red al sincronizar. Se reintentará automáticamente.")
          transientFailure = true
          break
        }
      }

      const evidences = await OfflineDB.listEvidences()
      const remainingOps = await OfflineDB.listOperations()
      for (const ev of evidences) {
        if (this.accountChanged) break
        if (ev.sync_state === "rejected") continue
        const parent = remainingOps.find((op) => op.operation_id === ev.operation_id)
        if (parent && parent.sync_state !== "rejected") continue
        try {
          if (!ev.signed_blob_id) {
            ev.signed_blob_id = await this.uploadEvidenceDirectly(ev)
            await OfflineDB.enqueueEvidence(ev)
          }

          const res = await fetch(`/repartidor/paradas/${ev.stop_id}/evidencias`, {
            method: "POST",
            redirect: "manual",
            signal: AbortSignal.timeout(15000),
            headers: {
              "Content-Type": "application/json",
              "X-CSRF-Token": csrf,
              Accept: "application/json"
            },
            body: JSON.stringify({
              client_company_id: this.companyIdValue,
              client_user_id: this.userIdValue,
              evidence_uuid: ev.evidence_uuid,
              operation_id: ev.operation_id,
              kind: ev.kind,
              signed_blob_id: ev.signed_blob_id
            })
          })
          if (res.status === 401 || res.type === "opaqueredirect") {
            this.showSessionExpired()
            transientFailure = true
            break
          }
          if (res.ok) {
            const data = await res.json()
            if (!data.id || (data.evidence_uuid && data.evidence_uuid !== ev.evidence_uuid)) throw new Error("Confirmación de evidencia inválida")
            await OfflineDB.removeEvidence(ev.evidence_uuid)
          } else if ([404, 409, 422].includes(res.status)) {
            const data = await res.json().catch(() => ({}))
            if (data.code === "session_changed") {
              this.lockForAccountChange()
              break
            }
            if (data.code === "blob_not_found") {
              delete ev.signed_blob_id
              await OfflineDB.enqueueEvidence(ev)
              retryExpiredBlobs = true
            } else {
              this.showError(data.error || "No se pudo subir una evidencia adjunta.")
              await OfflineDB.rejectEvidence(ev, data.error || "Evidencia rechazada")
            }
          } else {
            this.showTransientSyncError(`Error al subir evidencia (${res.status}). Se reintentará automáticamente.`)
            transientFailure = true
            break
          }
        } catch (error) {
          if (error.message.includes("Status: 422")) {
            this.showError("El archivo no cumple con el formato o el tamaño permitido.")
            await OfflineDB.rejectEvidence(ev, "Formato o tamaño no permitido")
            continue
          }
          this.showTransientSyncError("Error de red al subir evidencia. Se reintentará automáticamente.")
          transientFailure = true
          break
        }
      }

      const remainingEvidence = await OfflineDB.listEvidences()
      let resolvedCount = 0
      for (const id of resolvedIds) {
        if (!remainingEvidence.some((ev) => ev.operation_id === id)) {
          const resolved = ops.find((op) => op.operation_id === id)
          try {
            if (resolved) {
              await this.refreshAndCompleteOperation(resolved)
              resolvedCount++
            }
          } catch (_error) {
            transientFailure = true
          }
        }
      }

      await this.updatePendingBadge()
      if (resolvedCount && !(await OfflineDB.listOperations()).some((op) => op.sync_state === "rejected") &&
          !remainingEvidence.some((ev) => ev.sync_state === "rejected")) this.dismissError()
      if (this.transientSyncMessage && !transientFailure && !retryExpiredBlobs &&
          !(await OfflineDB.listOperations()).some((op) => op.sync_state === "rejected") &&
          !remainingEvidence.some((ev) => ev.sync_state === "rejected")) {
        if (this.errorMessageTarget.textContent === this.transientSyncMessage) this.dismissError()
        this.transientSyncMessage = null
      }
      await this.loadRoutes()
    } finally {
      let newOperations = false
      if (!transientFailure && this.active) {
        try {
          newOperations = (await OfflineDB.listOperations()).some((op) => !initialIds.has(op.operation_id) && !["rejected", "superseded"].includes(op.sync_state))
        } catch (_error) {
          transientFailure = true
        }
      }
      this.syncing = false
      if ((transientFailure || retryExpiredBlobs) && this.active && !this.accountChanged && navigator.onLine) {
        this.retryTimer = setTimeout(() => this.syncNow(), this.retryDelay)
        this.retryDelay = Math.min(this.retryDelay * 2, 60000)
      } else if (!transientFailure) {
        this.retryDelay = 1000
        if (this.active && (this.syncRequested || newOperations)) this.retryTimer = setTimeout(() => this.syncNow(), 0)
      }
    }
  }

  async refreshAndCompleteOperation(op, serverDate) {
    const date = serverDate || await OfflineDB.findOperationDate(op)
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date || "")) throw new Error("No se pudo identificar la jornada")
    const url = new URL(this.todayUrlValue, window.location.origin)
    url.searchParams.set("date", date)
    const response = await fetch(url, { headers: { Accept: "application/json" }, cache: "no-store", redirect: "manual", signal: AbortSignal.timeout(15000) })
    if (response.status === 401 || response.type === "opaqueredirect") {
      this.showSessionExpired()
      throw new Error("Sesión vencida")
    }
    if (!response.ok) throw new Error("No se pudo actualizar la jornada")
    const snapshot = await response.json()
    if (!this.identityMatches(snapshot)) {
      this.lockForAccountChange()
      throw new Error("Cambió la cuenta")
    }
    if (snapshot.date !== date || this.accountChanged || !this.active) throw new Error("La jornada no coincide")
    // Invalidar lecturas que pudieron empezar antes de la confirmación.
    this.loadGeneration++
    await OfflineDB.commitSyncedSnapshot(date, snapshot, op.operation_id,
      (fresh, remaining) => this.mergeOperationsIntoSnapshot(fresh, remaining))
    this.loadGeneration++
  }

  uploadEvidenceDirectly(evidence) {
    const file = new File([evidence.blob], evidence.filename, {
      type: evidence.blob.type || "application/octet-stream"
    })

    return new Promise((resolve, reject) => {
      const upload = new DirectUpload(file, this.directUploadUrlValue)
      upload.create((error, blob) => {
        if (error) {
          reject(new Error(error))
        } else {
          resolve(blob.signed_id)
        }
      })
    })
  }

  showTransientSyncError(message) {
    this.transientSyncMessage = message
    this.showError(message)
  }

  showError(message) {
    if (!this.hasErrorBannerTarget || !this.hasErrorMessageTarget) return
    this.errorMessageTarget.textContent = message
    this.errorBannerTarget.hidden = false
  }

  dismissError() {
    if (!this.hasErrorBannerTarget) return
    this.errorBannerTarget.hidden = true
  }

  async updatePendingBadge() {
    const ops = await OfflineDB.listOperations()
    const evs = await OfflineDB.listEvidences()
    const resolutions = await OfflineDB.listResolutions()
    const resolved = new Set(resolutions.map((item) => item.operation_id))
    const rejectedOps = ops.filter((op) => op.sync_state === "rejected" && !resolved.has(op.operation_id))
    this.syncIssues = [ ...await Promise.all(rejectedOps.map(async (op) => {
      const date = await OfflineDB.findOperationDate(op)
      const snapshot = date && await OfflineDB.loadSnapshot(date)
      const stop = snapshot?.routes?.flatMap((route) => route.stops || []).find((item) => Number(item.id) === Number(op.payload?.stop_id))
      return { date, customer_name: stop?.customer_name, error_message: op.error_message }
    })), ...resolutions ]
    const rejected = ops.filter((item) => item.sync_state === "rejected").length + evs.filter((item) => item.sync_state === "rejected").length
    const pending = ops.filter((item) => !["rejected", "superseded"].includes(item.sync_state)).length + evs.filter((item) => item.sync_state !== "rejected").length
    if (this.hasPendingBadgeTarget) {
      this.pendingBadgeTarget.textContent = rejected > 0 ? `Atención (${rejected})` : pending > 0 ? `Sin confirmar (${pending})` : navigator.onLine ? "Al día" : "Sin conexión"
    }
    if (this.section === "issues") this.renderRoutes()
  }

  identityMatches(payload) {
    return Number(payload.company_id) === this.companyIdValue && Number(payload.user_id) === this.userIdValue &&
      payload.business_type === this.businessTypeValue
  }

  isWaterDelivery() {
    return this.snapshot?.business_type === "water_delivery"
  }

  showSessionExpired() {
    this.showError("La sesión venció. Ingresá nuevamente con la misma cuenta para sincronizar los registros guardados.")
    if (this.hasLoginLinkTarget) this.loginLinkTarget.hidden = false
  }

  async verifyIdentity() {
    try {
      const response = await fetch(this.todayUrlValue, { headers: { Accept: "application/json" }, cache: "no-store", redirect: "manual", signal: AbortSignal.timeout(15000) })
      if (response.status === 401 || response.type === "opaqueredirect") {
        this.showSessionExpired()
        return false
      }
      if (!response.ok) return false
      if (!this.identityMatches(await response.json())) {
        this.lockForAccountChange()
        return false
      }
      return true
    } catch (_error) {
      return false
    }
  }

  async refreshOfflineCsrf() {
    try {
      const url = new URL("/repartidor/hoy", window.location.origin)
      url.searchParams.set("date", this.dateValue)
      const response = await fetch(url, { cache: "no-store", redirect: "manual", signal: AbortSignal.timeout(15000) })
      if (response.status === 401 || response.type === "opaqueredirect") { this.showSessionExpired(); return false }
      if (!response.ok) return false
      const doc = new DOMParser().parseFromString(await response.text(), "text/html")
      const root = doc.querySelector('[data-controller="driver-pwa"]')
      const token = doc.querySelector('meta[name="csrf-token"]')?.content
      // La navegación puede volver a recibir el shell si la conexión cayó después de verificar identidad.
      if (root && Number(root.dataset.driverPwaCompanyIdValue) === 0) return false
      if (!root || Number(root.dataset.driverPwaCompanyIdValue) !== this.companyIdValue ||
          Number(root.dataset.driverPwaUserIdValue) !== this.userIdValue) {
        this.lockForAccountChange()
        return false
      }
      if (!token) return !this.csrfRequired()
      let meta = document.querySelector('meta[name="csrf-token"]')
      if (!meta) { meta = document.createElement("meta"); meta.name = "csrf-token"; document.head.append(meta) }
      meta.content = token
      return true
    } catch (_) { return false }
  }

  csrfRequired() {
    return document.querySelector('meta[name="driver-csrf-required"]')?.content === "true"
  }

  lockForAccountChange() {
    this.accountChanged = true
    this.snapshot = null
    if (this.hasDriverNameTarget) this.driverNameTarget.textContent = ""
    if (this.hasCompanyDateTarget) this.companyDateTarget.textContent = ""
    if (this.hasCloseDialogTarget && this.closeDialogTarget.open) this.closeDialogTarget.close()
    this.closeDialogTarget.querySelector("form")?.reset()
    if (this.hasDynamicWaterTarget) this.dynamicWaterTarget.innerHTML = ""
    this.routesContainerTarget.innerHTML = "<div class='rh-card p-6'>Cambió la sesión. Ingresá nuevamente con tu cuenta para ver tus recorridos.</div>"
    this.showError("Cambió la cuenta. Los registros locales de la cuenta anterior no se enviarán con esta sesión.")
  }

  async reviewRejectedClosure(event) {
    if (!this.isOperationalDate()) return
    const selected = this.findStop(Number(event.currentTarget.dataset.stopId))
    if (!selected || selected.status !== "pending") return
    if (!this.isWaterDelivery()) {
      const stopId = Number(event.currentTarget.dataset.stopId)
      const rejected = (await OfflineDB.listOperations()).find((op) =>
        op.action_type === "close_stop" && op.sync_state === "rejected" && Number(op.payload.stop_id) === stopId
      )
      if (!rejected) return
      const newId = generateUuid()
      const date = this.dateValue
      await OfflineDB.enqueueClosure({ ...rejected, date, operation_id: newId, sync_state: undefined, error_message: undefined, created_at: Date.now() }, [], rejected.operation_id,
        (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))
      if (this.dateValue === date) await this.loadRoutes()
      await this.updatePendingBadge()
      if (navigator.onLine) this.syncNow()
      return
    }
    if (!navigator.onLine) {
      this.showError("Conectate para revisar el cierre rechazado con los datos actuales de la visita.")
      return
    }
    const stopId = Number(event.currentTarget.dataset.stopId)
    const rejected = (await OfflineDB.listOperations()).find((op) =>
      op.action_type === "close_stop" && op.sync_state === "rejected" && Number(op.payload.stop_id) === stopId
    )
    if (!rejected) return
    if (rejected.payload?.payload_version === 3 || Array.isArray(rejected.payload?.product_lines)) {
      this.showError("Este cierre contiene productos que esta versión no puede editar. Pedí revisión a administración; los datos y evidencias siguen guardados.")
      return
    }
    await this.loadRoutes()
    const stop = this.findStop(stopId)
    if (!stop || stop.status !== "pending") {
      this.showError("La visita ya cambió de estado. Pedí a administración que concilie este cierre.")
      return
    }
    this.openCloseModalForStop(stopId)
    const payload = rejected.payload
    this.revisingOperationId = rejected.operation_id
    this.statusInputTarget.value = payload.status
    this.failureReasonTarget.value = payload.failure_reason || "absent"
    this.syncClosureSelects()
    this.rescheduleDateTarget.value = payload.rescheduled_to_date || ""
    this.waterDelivered20Target.value = payload.water_delivered_20l || 0
    this.waterDelivered12Target.value = payload.water_delivered_12l || 0
    this.waterReturned20Target.value = payload.water_returned_20l || 0
    this.waterReturned12Target.value = payload.water_returned_12l || 0
    this.waterPending20Target.value = payload.water_pending_20l || 0
    this.waterPending12Target.value = payload.water_pending_12l || 0
    this.waterCashTarget.value = payload.payments?.cash || ""
    this.waterTransferTarget.value = payload.payments?.transfer || ""
    this.waterTransferReferenceTarget.value = payload.transfer_reference || ""
    this.waterOverpaymentConfirmTarget.checked = payload.overpayment_confirmed === true
    this.waterOverpaymentReasonTarget.value = payload.overpayment_reason || ""
    this.driverNotesTarget.value = payload.driver_notes || ""
    this.receiverNameTarget.value = payload.receiver_name || ""
    this.renderWaterProducts(stop)
    this.toggleClosureFields()
  }

  async beforeLogout(event) {
    event.preventDefault()
    if (!navigator.onLine) {
      this.showError("Conectate para cerrar la sesión de forma segura.")
      return
    }
    if (navigator.onLine) await this.syncNow()
    const pending = (await OfflineDB.listOperations()).length + (await OfflineDB.listEvidences()).length
    if (pending > 0) {
      this.showError(`Hay ${pending} registro(s) sin confirmar o que requieren atención. Sincronizá o pedí ayuda antes de cerrar sesión.`)
      return
    }
    try {
      if (this.element.dataset.offlineShell === "true") {
        const token = document.querySelector('meta[name="csrf-token"]')?.content
        if (!token && this.csrfRequired()) { this.showSessionExpired(); return }
        if (token) {
          const input = document.createElement("input")
          input.type = "hidden"
          input.name = "authenticity_token"
          input.value = token
          event.target.append(input)
        }
      }
      this.accountChanged = true
      this.logoutChannel?.postMessage({ type: "logout", companyId: this.companyIdValue, userId: this.userIdValue })
      await OfflineDB.clearIdentity()
      localStorage.removeItem("rutahoy:offline-context")
      this.lockForAccountChange()
      event.target.submit()
    } catch (error) {
      this.accountChanged = false
      this.showError(error.message)
    }
  }

  findStop(stopId) {
    if (!this.snapshot) return null
    for (const r of this.snapshot.routes || []) {
      const found = (r.stops || []).find((s) => s.id === stopId)
      if (found) return found
    }
    return null
  }

  captureQuickPosition() {
    if (!("geolocation" in navigator)) return Promise.resolve(null)
    return new Promise((resolve) => {
      const timer = setTimeout(() => resolve(null), 2000)
      navigator.geolocation.getCurrentPosition(
        (pos) => {
          clearTimeout(timer)
          resolve({ lat: pos.coords.latitude, lon: pos.coords.longitude })
        },
        () => {
          clearTimeout(timer)
          resolve(null)
        },
        { maximumAge: 60000, timeout: 1800, enableHighAccuracy: false }
      )
    })
  }

  esc(t) {
    return String(t ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]))
  }
}
