import { Controller } from "@hotwired/stimulus"
import { DirectUpload } from "@rails/activestorage"
import { OfflineDB, generateUuid } from "lib/offline_db"
import { compressImageFile } from "lib/image_compressor"
import { syncStyledSelect } from "lib/styled_select"
import { operationalDateIsCurrent } from "lib/operational_date"

const MAX_EVIDENCE_FILE_SIZE = 10 * 1024 * 1024
const ALLOWED_EVIDENCE_TYPES = ["image/jpeg", "image/png", "image/webp", "application/pdf"]
const ROUTE_COLORS = ["#245fd8", "#187653", "#9b6315", "#8b4bc4"]
const COMPLETED_STATUSES = ["visited", "delivered", "no_purchase", "partially_delivered", "not_delivered", "rescheduled"]
const SUCCESS_STATUSES = ["visited", "delivered", "no_purchase", "partially_delivered"]
const MAP_PADDING = { top: 48, right: 80, bottom: 240, left: 48 }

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

function displayMoney(value) {
  const number = Number(value)
  return Number.isFinite(number) ? number.toLocaleString("es-AR", { maximumFractionDigits: 2 }) : "—"
}

function waterSaleCents(stop, quantities = stop) {
  return BigInt(quantities.water_delivered_20l || 0) * moneyToCents(stop.water_unit_price_20l || 0) +
    BigInt(quantities.water_delivered_12l || 0) * moneyToCents(stop.water_unit_price_12l || 0)
}

export default class extends Controller {
  static targets = [
    "statusBanner", "avatar", "dateInput", "dateLabel", "dateToday", "errorBanner", "errorMessage", "loginLink", "pendingBadge", "routesContainer", "driverName", "companyDate",
    "closeDialog", "closeTitle", "stopId", "statusInput", "waterDetails", "paymentDetails", "receiverBox", "closureSubmit",
    "failureBox", "failureReason", "partialBox", "pendingPackages", "pendingMerchandise", "rescheduleBox", "rescheduleDate",
    "collectedAmount", "paymentMethod", "collectionException", "collectionExceptionConfirm", "collectionExceptionReason", "receiverName", "driverNotes", "attachmentsInput",
    "waterBox", "waterPending", "waterDelivered20", "waterDelivered12", "waterReturned20", "waterReturned12",
    "waterAddProduct", "dynamicWater", "legacyWater", "waterSaleTotal", "waterPartialBox", "waterPending20", "waterPending12", "genericCollectionBox", "waterAccountSummary", "waterCash", "waterTransfer", "waterTransferReference", "waterOverpaymentReason", "waterOverpaymentConfirm",
    "opportunityDialog", "opportunitySearch", "opportunityCustomers", "opportunityForm", "opportunityCustomerName", "opportunityProducts", "opportunityDate", "opportunityNotes", "opportunityRoute", "opportunityPayment", "opportunityReturns", "opportunityCash", "opportunityTransfer", "opportunityReference", "opportunityWarning", "opportunityLoadWarning", "opportunitySubmit",
    "collectionDialog", "collectionSearch", "collectionCustomers", "collectionForm", "collectionCustomerName", "collectionBalance", "collectionRoute", "collectionCash", "collectionTransfer", "collectionReference", "collectionReceiptBox", "collectionReceipt", "collectionSubmit",
    "newCustomerAction", "newCustomerDialog", "newCustomerFields", "newCustomerName", "newCustomerStreet", "newCustomerNumber", "newCustomerLocality", "newCustomerPhone", "newCustomerDetails", "newCustomerNotes", "newCustomerLocationStatus", "newCustomerMatches", "newCustomerNext", "newCustomerResult", "newCustomerSchedule", "newCustomerWeekday", "newCustomerInterval", "newCustomerFooter", "newCustomerSubmit",
    "loadDialog", "loadRoute", "loadContents", "loadReplenishment", "loadItems", "loadKind", "loadOrigin", "loadReason", "loadSubmit", "loadWarning"
  ]
  static values = {
    companyId: Number,
    companyName: String,
    shortName: String,
    userId: Number,
    businessType: String,
    date: String,
    operationalDate: String,
    timeZone: String,
    todayUrl: String,
    syncUrl: String,
    directUploadUrl: String,
    opportunitiesUrl: String,
    customerLocationUrl: String
  }

  async connect() {
    const connectionGeneration = this.connectionGeneration = (this.connectionGeneration || 0) + 1
    const currentConnection = () => this.active && this.connectionGeneration === connectionGeneration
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
    this.showSearch = false
    this.bulkSelection = new Set()
    this.bulkVersions = new Map()
    this.bulkModeOpen = false
    this.stopSearch = ""
    this.selectedStopId = null
    this.routePositionId = this.loadRoutePosition()
    this.explicitResolvedStopId = null
    this.syncing = false
    this.opportunityCatalog = await OfflineDB.loadOpportunityCatalog()
    if (!currentConnection()) return
    if (this.opportunityCatalog && !this.opportunityIdentityMatches(this.opportunityCatalog)) this.opportunityCatalog = null
    await this.mergeLocalCustomers()
    if (!currentConnection()) return
    this.opportunityCustomer = null
    this.collectionCustomer = null
    this.collectionResult = null
    this.opportunityMode = "order"
    this.retryDelay = 1000
    this.accountChanged = false
    let previousBrand
    try { previousBrand = JSON.parse(localStorage.getItem("rutahoy:offline-context")) } catch (_) {}
    this.logoUrl = this.element.dataset.offlineShell === "true" ? previousBrand?.logoUrl : this.element.querySelector(".driver-brand img")?.getAttribute("src")
    this.offlineLogoData = previousBrand?.companyId === this.companyIdValue &&
      previousBrand?.userId === this.userIdValue && previousBrand?.logoUrl === this.logoUrl ? previousBrand.logoData : null
    this.cachingOfflineLogo = false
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
    this.beforePageCache = () => {
      this.lockForAccountChange()
      this.destroyMap()
      this.backToStops()
      this.closeAddMenu()
      this.element.querySelectorAll("dialog[open]").forEach((dialog) => dialog.close())
    }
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
      this.loadOpportunityCatalog()
      this.syncNow()
    }
    this.onOffline = () => { this.updateNetworkStatus(); this.updatePendingBadge() }
    window.addEventListener("online", this.onOnline)
    window.addEventListener("offline", this.onOffline)

    this.updateNetworkStatus()
    const legacyPendingCount = await OfflineDB.legacyPendingCount()
    if (!currentConnection()) return
    if (legacyPendingCount > 0) {
      this.accountChanged = true
      this.routesContainerTarget.innerHTML = "<div class='rh-card p-6'>Hay cierres de una versión anterior sin dueño verificable. Contactá a soporte antes de seguir usando este navegador.</div>"
      this.showError("No se borraron las operaciones anteriores. Soporte debe conciliarlas antes de continuar.")
      return
    }
    await this.loadRoutes()
    if (!currentConnection()) return
    if (navigator.onLine) await this.loadOpportunityCatalog()
    if (!currentConnection()) return
    await this.updatePendingBadge()
    if (!currentConnection()) return
    if (navigator.onLine) this.syncNow()
  }

  disconnect() {
    this.active = false
    this.connectionGeneration = (this.connectionGeneration || 0) + 1
    this.dismissUndoVisit()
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
      if (this.transientSyncMessage && this.errorMessageTarget.textContent === this.transientSyncMessage) this.dismissError()
    }
  }

  updateDateControls() {
    if (!this.hasDateInputTarget) return
    this.dateInputTarget.value = this.dateValue
    this.dateLabelTarget.textContent = this.dateValue === this.operationalDateValue ? `Hoy, ${this.formatDate(this.dateValue)}` : this.formatDate(this.dateValue)
    this.dateTodayTarget.hidden = !this.operationalDateValue || this.dateValue === this.operationalDateValue
    this.dateInputTarget.disabled = this.accountChanged
    this.dateTodayTarget.disabled = this.accountChanged
  }

  goToday() { this.changeDate(this.operationalDateValue) }
  selectDate(event) { this.changeDate(event.currentTarget.value) }

  async changeDate(date) {
    this.dateSelectionGeneration++
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || date === this.dateValue || this.accountChanged) {
      this.updateDateControls()
      return
    }
    this.dateValue = date
    this.closeAddMenu()
    this.dismissUndoVisit()
    this.bulkSelection.clear()
    this.bulkVersions.clear()
    this.bulkModeOpen = false
    this.snapshot = null
    this.selectedStopId = null
    this.routePositionId = this.loadRoutePosition()
    this.explicitResolvedStopId = null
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
        companyName: this.companyNameValue, shortName: this.shortNameValue,
        logoUrl: this.logoUrl, logoData: this.offlineLogoData || null,
        userId: this.userIdValue, businessType: this.businessTypeValue, date, operationalDate: this.operationalDateValue, timeZone: this.timeZoneValue }))
      if (!this.offlineLogoData && !this.cachingOfflineLogo && navigator.onLine && this.element.dataset.offlineShell !== "true") this.cacheOfflineLogo()
    } catch (_error) {
      this.showError("No se pudo guardar la jornada para reabrirla sin conexión.")
    }
  }

  async cacheOfflineLogo() {
    const image = this.element.querySelector(".driver-brand img")
    if (!image || !this.logoUrl || this.logoUrl === "/icon.png") return
    this.cachingOfflineLogo = true
    try {
      await image.decode()
      if (this.accountChanged) return
      const canvas = document.createElement("canvas")
      canvas.width = image.naturalWidth
      canvas.height = image.naturalHeight
      canvas.getContext("2d").drawImage(image, 0, 0)
      this.offlineLogoData = canvas.toDataURL("image/png")
      const context = JSON.parse(localStorage.getItem("rutahoy:offline-context"))
      if (context?.companyId === this.companyIdValue && context?.userId === this.userIdValue) {
        context.logoData = this.offlineLogoData
        localStorage.setItem("rutahoy:offline-context", JSON.stringify(context))
      }
    } catch (_) {
      // El nombre comercial sigue disponible sin conexión si falla la imagen.
    } finally {
      this.cachingOfflineLogo = false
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
    if (this.snapshot) this.refreshVisibleRoutes()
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
      (this.businessTypeValue !== "water_delivery" || cached.snapshot_version === 3)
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
      this.refreshVisibleRoutes()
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
          this.refreshVisibleRoutes()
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
      this.renderRoutes()
    }
  }

  async mergePendingIntoSnapshot(snapshot) {
    for (const route of snapshot.routes || []) {
      if (!route.load_confirmed) continue
      route.load = structuredClone(route.load_confirmed)
      delete route.load_confirmed
      delete route.load_projected_operations
    }
    return this.mergeOperationsIntoSnapshot(snapshot, await OfflineDB.listOperations())
  }

  opportunityIdentityMatches(catalog) {
    return Number(catalog.company_id) === this.companyIdValue && Number(catalog.user_id) === this.userIdValue
  }

  async loadOpportunityCatalog() {
    if (!navigator.onLine || !this.opportunitiesUrlValue || this.accountChanged || this.businessTypeValue !== "water_delivery") return
    try {
      const headers = { Accept: "application/json" }
      if (this.opportunityCatalog?._etag) headers["If-None-Match"] = this.opportunityCatalog._etag
      const response = await fetch(this.opportunitiesUrlValue, { headers,
        cache: "no-store", redirect: "manual", signal: AbortSignal.timeout(15000) })
      if (response.status === 304) return
      if (response.status === 403) {
        this.opportunityCatalog = null
        await OfflineDB.saveOpportunityCatalog(null)
        if (this.active) this.renderRoutes()
        return
      }
      if (response.status === 401 || response.type === "opaqueredirect") return this.showSessionExpired()
      if (!response.ok) return
      const catalog = await response.json()
      if (!this.opportunityIdentityMatches(catalog)) return this.lockForAccountChange()
      catalog._etag = response.headers.get("ETag")
      this.opportunityCatalog = catalog
      await OfflineDB.saveOpportunityCatalog(catalog)
      await this.mergeLocalCustomers()
      if (this.active) {
        this.renderRoutes()
        this.refreshDetailAvailability()
      }
    } catch (_error) {
      // El catálogo autorizado guardado sigue disponible sin conexión.
    }
  }

  async openOpportunity() {
    if (this.snapshot?.visit_only) return
    if (!this.opportunityCatalog && navigator.onLine) await this.loadOpportunityCatalog()
    const permissions = this.opportunityCatalog?.permissions
    if (!permissions?.orders && !permissions?.sales) return this.showError("Conectate para descargar clientes y precios autorizados.")
    this.opportunityMode = permissions.orders ? "order" : "sale"
    this.opportunityCustomer = null
    this.commercialSelection = null
    this.opportunityDialogTarget.querySelector("form").reset()
    this.opportunityFormTarget.hidden = true
    this.opportunitySearchTarget.value = ""
    this.opportunityCustomersTarget.innerHTML = ""
    this.opportunityDateTarget.value = this.dateValue >= this.operationalDateValue ? this.dateValue : this.operationalDateValue
    this.updateOpportunityMode()
    this.opportunityDialogTarget.showModal()
    this.newCustomerActionTarget.hidden = !permissions.customers
    this.opportunitySearchTarget.focus()
  }

  closeOpportunity() { this.opportunityDialogTarget.close() }

  localCustomerFromOperation(op) {
    const payload = op.payload || {}
    const locality = this.opportunityCatalog?.localities?.find((item) => item.id === Number(payload.locality_id))
    const address = [[payload.street, payload.street_number].filter(Boolean).join(" "), locality?.name].filter(Boolean).join(", ")
    return { id: `local:${op.operation_id}`, creation_operation_id: op.operation_id, created_by_driver: true,
      name: payload.name?.trim() || address, phone: payload.phone,
      address,
      account_opening_known: !this.snapshot?.visit_only, account_balance: this.snapshot?.visit_only ? null : "0", pending_transfers: this.snapshot?.visit_only ? null : "0",
      special_prices: {}, pending_visits: [] }
  }

  async mergeLocalCustomers() {
    if (!this.opportunityCatalog) return
    const pending = (await OfflineDB.listOperations()).filter((op) => op.action_type === "create_customer" &&
      !["rejected", "superseded"].includes(op.sync_state))
    this.opportunityCatalog.customers = this.opportunityCatalog.customers.filter((item) => !String(item.id).startsWith("local:"))
    this.opportunityCatalog.customers.push(...pending.map((op) => this.localCustomerFromOperation(op)))
  }

  openNewCustomer() {
    if (!this.opportunityCatalog?.permissions?.customers) return this.showError("El alta de clientes no está habilitada.")
    const permissions = this.opportunityCatalog.permissions
    this.closeOpportunity()
    this.newCustomerDialogTarget.querySelector("form").reset()
    this.newCustomerCoordinates = null
    this.newCustomer = null
    this.resolvingCustomerOp = null
    this.newCustomerSubmitTarget.textContent = "Guardar cliente"
    this.newCustomerFieldsTarget.hidden = false
    this.newCustomerNextTarget.hidden = true
    this.newCustomerFooterTarget.hidden = false
    this.newCustomerScheduleTarget.hidden = true
    this.newCustomerLocationStatusTarget.textContent = "Podés guardar sin ubicación. Se buscará automáticamente al sincronizar."
    this.newCustomerLocalityTarget.innerHTML = '<option value="">Elegí una localidad</option>' +
      (this.opportunityCatalog.localities || []).map((item) => `<option value="${item.id}">${this.esc(item.name)}</option>`).join("")
    let preferredLocality = ""
    try { preferredLocality = localStorage.getItem(`rutahoy:driver-locality:${this.companyIdValue}:${this.userIdValue}`) || "" } catch (_error) { /* Preferencia opcional. */ }
    this.newCustomerLocalityTarget.value = preferredLocality && [...this.newCustomerLocalityTarget.options].some((option) => option.value === preferredLocality) ?
      preferredLocality : String(this.opportunityCatalog.default_locality_id || "")
    const scheduleChoice = this.newCustomerDialogTarget.querySelector("[data-new-customer-schedule-choice]")
    scheduleChoice.hidden = !permissions.recurrence
    scheduleChoice.open = false
    const weekday = new Date(`${this.operationalDateValue}T12:00:00`).getDay() || 7
    this.newCustomerWeekdayTarget.value = String(weekday)
    scheduleChoice.querySelector("[data-new-customer-day-hint]").textContent = `Sugerencia: hoy (${["", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"][weekday]}). Elegí los días para agregarlos.`
    const drivers = this.opportunityCatalog.drivers?.length ? this.opportunityCatalog.drivers :
      [{ id: this.userIdValue, name: this.snapshot?.driver_name || "Repartidor actual" }]
    const driverSelect = scheduleChoice.querySelector("[data-new-customer-driver]")
    driverSelect.innerHTML = drivers.map((driver) => `<option value="${driver.id}">${this.esc(driver.name)}</option>`).join("")
    driverSelect.value = String(this.userIdValue)
    this.newCustomerNextTarget.querySelector('[data-new-customer-next="sale"]').hidden = !this.opportunityCatalog.permissions.sales
    this.newCustomerNextTarget.querySelector('[data-new-customer-next="order"]').hidden = !this.opportunityCatalog.permissions.orders
    this.newCustomerNextTarget.querySelector('[data-new-customer-next="schedule"]').hidden = !this.opportunityCatalog.permissions.recurrence
    this.newCustomerNextTarget.querySelector('[data-new-customer-next="visit"]').hidden = !(this.snapshot?.routes || []).some((route) => ["published", "in_progress"].includes(route.status))
    this.newCustomerDialogTarget.showModal()
    this.newCustomerLocalityTarget.focus()
  }

  closeNewCustomer() { this.newCustomerDialogTarget.close() }

  showNewCustomerMatches(event) {
    if (event?.currentTarget === this.newCustomerLocalityTarget && this.newCustomerLocalityTarget.value) {
      try { localStorage.setItem(`rutahoy:driver-locality:${this.companyIdValue}:${this.userIdValue}`, this.newCustomerLocalityTarget.value) } catch (_error) { /* Preferencia opcional. */ }
    }
    if ([this.newCustomerStreetTarget, this.newCustomerNumberTarget, this.newCustomerLocalityTarget].includes(event?.currentTarget)) {
      this.newCustomerCoordinates = null
      this.newCustomerLocationStatusTarget.textContent = "Podés guardar sin ubicación. Se buscará automáticamente al sincronizar."
    }
    const name = this.newCustomerNameTarget.value.trim().toLocaleLowerCase("es-AR")
    const phone = this.newCustomerPhoneTarget.value.replace(/\D/g, "")
    const street = `${this.newCustomerStreetTarget.value} ${this.newCustomerNumberTarget.value}`.trim().toLocaleLowerCase("es-AR")
    const matches = (this.opportunityCatalog?.customers || []).filter((item) => {
      if (this.resolvingCustomerOp && String(item.id).startsWith("local:")) return false
      const existingPhone = (item.phone || "").replace(/\D/g, "")
      return phone.length >= 6 && existingPhone === phone || name.length >= 4 && item.name.toLocaleLowerCase("es-AR").includes(name) ||
        street.length >= 6 && item.address.toLocaleLowerCase("es-AR").includes(street)
    }).slice(0, 5)
    this.newCustomerMatchesTarget.innerHTML = matches.length ? '<strong class="text-[12px]">¿Ya existe?</strong>' +
      matches.map((item) => `<button type="button" data-customer-match-id="${this.esc(String(item.id))}" data-action="driver-pwa#selectNewCustomerMatch"><strong>${this.esc(item.name)}</strong><small>${this.esc(item.address)}</small></button>`).join("") : ""
  }

  async selectNewCustomerMatch(event) {
    const id = event.currentTarget.dataset.customerMatchId
    if (this.resolvingCustomerOp) {
      if (String(id).startsWith("local:")) return this.showError("Esperá a que se confirme el otro cliente antes de usarlo.")
      try {
        await OfflineDB.resolveRejectedCustomer(this.resolvingCustomerOp.operation_id, Number(id))
        this.resolvingCustomerOp = null
        this.closeNewCustomer()
        await this.updatePendingBadge()
        if (navigator.onLine) this.syncNow()
      } catch (_error) { this.showError("No se pudo vincular el cliente. Los datos siguen guardados.") }
      return
    }
    if (this.snapshot?.visit_only) {
      this.newCustomer = this.opportunityCatalog.customers.find((item) => String(item.id) === String(id))
      if (!this.newCustomer) return
      this.newCustomerFieldsTarget.hidden = true
      this.newCustomerNextTarget.hidden = false
      this.newCustomerFooterTarget.hidden = true
      this.newCustomerResultTarget.textContent = `${this.newCustomer.name} · Ya existe en Clientes.`
      return
    }
    this.closeNewCustomer()
    await this.openOpportunity()
    this.selectOpportunityCustomerById(id)
  }

  locateNewCustomer() {
    if (!navigator.geolocation) return this.showError("Este dispositivo no ofrece ubicación GPS.")
    const address = [this.newCustomerStreetTarget.value, this.newCustomerNumberTarget.value,
      this.newCustomerLocalityTarget.value].join("|")
    this.newCustomerLocationStatusTarget.textContent = "Esperando permiso de ubicación…"
    navigator.geolocation.getCurrentPosition((position) => {
      if (!this.newCustomerDialogTarget.open || address !== [this.newCustomerStreetTarget.value,
        this.newCustomerNumberTarget.value, this.newCustomerLocalityTarget.value].join("|")) return
      if (!Number.isFinite(position.coords.accuracy) || position.coords.accuracy > 15) {
        this.newCustomerCoordinates = null
        this.newCustomerLocationStatusTarget.textContent = "La señal GPS no alcanza para ubicar este domicilio. Lo buscaremos al sincronizar."
        return
      }
      this.newCustomerCoordinates = { latitude: position.coords.latitude, longitude: position.coords.longitude,
        gps_accuracy_meters: position.coords.accuracy }
      this.newCustomerLocationStatusTarget.textContent = "Ubicación GPS guardada para este cliente."
    }, () => { this.newCustomerLocationStatusTarget.textContent = "No se obtuvo la ubicación. Podés guardar el cliente igual." },
    { enableHighAccuracy: true, timeout: 10000, maximumAge: 30000 })
  }

  async submitNewCustomer(event) {
    event.preventDefault()
    if (this.newCustomerSubmitting) return
    if (!this.opportunityCatalog?.permissions?.customers || !this.operationalDateIsCurrent()) {
      return this.showError("Conectate para validar el alta de clientes.")
    }
    const operationId = generateUuid()
    const scheduleChoice = this.newCustomerDialogTarget.querySelector("[data-new-customer-schedule-choice]")
    const weekdays = this.opportunityCatalog.permissions.recurrence ?
      [...scheduleChoice.querySelectorAll("[data-new-customer-weekday]:checked")].map((input) => Number(input.value)) : []
    const payload = { name: this.newCustomerNameTarget.value.trim(), street: this.newCustomerStreetTarget.value.trim(),
      street_number: this.newCustomerNumberTarget.value.trim() || null, locality_id: Number(this.newCustomerLocalityTarget.value),
      phone: this.newCustomerPhoneTarget.value.trim() || null, address_details: this.newCustomerDetailsTarget.value.trim() || null,
      notes: this.newCustomerNotesTarget.value.trim() || null, ...this.newCustomerCoordinates,
      duplicate_confirmed: !!this.resolvingCustomerOp }
    if (!payload.street || !payload.locality_id) return this.showError("Completá calle y localidad.")
    this.newCustomerSubmitting = true
    this.newCustomerSubmitTarget.disabled = true
    try {
      const operation = { operation_id: operationId, action_type: "create_customer", date: this.operationalDateValue,
        client_recorded_at: new Date().toISOString(), payload, created_at: Date.now() }
      if (this.resolvingCustomerOp) {
        await OfflineDB.resolveRejectedCustomer(this.resolvingCustomerOp.operation_id, null, operation)
        this.resolvingCustomerOp = null
        this.closeNewCustomer()
        await this.mergeLocalCustomers()
        await this.updatePendingBadge()
        if (navigator.onLine) this.syncNow()
        return
      }
      await OfflineDB.enqueueOperation(operation)
      this.newCustomer = this.localCustomerFromOperation(operation)
      this.opportunityCatalog.customers.push(this.newCustomer)
      this.newCustomerFieldsTarget.hidden = true
      this.newCustomerNextTarget.hidden = false
      this.newCustomerFooterTarget.hidden = true
      this.newCustomerResultTarget.textContent = `${payload.name || payload.street} · Guardado en el teléfono, pendiente de sincronización.`
      if (weekdays.length) {
        const driverId = Number(scheduleChoice.querySelector("[data-new-customer-driver]").value)
        const intervalWeeks = Number(scheduleChoice.querySelector("[data-new-customer-frequency]").value)
        let saved = 0
        for (const weekday of weekdays) {
          try {
            await OfflineDB.enqueueOperation({ operation_id: generateUuid(), action_type: "create_schedule",
              date: this.operationalDateValue, client_recorded_at: new Date().toISOString(), created_at: Date.now(),
              payload: { customer_id: this.newCustomer.id, customer_creation_operation_id: operationId,
                weekday, interval_weeks: intervalWeeks, starts_on: this.operationalDateValue, usual_driver_id: driverId } })
            saved++
          } catch (_error) {
            this.showError(`Cliente guardado. ${saved} ${saved === 1 ? "día recurrente guardado" : "días recurrentes guardados"}; revisá los demás antes de cerrar.`)
            break
          }
        }
        if (saved === weekdays.length) {
          this.newCustomerResultTarget.textContent += ` ${saved} ${saved === 1 ? "día recurrente guardado" : "días recurrentes guardados"}.`
          this.newCustomerNextTarget.querySelector('[data-new-customer-next="schedule"]').hidden = true
        }
      }
      await this.updatePendingBadge()
      if (navigator.onLine) this.syncNow()
    } catch (_error) { this.showError("No se pudo guardar el cliente en el teléfono. Revisá el almacenamiento disponible.") }
    finally { this.newCustomerSubmitting = false; this.newCustomerSubmitTarget.disabled = false }
  }

  async continueNewCustomer(event) {
    const mode = event.currentTarget.dataset.newCustomerNext
    if (mode === "schedule") { this.newCustomerScheduleTarget.hidden = false; return }
    const id = this.newCustomer?.id
    this.closeNewCustomer()
    await this.openOpportunity()
    this.opportunityMode = mode
    this.selectOpportunityCustomerById(id)
    this.updateOpportunityMode()
  }

  async saveNewCustomerSchedule() {
    if (!this.newCustomer) return
    const operation = { operation_id: generateUuid(), action_type: "create_schedule", date: this.operationalDateValue,
      client_recorded_at: new Date().toISOString(), created_at: Date.now(),
      payload: { customer_id: this.newCustomer.id, customer_creation_operation_id: this.newCustomer.creation_operation_id,
        weekday: Number(this.newCustomerWeekdayTarget.value), interval_weeks: Number(this.newCustomerIntervalTarget.value),
        starts_on: this.operationalDateValue } }
    try {
      await OfflineDB.enqueueOperation(operation)
      this.closeNewCustomer()
      await this.updatePendingBadge()
      if (navigator.onLine) this.syncNow()
    } catch (_error) { this.showError("No se pudo guardar la recurrencia en el teléfono.") }
  }

  async saveNewCustomerVisit() {
    const route = (this.snapshot?.routes || []).find((item) => ["published", "in_progress"].includes(item.status))
    if (!this.newCustomer || !route || !this.isOperationalDate()) return
    const operation = { operation_id: generateUuid(), action_type: "create_visit", date: this.operationalDateValue,
      client_recorded_at: new Date().toISOString(), created_at: Date.now(),
      payload: { customer_id: this.newCustomer.id, customer_creation_operation_id: this.newCustomer.creation_operation_id,
        delivery_route_id: route.id, scheduled_date: this.operationalDateValue } }
    try {
      await OfflineDB.enqueueOperation(operation)
      this.closeNewCustomer()
      this.showSavedNotice("Visita puntual guardada en el teléfono. Aparecerá en el recorrido al sincronizar.")
      await this.updatePendingBadge()
      if (navigator.onLine) this.syncNow()
    } catch (_error) { this.showError("No se pudo guardar la visita en el teléfono.") }
  }

  async resolveCustomerConflict(event) {
    const op = (this.pendingOperations || []).find((item) => item.operation_id === event.currentTarget.dataset.customerOperationId)
    if (!op || op.action_type !== "create_customer" || !op.payload?.duplicate_candidate_ids?.length) return
    if (navigator.onLine) await this.loadOpportunityCatalog()
    this.openNewCustomer()
    this.resolvingCustomerOp = op
    this.newCustomerNameTarget.value = op.payload.name || ""
    this.newCustomerStreetTarget.value = op.payload.street || ""
    this.newCustomerNumberTarget.value = op.payload.street_number || ""
    this.newCustomerLocalityTarget.value = String(op.payload.locality_id || "")
    this.newCustomerPhoneTarget.value = op.payload.phone || ""
    this.newCustomerDetailsTarget.value = op.payload.address_details || ""
    this.newCustomerNotesTarget.value = op.payload.notes || ""
    this.newCustomerCoordinates = op.payload.latitude && op.payload.longitude ?
      { latitude: op.payload.latitude, longitude: op.payload.longitude } : null
    this.newCustomerSubmitTarget.textContent = "Crear de todos modos"
    this.showNewCustomerMatches()
  }

  async openCollection(event) {
    if (this.snapshot?.visit_only) return
    if (!this.opportunityCatalog && navigator.onLine) await this.loadOpportunityCatalog()
    if (!this.opportunityCatalog?.permissions?.collections) return this.showError("Conectate para descargar clientes y saldos autorizados.")
    this.collectionResult = null
    this.collectionCustomer = null
    this.collectionDialogTarget.querySelector("form").reset()
    this.collectionFormTarget.hidden = true
    this.collectionCustomersTarget.innerHTML = ""
    const routes = (this.snapshot?.routes || []).filter((route) => ["published", "in_progress", "completed"].includes(route.status))
    if (!this.isOperationalDate() || !routes.length) return this.showError("Necesitás una ruta asignada de la jornada para rendir el cobro.")
    this.collectionRouteTarget.innerHTML = routes.map((route, index) =>
      '<option value="' + route.id + '">' + this.esc(route.name || "Ruta " + (index + 1)) + '</option>').join("")
    this.collectionRouteTarget.closest("label").style.display = routes.length === 1 ? "none" : ""
    const routeId = event?.currentTarget?.dataset?.collectionRouteId
    if (routeId && routes.some((route) => String(route.id) === routeId)) this.collectionRouteTarget.value = routeId
    this.collectionDialogTarget.showModal()
    const customerId = Number(event?.currentTarget?.dataset?.collectionCustomerId)
    if (customerId) this.selectCollectionCustomerById(customerId)
    else this.collectionSearchTarget.focus()
  }

  closeCollection() { this.collectionDialogTarget.close() }

  searchCollectionCustomers() {
    const query = this.collectionSearchTarget.value.trim().toLocaleLowerCase("es-AR")
    if (!query) {
      this.collectionCustomersTarget.innerHTML = '<p class="text-[12px]" style="color:var(--muted)">Escribí para buscar un cliente.</p>'
      return
    }
    const matches = (this.opportunityCatalog?.customers || []).filter((customer) =>
      [customer.name, customer.phone, customer.address].some((value) => String(value || "").toLocaleLowerCase("es-AR").includes(query))).slice(0, 20)
    this.collectionCustomersTarget.innerHTML = matches.length ? matches.map((customer) =>
      '<button type="button" data-collection-customer-id="' + customer.id + '" data-action="driver-pwa#selectCollectionCustomer"><strong>' +
      this.esc(customer.name) + '</strong><small>' + this.esc(customer.address) + '</small></button>').join("") :
      '<p class="text-[12px]">No encontramos clientes con esa búsqueda.</p>'
  }

  selectCollectionCustomer(event) {
    this.selectCollectionCustomerById(Number(event.currentTarget.dataset.collectionCustomerId))
  }

  selectCollectionCustomerById(id) {
    this.collectionCustomer = this.opportunityCatalog.customers.find((customer) => customer.id === id)
    if (!this.collectionCustomer) return this.showError("El cliente ya no está disponible.")
    this.collectionCustomersTarget.innerHTML = ""
    this.collectionFormTarget.hidden = false
    this.collectionCustomerNameTarget.innerHTML = '<strong>' + this.esc(this.collectionCustomer.name) + '</strong><div>' +
      this.esc(this.collectionCustomer.address) + '</div><button type="button" class="btn-link mt-1" data-action="driver-pwa#changeCollectionCustomer">Cambiar cliente</button>'
    this.refreshCollectionBalance()
  }

  changeCollectionCustomer() {
    this.collectionCustomer = null
    this.collectionFormTarget.hidden = true
    this.searchCollectionCustomers()
    this.collectionSearchTarget.focus()
  }

  collectionAvailableCents() {
    if (!this.collectionCustomer?.account_opening_known) return null
    let localPayments = 0n
    let localSales = 0n
    try {
      for (const op of this.pendingOperations || []) {
        if (["rejected", "superseded"].includes(op.sync_state)) continue
        const payload = op.payload || {}
        let stop = null
        if (["close_stop", "confirm_visit", "reopen_visit"].includes(op.action_type)) {
          stop = (this.snapshot?.routes || []).flatMap((route) => route.stops || [])
            .find((item) => item.id === Number(payload.stop_id))
        }
        const customerId = stop?.customer_id || payload.customer_id
        if (Number(customerId) !== this.collectionCustomer.id) continue
        if (op.action_type === "create_sale") {
          localSales += (payload.products || []).reduce((sum, item) =>
            sum + BigInt(item.quantity) * moneyToCents(item.unit_price), 0n)
        } else if (op.action_type === "close_stop") {
          if (Array.isArray(payload.product_lines)) {
            localSales += payload.product_lines.reduce((sum, line) =>
              sum + BigInt(line.delivered_quantity || 0) * moneyToCents(line.unit_price), 0n)
          } else if (stop) {
            localSales += waterSaleCents(stop, payload)
          } else if (Number(payload.water_delivered_20l || 0) || Number(payload.water_delivered_12l || 0)) {
            return null
          }
        }
        if (["create_sale", "close_stop", "collect_payment"].includes(op.action_type)) {
          localPayments += moneyToCents(payload.payments?.cash || 0) + moneyToCents(payload.payments?.transfer || 0)
        }
      }
      return { confirmed: moneyToCents(this.collectionCustomer.account_balance),
        transfers: moneyToCents(this.collectionCustomer.pending_transfers), localPayments, localSales }
    } catch (_error) { return null }
  }

  refreshCollectionBalance() {
    const values = this.collectionAvailableCents()
    if (!values) {
      this.collectionBalanceTarget.textContent = this.collectionCustomer?.account_opening_known ?
        "No se puede calcular el saldo local. Sincronizá la jornada antes de cobrar." :
        "Saldo sin confirmar. Conectate y pedí revisión a administración."
      return
    }
    const available = values.confirmed - values.transfers + values.localSales - values.localPayments
    this.collectionBalanceTarget.textContent = "Saldo confirmado: $" + centsToMoney(values.confirmed) +
      " · Transferencias a confirmar: $" + centsToMoney(values.transfers) +
      " · Ventas guardadas en el teléfono: $" + centsToMoney(values.localSales) +
      " · Cobros guardados en el teléfono: $" + centsToMoney(values.localPayments) +
      " · Disponible estimado: $" + centsToMoney(available > 0n ? available : 0n)
    this.collectionReceiptBoxTarget.hidden = !(Number(this.collectionTransferTarget.value) > 0)
  }

  async submitCollection(event) {
    event.preventDefault()
    if (this.collectionSubmitting || !this.collectionCustomer) return
    const values = this.collectionAvailableCents()
    if (!values) return this.showError("El saldo del cliente no está confirmado.")
    let cash, transfer
    try {
      cash = moneyToCents(this.collectionCashTarget.value || 0)
      transfer = moneyToCents(this.collectionTransferTarget.value || 0)
    } catch (_error) { return this.showError("Ingresá importes válidos con hasta dos decimales.") }
    const available = values.confirmed - values.transfers + values.localSales - values.localPayments
    if (cash < 0n || transfer < 0n || cash + transfer <= 0n || cash + transfer > available) {
      return this.showError("El cobro debe ser positivo y no superar la deuda disponible.")
    }
    const receipt = this.collectionReceiptTarget.files[0]
    if (receipt && (transfer <= 0n || !ALLOWED_EVIDENCE_TYPES.includes(receipt.type) ||
      receipt.size < 1 || receipt.size > MAX_EVIDENCE_FILE_SIZE)) {
      return this.showError("El comprobante debe acompañar una transferencia y ser una imagen o PDF de hasta 10 MB.")
    }
    const routeId = Number(this.collectionRouteTarget.value)
    const route = (this.snapshot?.routes || []).find((item) => item.id === routeId)
    if (!route || !this.isOperationalDate()) return this.showError("Conectate para validar la jornada del cobro.")
    this.collectionSubmitting = true
    this.collectionSubmitTarget.disabled = true
    try {
      const operation = { operation_id: generateUuid(), action_type: "collect_payment",
        date: route.scheduled_date || this.operationalDateValue, client_recorded_at: new Date().toISOString(),
        payload: { customer_id: this.collectionCustomer.id, delivery_route_id: routeId,
          scheduled_date: route.scheduled_date || this.operationalDateValue,
          payments: { cash: centsToMoney(cash), transfer: centsToMoney(transfer) },
          reference: this.collectionReferenceTarget.value.trim() || null }, created_at: Date.now() }
      const attachments = receipt ? [{ evidence_uuid: generateUuid(), operation_id: operation.operation_id,
        kind: "payment_receipt", date: operation.date, filename: receipt.name, blob: receipt }] : []
      await OfflineDB.enqueueClosure(operation, attachments, null, null)
      this.pendingOpportunities = [ ...(this.pendingOpportunities || []), operation ]
      this.closeCollection()
      await this.updatePendingBadge()
      if (this.section === "stops") this.renderRoutes()
      if (navigator.onLine) this.syncNow()
    } catch (_error) {
      this.showError("No se pudo guardar el cobro en el teléfono. Revisá el almacenamiento disponible.")
    } finally {
      this.collectionSubmitting = false
      this.collectionSubmitTarget.disabled = false
    }
  }

  changeOpportunityMode(event) {
    const mode = event.currentTarget.dataset.opportunityMode
    if (!(mode === "order" ? this.opportunityCatalog?.permissions?.orders : this.opportunityCatalog?.permissions?.sales)) return
    this.opportunityMode = mode
    this.updateOpportunityMode()
  }

  updateOpportunityMode() {
    const sale = this.opportunityMode === "sale"
    this.opportunityDialogTarget.querySelectorAll("[data-opportunity-mode]").forEach((button) => {
      button.hidden = !(button.dataset.opportunityMode === "order" ? this.opportunityCatalog?.permissions?.orders : this.opportunityCatalog?.permissions?.sales)
      button.setAttribute("aria-pressed", String(button.dataset.opportunityMode === this.opportunityMode))
    })
    this.opportunityDateTarget.value = sale ? this.operationalDateValue : this.opportunityDateTarget.value || this.operationalDateValue
    this.opportunityDateTarget.min = this.operationalDateValue
    this.opportunityDateTarget.readOnly = sale
    this.opportunityDateTarget.style.pointerEvents = sale ? "none" : ""
    this.opportunityDateTarget.closest("label").style.display = sale ? "none" : ""
    this.opportunityReturnsTarget.hidden = !sale
    this.opportunityPaymentTarget.hidden = !sale
    this.opportunitySubmitTarget.textContent = sale ? "Registrar venta" : "Guardar pedido"
    const routeSelect = this.opportunityRouteTarget.querySelector("select")
    const routes = (this.snapshot?.routes || []).filter((route) => ["published", "in_progress", "completed"].includes(route.status))
    routeSelect.innerHTML = routes.map((route) => `<option value="${route.id}">${this.esc(route.name)}</option>`).join("")
    this.opportunityRouteTarget.hidden = !sale || routes.length === 1
    this.refreshOpportunityWarning()
    if (this.opportunityCustomer) this.refreshOpportunityPayment()
  }

  searchOpportunityCustomers() {
    const query = this.opportunitySearchTarget.value.trim().toLocaleLowerCase("es-AR")
    if (!query) {
      this.opportunityCustomersTarget.innerHTML = '<p class="text-[12px]" style="color:var(--muted)">Escribí para buscar un cliente existente.</p>'
      return
    }
    const matches = (this.opportunityCatalog?.customers || []).filter((customer) =>
      `${customer.name} ${customer.phone || ""} ${customer.address}`.toLocaleLowerCase("es-AR").includes(query)).slice(0, 20)
    this.opportunityCustomersTarget.innerHTML = matches.length ? matches.map((customer) =>
      `<button type="button" data-opportunity-customer-id="${customer.id}" data-action="driver-pwa#selectOpportunityCustomer"><strong>${this.esc(customer.name)}</strong><small>${this.esc(customer.address)}</small></button>`).join("") :
      '<p class="text-[12px]">No encontramos ese cliente. Podés crear uno nuevo si tenés permiso.</p>'
  }

  selectOpportunityCustomer(event) {
    this.selectOpportunityCustomerById(event.currentTarget.dataset.opportunityCustomerId)
  }

  selectOpportunityCustomerById(id) {
    this.opportunityCustomer = this.opportunityCatalog.customers.find((item) => String(item.id) === String(id))
    if (!this.opportunityCustomer) return
    this.newCustomerActionTarget.hidden = true
    this.opportunityCustomersTarget.innerHTML = ""
    this.opportunityFormTarget.hidden = false
    this.opportunityCustomerNameTarget.innerHTML = `<strong>${this.esc(this.opportunityCustomer.name)}</strong><div>${this.esc(this.opportunityCustomer.address)}</div><button type="button" class="btn-link mt-1" data-action="driver-pwa#changeOpportunityCustomer">Cambiar cliente</button>`
    this.renderOpportunityProducts()
    this.renderOpportunityReturns()
    this.updateOpportunityMode()
  }

  changeOpportunityCustomer() {
    this.opportunityCustomer = null
    this.opportunityFormTarget.hidden = true
    this.newCustomerActionTarget.hidden = !this.opportunityCatalog?.permissions?.customers
    this.searchOpportunityCustomers()
    this.opportunitySearchTarget.focus()
  }

  opportunityPrice(product) {
    return product.price
  }

  renderOpportunityProducts() {
    this.opportunityProductsTarget.innerHTML = (this.opportunityCatalog?.products || []).map((product) => {
      const price = this.opportunityPrice(product)
      return `<label class="driver-opportunity-product"><span><strong>${this.esc(product.name)}</strong><small>${price == null ? "Precio sin configurar" : `$${displayMoney(price)} · ${this.esc(product.sale_unit)}`}</small></span><input type="number" min="0" step="1" inputmode="numeric" value="0" aria-label="Cantidad de ${this.esc(product.name)}" data-opportunity-product-id="${product.id}" data-action="input->driver-pwa#refreshOpportunityPayment" ${price == null ? "disabled" : ""}></label>`
    }).join("")
  }

  renderOpportunityReturns() {
    this.opportunityReturnsTarget.innerHTML = `<strong class="text-[13px]">Envases devueltos</strong>${(this.opportunityCatalog?.container_types || []).map((type) => {
      return `<label class="driver-opportunity-product"><span><strong>${this.esc(type.name)}</strong></span><input type="number" min="0" step="1" inputmode="numeric" value="0" aria-label="${this.esc(type.name)} devueltos" data-opportunity-return-id="${type.id}"></label>`
    }).join("")}`
  }

  refreshOpportunityWarning() {
    if (!this.opportunityCustomer) return
    const date = this.opportunityDateTarget.value
    const pending = this.opportunityCustomer.pending_visits?.find((visit) => visit.date === date)
    const local = (this.pendingOpportunities || []).find((op) => op.payload?.customer_id === this.opportunityCustomer.id && op.payload?.scheduled_date === date && op.sync_state !== "rejected")
    const warning = pending ? `Ya hay una visita pendiente para esta fecha.${pending.own_route && this.findStop(pending.id) ? ` <button type="button" class="btn-link" data-existing-stop-id="${pending.id}" data-action="driver-pwa#useExistingOpportunityVisit">Usar visita</button>` : " Consultala con administración."}` :
      local ? "Ya guardaste una operación para este cliente y fecha; está pendiente de sincronización." : ""
    this.opportunityWarningTarget.innerHTML = warning
    this.opportunityWarningTarget.hidden = !warning
  }

  useExistingOpportunityVisit(event) {
    const id = Number(event.currentTarget.dataset.existingStopId)
    this.closeOpportunity()
    this.selectedStopId = id
    this.showStopSheet()
  }

  refreshOpportunityPayment() {
    if (!this.opportunityCustomer) return
    const entries = this.selectedOpportunityProducts()
    const routeId = Number(this.opportunityRouteTarget.querySelector("select")?.value)
    const shortages = this.loadShortages(routeId, entries.map((item) => [item.product_id, item.quantity]))
    this.opportunityLoadWarningTarget.hidden = this.opportunityMode !== "sale" || !shortages.length
    this.opportunityLoadWarningTarget.textContent = shortages.length ? this.loadShortageMessage(shortages) : ""
    let sale = 0n
    try { sale = entries.reduce((total, item) => total + BigInt(item.quantity) * moneyToCents(item.unit_price), 0n) } catch (_error) { return }
    const account = this.opportunityPaymentTarget.querySelector("[data-opportunity-account]")
    if (!this.opportunityCustomer.account_opening_known) {
      account.textContent = "Saldo sin confirmar. Conectate y pedí revisión antes de vender."
      return
    }
    const balance = moneyToCents(this.opportunityCustomer.account_balance || 0)
    const pending = moneyToCents(this.opportunityCustomer.pending_transfers || 0)
    account.textContent = `Venta: $${centsToMoney(sale)} · Saldo: $${centsToMoney(balance)} · Transferencias pendientes: $${centsToMoney(pending)}`
    const extra = this.opportunityPaymentTarget.querySelector("[data-opportunity-overpayment]")
    try {
      const paid = moneyToCents(this.opportunityCashTarget.value || 0) + moneyToCents(this.opportunityTransferTarget.value || 0)
      extra.hidden = paid <= (balance + sale - pending > 0n ? balance + sale - pending : 0n)
    } catch (_error) { extra.hidden = true }
  }

  selectedOpportunityProducts() {
    return Array.from(this.opportunityProductsTarget.querySelectorAll("[data-opportunity-product-id]"))
      .filter((input) => Number(input.value) > 0).map((input) => {
        const product = this.opportunityCatalog.products.find((item) => item.id === Number(input.dataset.opportunityProductId))
        return { product_id: product.id, quantity: Number(input.value), unit_price: this.opportunityPrice(product) }
      })
  }

  async submitOpportunity(event) {
    event.preventDefault()
    if (this.opportunitySubmitting || !this.opportunityCustomer) return
    const sale = this.opportunityMode === "sale"
    const date = this.opportunityDateTarget.value
    if (!this.operationalDateIsCurrent() || !date || date < this.operationalDateValue || sale && date !== this.operationalDateValue) {
      return this.showError("Conectate para validar la jornada y la fecha de entrega.")
    }
    const existing = this.opportunityCustomer.pending_visits?.some((visit) => visit.date === date) ||
      (await OfflineDB.listOperations()).some((op) => ["create_order", "create_sale"].includes(op.action_type) && op.sync_state !== "rejected" && op.payload?.customer_id === this.opportunityCustomer.id && op.payload?.scheduled_date === date)
    if (existing) return this.showError("Ya hay una visita u operación pendiente para ese cliente y fecha. Usá la visita existente.")
    const products = this.selectedOpportunityProducts()
    if (!products.length || products.some((item) => !Number.isSafeInteger(item.quantity) || item.quantity <= 0 || item.unit_price == null)) {
      return this.showError("Elegí productos con precio confirmado y cantidades enteras positivas.")
    }
    const payload = { customer_id: this.opportunityCustomer.id,
      customer_creation_operation_id: this.opportunityCustomer.creation_operation_id || null,
      scheduled_date: date, products,
      notes: this.opportunityNotesTarget.value.trim() || null }
    if (this.commercialSelection?.customer_id === this.opportunityCustomer.id) {
      payload.commercial_opportunity_id = this.commercialSelection.id
      payload.commercial_source_signature = this.commercialSelection.source_signature
    }
    if (sale) {
      const routeId = Number(this.opportunityRouteTarget.querySelector("select").value)
      if (!routeId || !this.opportunityCustomer.account_opening_known) return this.showError("Necesitás una ruta activa y un saldo confirmado para entregar ahora.")
      const shortages = this.loadShortages(routeId, products.map((item) => [item.product_id, item.quantity]))
      if (this.snapshot?.load_control_mode === "strict" && shortages.length) return this.showError(this.loadShortageMessage(shortages))
      const returns = Array.from(this.opportunityReturnsTarget.querySelectorAll("[data-opportunity-return-id]"))
        .filter((input) => Number(input.value) > 0).map((input) => ({ container_type_id: Number(input.dataset.opportunityReturnId), quantity: Number(input.value) }))
      if (returns.some((item) => !Number.isSafeInteger(item.quantity) || item.quantity < 0)) return this.showError("Revisá los envases devueltos.")
      try {
        const cash = moneyToCents(this.opportunityCashTarget.value || 0)
        const transfer = moneyToCents(this.opportunityTransferTarget.value || 0)
        if (cash < 0n || transfer < 0n) throw new Error("Importe inválido")
      } catch (_error) { return this.showError("Revisá los importes cobrados.") }
      const extra = this.opportunityPaymentTarget.querySelector("[data-opportunity-overpayment]")
      const confirm = this.opportunityPaymentTarget.querySelector("[data-opportunity-overpayment-confirm]")
      const reason = this.opportunityPaymentTarget.querySelector("[data-opportunity-overpayment-reason]")
      if (!extra.hidden && (!confirm.checked || !reason.value.trim())) return this.showError("Confirmá el cobro adicional e indicá el motivo.")
      Object.assign(payload, { delivery_route_id: routeId, container_returns: returns,
        payments: { cash: this.opportunityCashTarget.value || "0", transfer: this.opportunityTransferTarget.value || "0" },
        transfer_reference: this.opportunityReferenceTarget.value.trim() || null,
        overpayment_confirmed: !extra.hidden && confirm.checked, overpayment_reason: reason.value.trim() || null })
    }
    this.opportunitySubmitting = true
    this.opportunitySubmitTarget.disabled = true
    try {
      const operation = { operation_id: generateUuid(), action_type: sale ? "create_sale" : "create_order",
        date: this.operationalDateValue, client_recorded_at: new Date().toISOString(), payload, created_at: Date.now() }
      await OfflineDB.enqueueOperation(operation)
      if (sale && this.snapshot) this.projectPendingLoad(this.snapshot, operation)
      this.pendingOpportunities = [ ...(this.pendingOpportunities || []), operation ]
      this.closeOpportunity()
      await this.updatePendingBadge()
      if (this.section === "stops") this.renderRoutes()
      if (navigator.onLine) this.syncNow()
    } catch (_error) {
      this.showError("No se pudo guardar la operación en el teléfono. Revisá el almacenamiento disponible.")
    } finally {
      this.opportunitySubmitting = false
      this.opportunitySubmitTarget.disabled = false
    }
  }

  mergeOperationsIntoSnapshot(snapshot, pendingOps) {
    snapshot.local_revisit_ids ||= []
    pendingOps.forEach((op) => {
      if (op.sync_state === "superseded") return
      if (op.sync_state === "rejected") {
        if (op.action_type === "close_stop") {
          snapshot.routes.forEach((route) => {
            const stop = route.stops.find((item) => Number(item.id) === Number(op.payload.stop_id))
            if (stop) {
              stop.pending_sync = false
              stop.sync_error = op.error_message || "Operación rechazada"
            }
          })
        }
        return
      }
      this.projectPendingLoad(snapshot, op)
      if (op.action_type === "confirm_visit") {
        const stop = snapshot.routes.flatMap((route) => route.stops).find((item) => Number(item.id) === Number(op.payload.stop_id))
        if (stop?.status === "pending") {
          stop.status = "visited"
          stop.completed_at = op.client_recorded_at
          stop.pending_sync = true
          stop.postponed_at = null
          stop.postponement_reason = null
          stop.postponement_time = null
        }
      } else if (op.action_type === "reopen_visit") {
        const route = snapshot.routes.find((item) => item.stops.some((stop) => Number(stop.id) === Number(op.payload.stop_id)))
        const stop = route?.stops.find((item) => Number(item.id) === Number(op.payload.stop_id))
        if (stop && ["visited", "no_purchase"].includes(stop.status)) {
          stop.status = "pending"
          stop.pending_sync = true
          stop.completed_at = null
          if (route.status === "completed") route.status = "in_progress"
        }
      } else if (op.action_type === "postpone_stop") {
        if (snapshot.local_revisit_ids.includes(op.operation_id)) return
        const route = snapshot.routes.find((item) => item.stops.some((stop) => Number(stop.id) === Number(op.payload.stop_id)))
        const stop = route?.stops.find((item) => Number(item.id) === Number(op.payload.stop_id))
        if (stop?.status === "pending") {
          snapshot.local_revisit_ids.push(op.operation_id)
          stop.postponed_at = op.client_recorded_at || new Date(op.created_at).toISOString()
          stop.postponement_reason = op.payload.reason || null
          stop.postponement_time = op.payload.suggested_time || null
          stop.postponement_count = Number(stop.postponement_count || 0) + 1
          stop.postponement_pending = true
          stop.position = Math.max(...route.stops.map((item) => Number(item.position || 0))) + 1
          route.stops.sort((a, b) => Number(a.position) - Number(b.position) || Number(a.id) - Number(b.id))
        }
      } else if (op.action_type === "cancel_postponement") {
        snapshot.local_revisit_cancel_ids ||= []
        if (snapshot.local_revisit_cancel_ids.includes(op.operation_id)) return
        const route = snapshot.routes.find((item) => item.stops.some((stop) => Number(stop.id) === Number(op.payload.stop_id)))
        const stop = route?.stops.find((item) => Number(item.id) === Number(op.payload.stop_id))
        if (stop?.status === "pending" && stop.postponed_at) {
          snapshot.local_revisit_cancel_ids.push(op.operation_id)
          stop.position = op.payload.before_position
          stop.postponed_at = op.payload.before_postponed_at || null
          stop.postponement_reason = op.payload.before_postponement_reason || null
          stop.postponement_time = op.payload.before_postponement_time || null
          stop.postponement_count = op.payload.before_postponement_count
          stop.postponement_pending = true
          stop.pending_sync = true
          route.stops.sort((a, b) => Number(a.position) - Number(b.position) || Number(a.id) - Number(b.id))
        }
      } else if (op.action_type === "close_stop") {
        const p = op.payload
        if (snapshot.business_type === "water_delivery" && (p.payload_version === 3 || Array.isArray(p.product_lines))) {
          snapshot.routes.forEach((route) => {
            const stop = route.stops.find((item) => Number(item.id) === Number(p.stop_id))
            if (stop) {
              this.applyLocalDynamicOperation(snapshot, stop, p, op.operation_id)
              stop.postponed_at = null
              stop.postponement_reason = null
              stop.postponement_time = null
              stop.postponement_pending = false
              stop.pending_sync = true
            }
          })
          return
        }
        if (snapshot.business_type === "water_delivery") this.applyLocalWaterOperation(snapshot, p, op.operation_id)
        snapshot.routes.forEach((r) => {
          const stop = r.stops.find((s) => s.id === p.stop_id)
          if (stop) {
            stop.status = p.status
            stop.postponed_at = null
            stop.postponement_reason = null
            stop.postponement_time = null
            stop.postponement_pending = false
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

  projectPendingLoad(snapshot, op) {
    if (snapshot.load_control_mode === "off") return
    if (!["replenish_load", "close_stop", "create_sale"].includes(op.action_type)) return
    const payload = op.payload || {}
    const route = (snapshot.routes || []).find((item) => item.id === Number(payload.delivery_route_id) ||
      (op.action_type === "close_stop" && item.stops?.some((stop) => stop.id === Number(payload.stop_id))))
    if (!route?.load) return
    if (!route.load_confirmed) route.load_confirmed = structuredClone(route.load)
    route.load_projected_operations ||= []
    if (route.load_projected_operations.includes(op.operation_id)) return
    route.load_projected_operations.push(op.operation_id)
    route.load.projected = true
    if (op.action_type === "replenish_load") {
      const kind = payload.kind || "replenishment"
      for (const item of payload.items || []) {
        const product = this.loadProductRow(route, Number(item.product_id), snapshot)
        if (!product) continue
        const count = Number(item.quantity || 0)
        if (kind === "replenishment") { product.loaded += count; product.replenished = Number(product.replenished || 0) + count }
        else if (kind === "customer_return") product.recovered_products = Number(product.recovered_products || 0) + count
        else if (["loss", "breakage"].includes(kind)) product.lost += count
        product.available += ["loss", "breakage"].includes(kind) ? -count : count
      }
      return
    }
    if (!["close_stop", "create_sale"].includes(op.action_type)) return
    const stop = route.stops?.find((item) => item.id === Number(payload.stop_id))
    let quantities = []
    if (op.action_type === "create_sale") quantities = (payload.products || []).map((item) =>
      [Number(item.product_id), Number(item.quantity || 0)])
    else if (Array.isArray(payload.product_lines)) quantities = payload.product_lines.map((item) =>
      [Number(item.product_id), Number(item.delivered_quantity || 0)])
    else if (stop) quantities = (stop.dynamic_catalog?.products || []).filter((item) => item.historical_key).map((item) =>
      [item.id, Number(payload[`water_delivered_${item.historical_key.replace("water_", "")}`] || 0)])
    for (const [id, count] of quantities) {
      const product = this.loadProductRow(route, id, snapshot)
      if (!product || !Number.isFinite(count) || count <= 0) continue
      product.delivered += count
      product.available -= count
    }
    const returns = Array.isArray(payload.container_returns) ? payload.container_returns.map((item) =>
      [Number(item.container_type_id), Number(item.quantity || 0)]) :
      (stop?.dynamic_catalog?.products || []).filter((item) => item.historical_key && item.returnable_container_type_id).map((item) =>
        [item.returnable_container_type_id, Number(payload[`water_returned_${item.historical_key.replace("water_", "")}`] || 0)])
    for (const [id, count] of returns) {
      if (!count) continue
      let row = route.load.containers.find((item) => item.id === id)
      if (!row) {
        const type = this.opportunityCatalog?.container_types?.find((item) => item.id === id)
        row = { id, name: type?.name || `Envase #${id}`, loaded: 0, recovered: 0, returned: 0, lost: 0, expected: 0 }
        route.load.containers.push(row)
      }
      row.recovered += count
      row.expected += count
    }
  }

  loadProductRow(route, id, snapshot) {
    let row = route.load.products.find((item) => item.id === id)
    if (row) return row
    const catalog = (snapshot.load_catalog || this.opportunityCatalog?.products || []).find((item) => item.id === id)
    if (!catalog) return null
    row = { id, name: catalog.name, unit: catalog.sale_unit, suggested: 0,
      initial: 0, replenished: 0, loaded: 0, recovered_products: 0, adjusted: 0,
      delivered: 0, returned: 0, lost: 0, available: 0 }
    route.load.products.push(row)
    return row
  }

  openLoad() {
    const routes = (this.snapshot?.routes || []).filter((route) => route.load)
    if (!routes.length) return this.showError("Conectate para descargar la carga de tus rutas.")
    this.loadRouteTarget.innerHTML = routes.map((route) =>
      `<option value="${route.id}">${this.esc(route.name)}</option>`).join("")
    this.loadRouteTarget.closest("label").style.display = routes.length === 1 ? "none" : ""
    this.loadDialogTarget.showModal()
    this.renderLoad()
  }

  closeLoad() { this.loadDialogTarget.close() }

  renderLoad() {
    if (!this.loadDialogTarget.open) return
    const route = (this.snapshot?.routes || []).find((item) => item.id === Number(this.loadRouteTarget.value))
    if (!route?.load) return
    const rows = route.load.products.map((row) => `<div class="rh-card p-3 mb-2 text-[13px]"><strong>${this.esc(row.name)}</strong><div>Cargado ${row.loaded} · Entregado ${row.delivered} · <strong>Disponible ${row.available}</strong></div>${row.recovered_products ? `<small>Devuelto por clientes ${row.recovered_products}</small>` : ""}</div>`).join("")
    const containers = route.load.containers.map((row) => `<div class="text-[13px] py-1">${this.esc(row.name)} · recuperados ${row.recovered} · esperados ${row.expected}</div>`).join("")
    this.loadContentsTarget.innerHTML = `${route.load.projected ? '<p class="text-[12px]" style="color:var(--amber)">Cantidades proyectadas: incluyen operaciones guardadas en este teléfono.</p>' : '<p class="text-[12px]" style="color:var(--muted)">Cantidades confirmadas por el servidor.</p>'}${rows || '<p class="text-[13px]">Todavía no hay mercadería registrada.</p>'}<h3 class="font-bold text-[13px] mt-3">Envases vacíos recuperados</h3>${containers || '<p class="text-[13px]">Sin envases recuperados.</p>'}`
    this.loadReplenishmentTarget.hidden = route.load_reconciled || !this.isOperationalDate()
    const products = (this.snapshot?.load_catalog || []).filter((item) => item.id && item.name)
    this.loadItemsTarget.innerHTML = products.map((item) => `<label class="rh-field"><span>${this.esc(item.name)}</span><input type="number" min="0" step="1" inputmode="numeric" class="rh-input" data-load-product-id="${item.id}" aria-label="Reposición de ${this.esc(item.name)}"></label>`).join("")
  }

  async submitLoadReplenishment(event) {
    event.preventDefault()
    if (this.loadSubmitting) return
    const route = (this.snapshot?.routes || []).find((item) => item.id === Number(this.loadRouteTarget.value))
    if (!route || !this.isOperationalDate()) return this.showError("Conectate para validar la jornada.")
    const items = [...this.loadItemsTarget.querySelectorAll("[data-load-product-id]")].filter((input) => Number(input.value) > 0).map((input) =>
      ({ product_id: Number(input.dataset.loadProductId), quantity: Number(input.value) }))
    if (!items.length || items.some((item) => !Number.isSafeInteger(item.quantity))) return this.showError("Indicá cantidades enteras positivas.")
    const kind = this.loadKindTarget.value
    if (["loss", "breakage"].includes(kind) && !this.loadReasonTarget.value.trim()) return this.showError("Indicá el motivo de la pérdida o rotura.")
    if (!this.loadOriginTarget.value.trim()) return this.showError("Indicá el origen del movimiento.")
    this.loadSubmitting = true
    this.loadSubmitTarget.disabled = true
    try {
      const operation = { operation_id: generateUuid(), action_type: "replenish_load", date: this.dateValue,
        client_recorded_at: new Date().toISOString(), created_at: Date.now(),
        payload: { delivery_route_id: route.id, kind, origin: this.loadOriginTarget.value.trim(),
          reason: this.loadReasonTarget.value.trim() || null, items } }
      await OfflineDB.enqueueClosure(operation, [], null, (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))
      await this.updatePendingBadge()
      this.snapshot = await this.mergePendingIntoSnapshot(await OfflineDB.loadSnapshot(this.dateValue))
      this.renderLoad()
      this.loadReplenishmentTarget.open = false
      if (navigator.onLine) this.syncNow()
    } catch (_error) { this.showError("No se pudo guardar la reposición en el teléfono.") }
    finally { this.loadSubmitting = false; this.loadSubmitTarget.disabled = false }
  }

  applyLocalWaterOperation(snapshot, payload, operationId) {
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
    })
    const deltas = new Map()
    for (const size of [20, 12]) {
      const type = target.dynamic_catalog?.container_types?.find((item) => item.historical_key === `water_${size}l`)
      if (type) deltas.set(type.id, Number(payload[`water_delivered_${size}l`] || 0) - Number(payload[`water_returned_${size}l`] || 0))
    }
    this.projectLocalContainers(snapshot, target.customer_id, deltas, operationId)
  }

  projectLocalContainers(snapshot, customerId, deltas, operationId) {
    snapshot.local_container_operation_ids ||= []
    if (snapshot.local_container_operation_ids.includes(operationId)) return
    snapshot.local_container_operation_ids.push(operationId)
    const customerStops = (snapshot.routes || []).flatMap((route) => route.stops || []).filter((stop) => stop.customer_id === customerId)
    customerStops.forEach((stop) => {
      stop.container_balances ||= []
      deltas.forEach((delta, typeId) => {
        if (!delta) return
        let balance = stop.container_balances.find((item) => Number(item.type_id) === Number(typeId))
        if (!balance) {
          balance = { type_id: typeId, quantity: 0, opening_known: false, needs_review: false }
          stop.container_balances.push(balance)
        }
        balance.quantity += delta
        balance.needs_review ||= balance.opening_known && balance.quantity < 0
      })
      stop.container_projection_provisional = true
    })
  }

  selectSection(event) {
    const section = event.currentTarget.dataset.section
    if (section === "add") return this.toggleAddMenu()
    this.closeAddMenu()
    this.section = section
    this.backToStops()
    this.selectedStopId = null
    this.renderRoutes()
  }

  showMore() {
    this.closeAddMenu()
    this.section = "more"
    this.backToStops()
    this.renderRoutes()
  }

  openMenuSection(event) {
    this.section = event.currentTarget.dataset.section
    if (this.section === "stops") this.showCompleted = true
    this.renderRoutes()
  }

  chooseAddAction(event) {
    this.closeAddMenu()
    const action = event.currentTarget.dataset.addAction
    if (action === "order" || action === "sale") {
      this.openOpportunity().then(() => { this.opportunityMode = action; this.updateOpportunityMode() })
    } else if (action === "customer") this.openNewCustomer()
    else if (action === "collection") this.openCollection()
  }

  toggleAddMenu() {
    const menu = this.element.querySelector("[data-driver-add-menu]")
    if (!menu || !this.addActions?.length) return
    menu.hidden = !menu.hidden
    menu.innerHTML = menu.hidden ? "" : `<div class="driver-add-menu-list">${this.addActions.map(([action, label]) => `<button type="button" data-add-action="${action}" data-action="driver-pwa#chooseAddAction">${label}</button>`).join("")}</div>`
  }

  closeAddMenu() {
    const menu = this.element.querySelector("[data-driver-add-menu]")
    if (menu) { menu.hidden = true; menu.innerHTML = "" }
  }

  showHistory() {
    this.section = "stops"
    this.showCompleted = true
    this.renderRoutes()
    try { this.dateInputTarget.showPicker() }
    catch (_error) { this.dateInputTarget.focus() }
  }

  toggleSearch() {
    this.showSearch = !this.showSearch
    this.bulkSelection.clear()
    this.bulkVersions.clear()
    this.renderRoutes()
    if (this.showSearch) this.routesContainerTarget.querySelector(".driver-search input")?.focus()
  }

  toggleBulk(event) {
    const id = Number(event.currentTarget.dataset.stopId)
    if (event.currentTarget.checked) {
      this.bulkSelection.add(id)
      this.bulkVersions.set(id, this.findStop(id)?.visit_version)
    } else {
      this.bulkSelection.delete(id)
      this.bulkVersions.delete(id)
    }
    this.updateBulkCount()
  }

  toggleBulkMode(event) {
    const opening = event.currentTarget.open
    const firstOpen = opening && !this.bulkModeOpen
    if (firstOpen) {
      this.bulkSelection.clear()
      this.bulkVersions.clear()
      this.visibleBulkStops().forEach((stop) => {
        this.bulkSelection.add(stop.id)
        this.bulkVersions.set(stop.id, stop.visit_version)
      })
    }
    this.bulkModeOpen = opening
    this.renderBulkPanel()
    if (firstOpen) event.currentTarget.scrollIntoView({ behavior: "smooth", block: "start" })
  }

  eligibleBulkStop(stop) {
    return stop?.status === "pending" && !stop.postponed_at && !stop.pending_sync && !stop.sync_error
  }

  visibleBulkStops() {
    const query = this.stopSearch
    return (this.snapshot?.routes || []).flatMap((route) => route.stops || []).filter((stop) =>
      this.eligibleBulkStop(stop) && !this.showRevisitsOnly &&
      (!query || `${stop.customer_name} ${stop.address}`.toLocaleLowerCase("es-AR").includes(query)))
  }

  renderBulkPanel() {
    const panel = this.routesContainerTarget.querySelector("[data-driver-bulk-panel]")
    if (!panel || !this.bulkModeOpen) return
    const visible = this.visibleBulkStops()
    const eligible = new Map(visible.map((stop) => [stop.id, stop.visit_version]))
    let changed = 0
    for (const id of this.bulkSelection) if (!eligible.has(id) || eligible.get(id) !== this.bulkVersions.get(id)) {
      this.bulkSelection.delete(id)
      this.bulkVersions.delete(id)
      changed++
    }
    if (changed) this.showError(`${changed} ${changed === 1 ? "visita cambió" : "visitas cambiaron"} mientras seleccionabas. Revisá los datos antes de volver a incluirlas.`)
    const all = (this.snapshot?.routes || []).flatMap((route) => route.stops || [])
    const review = all.filter((stop) => stop.status === "pending" && !this.eligibleBulkStop(stop)).length
    const revisits = all.filter((stop) => stop.status === "pending" && stop.postponed_at).length
    const issues = all.filter((stop) => stop.sync_error).length
    panel.innerHTML = `<div class="driver-bulk-stats">${visible.length} ${visible.length === 1 ? "visita disponible" : "visitas disponibles"}${revisits ? ` · ${revisits} ${revisits === 1 ? "repaso pendiente" : "repasos pendientes"}` : ""}${issues ? ` · ${issues} para revisar` : ""}</div><p>Desmarcá las visitas que no realizaste.</p><div class="driver-bulk-list">${visible.map((stop) => `<div class="driver-bulk-row"><label><input type="checkbox" class="driver-bulk-check" data-stop-id="${stop.id}" data-action="change->driver-pwa#toggleBulk" ${this.bulkSelection.has(stop.id) ? "checked" : ""}><span><strong>${this.esc(stop.customer_name)}</strong><small>${this.esc(stop.address)}</small></span></label><button type="button" data-stop-id="${stop.id}" data-action="driver-pwa#selectStop">Resolver excepción</button></div>`).join("")}</div>${review ? `<p>${review} ${review === 1 ? "visita requiere" : "visitas requieren"} revisión individual y no se confirmarán acá.</p>` : ""}<button type="button" class="btn-primary" data-driver-bulk-confirm data-action="driver-pwa#confirmBulk"></button>`
    this.updateBulkCount()
  }

  updateBulkCount() {
    const count = this.bulkSelection.size
    const button = this.routesContainerTarget.querySelector("[data-driver-bulk-confirm]")
    if (button) {
      button.textContent = `Confirmar ${count} ${count === 1 ? "visita realizada" : "visitas realizadas"}`
      button.disabled = count === 0
    }
  }

  async confirmBulk(event) {
    if (!this.isOperationalDate() || !this.bulkSelection.size) return this.showError("Seleccioná las visitas que realizaste.")
    const button = event.currentTarget
    button.disabled = true
    let saved = 0
    let skipped = 0
    try {
      for (const id of [...this.bulkSelection]) {
        const stop = this.findStop(id)
        if (!this.eligibleBulkStop(stop) || this.bulkVersions.get(id) !== stop.visit_version) {
          this.bulkSelection.delete(id)
          this.bulkVersions.delete(id)
          skipped++
          continue
        }
        await this.enqueueVisit(stop)
        this.bulkSelection.delete(id)
        this.bulkVersions.delete(id)
        saved++
      }
      this.renderRoutes()
      await this.updatePendingBadge()
      if (saved && !skipped) {
        const remaining = (this.snapshot?.routes || []).some((route) => route.stops.some((stop) => stop.status === "pending"))
        this.showSavedNotice(`${saved} ${saved === 1 ? "visita guardada" : "visitas guardadas"} en el teléfono. ${remaining ? "Las demás siguen pendientes." : "Pendientes de sincronizar."}`)
      }
      if (skipped) this.showError(`${saved} ${saved === 1 ? "visita guardada" : "visitas guardadas"} en el teléfono. ${skipped} cambiaron o ya no se pueden confirmar; revisá la jornada.`)
      if (navigator.onLine) this.syncNow()
    } catch (_error) { this.showError("No se pudieron guardar todas las visitas en el teléfono. Revisá las que siguen seleccionadas.") }
    finally { button.disabled = false }
  }

  async enqueueVisit(stop) {
    const operation = { operation_id: generateUuid(), action_type: "confirm_visit", date: this.dateValue,
      client_recorded_at: new Date().toISOString(), payload: { stop_id: stop.id, visit_version: stop.visit_version,
        revisit_confirmed: !!stop.postponed_at }, created_at: Date.now() }
    await OfflineDB.enqueueOperation(operation, (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))
    this.mergeOperationsIntoSnapshot(this.snapshot, [operation])
    return operation
  }

  async confirmVisit(event) {
    const button = event.currentTarget
    const stop = this.findStop(Number(button.dataset.stopId))
    if (!this.isOperationalDate() || stop?.status !== "pending" || stop.pending_sync || stop.sync_error) return
    button.disabled = true
    try {
      const operation = await this.enqueueVisit(stop)
      this.advanceRoutePosition(stop.id)
      this.backToStops()
      this.renderRoutes()
      await this.updatePendingBadge()
      this.offerUndoVisit(operation)
      if (navigator.onLine) this.syncNow()
    } catch (_error) { this.showError("No se pudo guardar la visita en el teléfono.") }
    finally { button.disabled = false }
  }

  offerUndoVisit(operation) {
    this.undoVisitOperation = operation
    const toast = this.element.querySelector("[data-driver-undo-toast]")
    if (toast) {
      toast.hidden = false
      toast.querySelector("span").textContent = operation.action_type === "postpone_stop" ? "Repaso guardado en el teléfono." : "Visita guardada en el teléfono."
      toast.querySelector("button").hidden = false
    }
    clearTimeout(this.undoVisitTimer)
    this.undoVisitTimer = setTimeout(() => this.dismissUndoVisit(), 10000)
  }

  showSavedNotice(message) {
    this.undoVisitOperation = null
    const toast = this.element.querySelector("[data-driver-undo-toast]")
    if (!toast) return
    toast.hidden = false
    toast.querySelector("span").textContent = message
    toast.querySelector("button").hidden = true
    clearTimeout(this.undoVisitTimer)
    this.undoVisitTimer = setTimeout(() => this.dismissUndoVisit(), 4000)
  }

  dismissUndoVisit() {
    this.undoVisitOperation = null
    clearTimeout(this.undoVisitTimer)
    const toast = this.element.querySelector("[data-driver-undo-toast]")
    if (toast) toast.hidden = true
  }

  async undoVisit() {
    const original = this.undoVisitOperation
    if (!original || !this.isOperationalDate() || original.date !== this.dateValue) return
    const queued = (await OfflineDB.listOperations()).find((op) => op.operation_id === original.operation_id)
    if (queued?.sync_state === "rejected") return this.showError("La visita no se confirmó. Revisá la jornada.")
    if (!queued) await this.loadRoutes()
    const stop = this.findStop(Number(original.payload.stop_id))
    if (original.action_type === "postpone_stop") {
      if (!stop || stop.status !== "pending" || !stop.postponed_at || stop.sync_error) return this.showError("El repaso cambió. Revisá la jornada.")
      const operation = { operation_id: generateUuid(), action_type: "cancel_postponement", date: this.dateValue,
        client_recorded_at: new Date().toISOString(), created_at: Math.max(Date.now(), (queued?.created_at || 0) + 1),
        payload: { stop_id: stop.id, source_operation_id: original.operation_id,
          before_position: original.payload.before_position, before_postponed_at: original.payload.before_postponed_at,
          before_postponement_reason: original.payload.before_postponement_reason,
          before_postponement_time: original.payload.before_postponement_time,
          before_postponement_count: original.payload.before_postponement_count } }
      try {
        await OfflineDB.enqueueOperation(operation, (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))
        this.mergeOperationsIntoSnapshot(this.snapshot, [operation])
        this.dismissUndoVisit()
        this.renderRoutes()
        await this.updatePendingBadge()
        if (navigator.onLine) this.syncNow()
      } catch (_error) { this.showError("No se pudo guardar la corrección en el teléfono.") }
      return
    }
    const undoableNoPurchase = original.action_type === "close_stop" && original.payload.quick_no_purchase === true && stop?.status === "no_purchase"
    if (!stop || !(stop.status === "visited" || undoableNoPurchase) || stop.sync_error) return this.showError("La visita cambió. Revisala antes de corregirla.")
    const operation = { operation_id: generateUuid(), action_type: "reopen_visit", date: this.dateValue,
      client_recorded_at: new Date().toISOString(), created_at: Math.max(Date.now(), (queued?.created_at || 0) + 1),
      payload: { stop_id: stop.id, ...(queued || undoableNoPurchase ?
        { source_operation_id: original.operation_id } : { visit_version: stop.visit_version }) } }
    try {
      await OfflineDB.enqueueOperation(operation, (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))
      this.mergeOperationsIntoSnapshot(this.snapshot, [operation])
      this.dismissUndoVisit()
      this.renderRoutes()
      await this.updatePendingBadge()
      if (navigator.onLine) this.syncNow()
    } catch (_error) { this.showError("No se pudo guardar la corrección en el teléfono.") }
  }

  async reopenVisit(event) {
    const stop = this.findStop(Number(event.currentTarget.dataset.stopId))
    if (!stop || stop.status !== "visited" || stop.pending_sync || !this.isOperationalDate()) return
    const button = event.currentTarget
    button.disabled = true
    try {
      const operation = { operation_id: generateUuid(), action_type: "reopen_visit", date: this.dateValue,
        client_recorded_at: new Date().toISOString(), payload: { stop_id: stop.id, visit_version: stop.visit_version }, created_at: Date.now() }
      await OfflineDB.enqueueOperation(operation, (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))
      this.mergeOperationsIntoSnapshot(this.snapshot, [operation])
      this.backToStops()
      this.renderRoutes()
      await this.updatePendingBadge()
      if (navigator.onLine) this.syncNow()
    } catch (_error) { this.showError("No se pudo guardar la corrección en el teléfono.") }
    finally { button.disabled = false }
  }

  logout() { this.element.querySelector("#driver-logout-form")?.requestSubmit() }

  navigate(event) {
    const stop = this.findStop(Number(event.currentTarget.dataset.stopId))
    if (!stop) return
    this.setRoutePosition(stop.id)
    const preferred = localStorage.getItem("rutahoy:navigation-provider") || "google"
    const url = preferred === "waze" ? stop.waze_url : stop.google_maps_url
    if (url) window.open(url, "_blank", "noopener")
  }

  setNavigationProvider(event) {
    localStorage.setItem("rutahoy:navigation-provider", event.currentTarget.value)
  }

  toggleRevisits() {
    this.showRevisitsOnly = !this.showRevisitsOnly
    this.bulkSelection.clear()
    this.bulkVersions.clear()
    this.renderStopGroups()
    const button = this.routesContainerTarget.querySelector("[data-driver-revisits-toggle]")
    if (button) button.setAttribute("aria-pressed", String(this.showRevisitsOnly))
  }

  searchStops(event) {
    this.stopSearch = event.currentTarget.value.trim().toLocaleLowerCase("es-AR")
    this.bulkSelection.clear()
    this.bulkVersions.clear()
    this.renderStopGroups()
  }

  selectStop(event) {
    this.selectedStopId = Number(event.currentTarget.dataset.stopId)
    this.explicitResolvedStopId = this.selectedStopId
    this.setRoutePosition(this.selectedStopId)
    this.showStopSheet()
  }

  routePositionKey() {
    return `rutahoy:route-position:${this.companyIdValue}:${this.userIdValue}:${this.dateValue}`
  }

  loadRoutePosition() {
    try { return Number(localStorage.getItem(this.routePositionKey())) || null }
    catch (_error) { return null }
  }

  setRoutePosition(id) {
    this.routePositionId = id
    try { localStorage.setItem(this.routePositionKey(), String(id)) } catch (_error) { /* El recorrido sigue disponible sin persistencia. */ }
    if (this.section === "stops") this.renderRoutes()
  }

  moveRoutePosition(event) {
    const stops = (this.snapshot?.routes || []).flatMap((route) => route.stops || [])
    this.currentRoutePosition(stops.map((stop) => ({ stop })))
    const index = stops.findIndex((stop) => stop.id === this.routePositionId)
    const next = stops[index + Number(event.currentTarget.dataset.direction)]
    if (next) {
      this.explicitResolvedStopId = next.id
      this.setRoutePosition(next.id)
    }
  }

  currentRoutePosition(stops) {
    if (!stops.some(({ stop }) => stop.status === "pending")) {
      this.routePositionId = null
      return null
    }
    const selected = stops.find(({ stop }) => stop.id === this.routePositionId)
    if (selected && (selected.stop.status === "pending" || this.explicitResolvedStopId === selected.stop.id)) return selected
    const fallback = stops.find(({ stop }) => stop.status === "pending" && !stop.postponed_at) ||
      stops.find(({ stop }) => stop.status === "pending")
    if (fallback) {
      this.routePositionId = fallback.stop.id
      try { localStorage.setItem(this.routePositionKey(), String(fallback.stop.id)) } catch (_error) { /* Sin persistencia local. */ }
    } else {
      this.routePositionId = null
    }
    return fallback
  }

  advanceRoutePosition(id) {
    if (this.routePositionId !== id) return
    const stops = (this.snapshot?.routes || []).flatMap((route) => route.stops || [])
    const index = stops.findIndex((stop) => stop.id === id)
    const next = stops.slice(index + 1).find((stop) => stop.status === "pending") ||
      stops.slice(0, index).find((stop) => stop.status === "pending")
    this.explicitResolvedStopId = null
    if (next) this.setRoutePosition(next.id)
    else this.routePositionId = null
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
    this.detailHtml = this.renderStopCard(selected.stop, selected.index, selected.route, routes.length)
    backdrop.querySelector("[data-driver-detail-body]").innerHTML = this.detailHtml
    backdrop.hidden = false
    backdrop.querySelector("[aria-label='Volver']")?.focus()
  }

  refreshVisibleRoutes() {
    const routes = this.snapshot?.routes || []
    const screen = this.routesContainerTarget
    this.updateIncidentBadge()
    if (!this.snapshot || !routes.length || this.section === "issues" ||
        (this.section === "map" && !screen.querySelector("[data-driver-map]")) ||
        (this.section === "stops" && !screen.querySelector("[data-driver-stop-groups]"))) {
      this.renderRoutes()
      return
    }
    const fingerprint = JSON.stringify([routes, this.snapshot.incidents, this.snapshot.visit_only,
      this.pendingSyncCount, this.rejectedSyncCount])
    if (fingerprint === this.lastVisibleFingerprint && this.section === this.lastVisibleSection) {
      this.refreshDetailAvailability()
      return
    }
    this.lastVisibleFingerprint = fingerprint
    this.lastVisibleSection = this.section
    if (this.section === "stops") {
      const scroll = window.scrollY
      const search = document.activeElement?.matches(".driver-search input")
      const cursor = search ? document.activeElement.selectionStart : null
      this.renderRoutes()
      if (search) {
        const input = screen.querySelector(".driver-search input")
        input?.focus({ preventScroll: true })
        if (input && cursor != null) input.setSelectionRange(cursor, cursor)
      }
      if (window.scrollY !== scroll) window.scrollTo(0, scroll)
      return
    }
    const stops = routes.flatMap((route) => route.stops)
    const done = stops.filter((stop) => COMPLETED_STATUSES.includes(stop.status)).length
    const progress = screen.querySelector("[role='progressbar']")
    const count = screen.querySelector(".driver-progress-head span")
    if (count) count.textContent = `${this.dateValue === this.operationalDateValue ? "Hoy" : this.formatDate(this.dateValue)} · ${stops.length} visitas`
    if (progress) {
      progress.setAttribute("aria-valuenow", String(done))
      progress.setAttribute("aria-valuemax", String(stops.length))
      progress.firstElementChild.style.width = `${stops.length ? done / stops.length * 100 : 0}%`
    }
    this.refreshDetailAvailability()
    if (this.hasLoadDialogTarget && this.loadDialogTarget.open) this.renderLoad()
    if (this.section === "map") {
      this.updateMapStops(routes)
    } else {
      const pending = screen.querySelector(".driver-list-tools strong")
      if (pending) pending.textContent = `${stops.length - done} ${stops.length - done === 1 ? "pendiente" : "pendientes"}`
      const revisitButton = screen.querySelector("[data-driver-revisits-toggle]")
      const revisitCount = stops.filter((stop) => stop.status === "pending" && stop.postponed_at).length
      if (revisitButton) {
        revisitButton.hidden = !revisitCount && !this.showRevisitsOnly
        revisitButton.textContent = `↻ ${revisitCount} ${revisitCount === 1 ? "repaso" : "repasos"}`
      }
      const scroll = window.scrollY
      this.renderStopGroups()
      if (window.scrollY !== scroll) window.scrollTo(0, scroll)
    }
  }

  updateIncidentBadge() {
    const badge = this.element.querySelector('.driver-nav[data-section="more"] .driver-incident-count')
    if (!badge) return
    const count = (this.snapshot?.incidents || []).filter((incident) => ["open", "in_progress"].includes(incident.status)).length +
      this.syncIssues.filter((issue) => !issue.resolved_at).length
    badge.hidden = !count
    badge.textContent = count
  }

  refreshDetailAvailability() {
    const backdrop = this.element.querySelector("[data-driver-detail-backdrop]")
    if (!backdrop || backdrop.hidden) return
    const active = document.activeElement
    if (backdrop.querySelector("[data-driver-detail-body]")?.contains(active) && active?.matches("input, textarea, select")) return
    const routes = this.snapshot?.routes || []
    const selected = routes.flatMap((route) => route.stops.map((stop, index) => ({ stop, route, index }))).find(({ stop }) => stop.id === this.selectedStopId)
    if (!selected) return this.backToStops()
    const html = this.renderStopCard(selected.stop, selected.index, selected.route, routes.length)
    if (html === this.detailHtml) return
    const body = backdrop.querySelector("[data-driver-detail-body]")
    const scroll = body.scrollTop
    body.innerHTML = html
    this.detailHtml = html
    body.scrollTop = scroll
  }

  renderRoutes() {
    if (this.snapshot?.visit_only && this.section === "commercial") this.section = "stops"
    if (this.section === "map" && this.map && this.routesContainerTarget.querySelector("[data-driver-map]")) {
      this.updateMapStops(this.snapshot?.routes || [])
      this.refreshDetailAvailability()
      return
    }
    this.destroyMap()
    const routes = this.snapshot?.routes || []
    const incidents = this.snapshot?.incidents || []
    const activeIncidents = incidents.filter((incident) => ["open", "in_progress"].includes(incident.status))
    const permissions = this.opportunityCatalog?.permissions || {}
    const addActions = this.isOperationalDate() ? [
      !this.snapshot?.visit_only && permissions.sales && ["sale", "Nueva venta"], !this.snapshot?.visit_only && permissions.orders && ["order", "Nuevo pedido"],
      permissions.customers && ["customer", "Nuevo cliente"], !this.snapshot?.visit_only && permissions.collections && ["collection", "Registrar cobro"]
    ].filter(Boolean) : []
    this.element.querySelectorAll(".driver-nav").forEach((button) => {
      if (button.dataset.section === "add") button.hidden = !addActions.length
      const selected = button.dataset.section === this.section
      button.setAttribute("aria-pressed", String(selected))
      button.style.background = selected ? "#e8f1ff" : "transparent"
      button.style.color = selected ? "#245fd8" : "var(--muted)"
      if (button.dataset.section === "more") {
        const count = activeIncidents.length + this.syncIssues.filter((issue) => !issue.resolved_at).length
        const badge = button.querySelector(".driver-incident-count")
        badge.hidden = !count
        badge.textContent = count
      }
    })
    this.addActions = addActions
    if (this.section === "more") {
      const issueCount = activeIncidents.length + this.syncIssues.filter((issue) => !issue.resolved_at).length
      const load = !this.snapshot?.visit_only && this.snapshot?.load_control_mode !== "off" && this.snapshot?.load_control_mode != null
      const provider = localStorage.getItem("rutahoy:navigation-provider") || "google"
      this.routesContainerTarget.innerHTML = `<h1 class="driver-menu-title">Más</h1><p class="text-[12px] mb-3" style="color:var(--muted)">Perfil · ${this.esc(this.snapshot?.driver_name || this.driverNameTarget.textContent)}</p><div class="driver-menu-list">${load ? '<button type="button" data-action="driver-pwa#openLoad">Mi carga<span>›</span></button>' : ""}<button type="button" data-section="issues" data-action="driver-pwa#openMenuSection">Incidencias${issueCount ? `<b>${issueCount}</b>` : ""}<span>›</span></button>${!this.snapshot?.visit_only && (this.opportunityCatalog?.commercial_suggestions?.length || this.pendingOpportunities?.length) ? '<button type="button" data-section="commercial" data-action="driver-pwa#openMenuSection">Oportunidades y registros<span>›</span></button>' : ""}<button type="button" data-action="driver-pwa#showHistory">Historial de visitas<span>›</span></button><button type="button" data-action="driver-pwa#syncNow">Sincronizar ahora<span>›</span></button><label>Preferencia de navegación<select aria-label="Aplicación de navegación" data-action="change->driver-pwa#setNavigationProvider"><option value="google" ${provider === "google" ? "selected" : ""}>Google Maps</option><option value="waze" ${provider === "waze" ? "selected" : ""}>Waze</option></select></label><button type="button" data-action="click->driver-pwa#logout">Cerrar sesión<span>›</span></button></div><p class="text-[11px] mt-4" style="color:var(--muted)">Desarrollado por RutaHoy</p>`
      return
    }
    if (this.section === "commercial") {
      this.routesContainerTarget.innerHTML = `<h1 class="driver-menu-title">Oportunidades y registros</h1><div data-driver-commercial>${this.nearbyCommercialHtml()}</div><div data-driver-opportunities-pending>${this.pendingOpportunityHtml()}</div>`
      return
    }
    if (this.section === "issues") {
      const historyOpen = this.routesContainerTarget.querySelector(".driver-issue-history")?.open
      const scroll = window.scrollY
      const issueCard = (item) => `<div class="rh-card p-4 mb-2"><strong>${item.resolved_at ? (item.action === "close_stop" ? "Cierre conciliado" : "Operación resuelta") : item.receipt ? "Comprobante rechazado" : item.evidence ? "Evidencia rechazada" : item.load ? "Movimiento de carga rechazado" : item.collection ? "Cobro rechazado" : item.commercial ? "Sugerencia rechazada" : item.revisit ? "Repaso rechazado" : item.closure ? "Cierre rechazado" : "Operación rechazada"}</strong>${item.customer_name ? `<div class="text-[13px]">${this.esc(item.customer_name)}</div>` : ""}<div class="text-[13px]">Jornada: ${this.esc(item.date || "No disponible")}</div><div class="text-[13px]">Motivo del rechazo: ${this.esc(item.error_message || "No disponible")}</div>${item.resolved_at ? `<div class="text-[13px]">Resolución: ${this.esc(item.resolution_reason || "Conciliada")}</div>` : item.evidence_uuid ? `<div class="flex gap-2 mt-2"><button type="button" class="btn-ghost" data-action="driver-pwa#retryRejectedEvidence" data-evidence-uuid="${this.esc(item.evidence_uuid)}">Reintentar archivo</button><button type="button" class="btn-ghost" data-action="driver-pwa#archiveRejectedEvidence" data-evidence-uuid="${this.esc(item.evidence_uuid)}">Descartar con motivo</button></div>` : '<div class="text-[13px]">Avisá a administración para resolverlo.</div>'}</div>`
      const pending = this.syncIssues.filter((item) => !item.resolved_at).map(issueCard).join("") + activeIncidents.map((incident) => `<div class="rh-card p-4 mb-2"><strong>${this.esc(incident.subject)}</strong><div class="text-[13px]" style="color:var(--muted);">${this.esc(incident.cause)} · ${this.esc(incident.status_label)}</div></div>`).join("")
      const history = this.syncIssues.filter((item) => item.resolved_at).map(issueCard).join("") + incidents.filter((item) => !["open", "in_progress"].includes(item.status)).map((incident) => `<div class="rh-card p-4 mb-2"><strong>${this.esc(incident.subject)}</strong><div class="text-[13px]">${this.esc(incident.status_label)}</div></div>`).join("")
      this.routesContainerTarget.innerHTML = `<h1 class="font-bold text-[22px] mb-4">Mis incidencias</h1>${pending || '<div class="rh-card p-6 text-center">No tenés incidencias pendientes.</div>'}${history ? `<details class="driver-issue-history"><summary>Historial de incidencias</summary>${history}</details>` : ""}`
      const details = this.routesContainerTarget.querySelector(".driver-issue-history")
      if (details) details.open = !!historyOpen
      if (window.scrollY !== scroll) window.scrollTo(0, scroll)
      return
    }
    if (!this.snapshot) {
      this.routesContainerTarget.innerHTML = navigator.onLine ? `<div class="rh-card p-8 text-center"><div class="font-bold text-[15px] mb-1">No se pudo cargar esta jornada</div><button type="button" class="btn-link min-h-[44px]" data-action="driver-pwa#syncNow">Reintentar</button></div>` : `<div class="rh-card p-8 text-center"><div class="font-bold text-[15px] mb-1">No hay información disponible sin conexión</div><p class="text-[13px]" style="color:var(--muted);">Conectate para descargar esta jornada.</p></div>`
      return
    }
    if (!routes.length) {
      this.routesContainerTarget.innerHTML = `<div class="rh-card p-8 text-center"><div class="font-bold">No tenés visitas para ${this.isOperationalDate() ? "hoy" : "esta fecha"}</div></div>`
      return
    }
    const doneStatuses = COMPLETED_STATUSES
    const allStops = routes.flatMap((route) => route.stops.map((stop, index) => ({ stop, route, index })))
    const done = allStops.filter(({ stop }) => doneStatuses.includes(stop.status)).length
    const header = `<div class="driver-progress-head"><h1 class="sr-only">Mi recorrido</h1><span>${this.dateValue === this.operationalDateValue ? "Hoy" : this.formatDate(this.dateValue)} · ${allStops.length} visitas</span></div>${done < allStops.length ? `<div class="driver-progress rounded-full" role="progressbar" aria-label="Visitas resueltas" aria-valuenow="${done}" aria-valuemin="0" aria-valuemax="${allStops.length}" style="background:#dfe6ef;"><div class="h-full rounded-full" style="background:#245fd8;width:${allStops.length ? done / allStops.length * 100 : 0}%"></div></div>` : ""}`
    if (this.section === "map") {
      this.routesContainerTarget.innerHTML = `<div class="driver-map-screen">${header}<div class="driver-map" data-driver-map aria-label="Mapa de visitas"></div><button type="button" class="driver-map-center" data-action="driver-pwa#centerMap" aria-label="Centrar mapa">◎</button><div class="driver-map-card" data-driver-map-card></div></div>`
      this.renderMap(routes)
      if (!this.element.querySelector("[data-driver-detail-backdrop]")?.hidden) this.showStopSheet()
      return
    }
    const revisitCount = allStops.filter(({ stop }) => stop.status === "pending" && stop.postponed_at).length
    const next = this.currentRoutePosition(allStops)
    const positionIndex = allStops.indexOf(next)
    const nextCard = next ? `<section class="driver-next"><div class="driver-next-heading"><span class="driver-eyebrow">${next.stop.postponed_at ? "Repaso pendiente" : next.stop.status !== "pending" ? this.esc(next.stop.status_label || "Visita resuelta") : "Visita seleccionada"} · ${positionIndex + 1} de ${allStops.length}</span><div class="driver-position-actions"><button type="button" data-direction="-1" data-action="driver-pwa#moveRoutePosition" aria-label="Visita anterior" ${positionIndex === 0 ? "disabled" : ""}>‹</button><button type="button" data-direction="1" data-action="driver-pwa#moveRoutePosition" aria-label="Visita siguiente" ${positionIndex === allStops.length - 1 ? "disabled" : ""}>›</button></div></div><div class="driver-next-main"><button type="button" class="driver-next-customer" data-stop-id="${next.stop.id}" data-action="driver-pwa#selectStop"><strong>${this.esc(next.stop.customer_name)}</strong><span>${this.esc(next.stop.address)}</span></button><button type="button" class="driver-next-navigate" data-stop-id="${next.stop.id}" data-action="driver-pwa#navigate">Navegar</button></div></section>` : ""
    const finished = !next && done === allStops.length
    const localPending = allStops.filter(({ stop }) => stop.pending_sync).length
    const localConflicts = allStops.filter(({ stop }) => stop.sync_error).length
    const finishCard = finished ? `<section class="driver-finished" role="status"><strong>Terminaste el recorrido</strong><span>${done} de ${allStops.length} visitas resueltas</span>${localPending || localConflicts ? `<small>${localPending ? `${localPending} ${localPending === 1 ? "visita guardada" : "visitas guardadas"} en el teléfono · sin confirmar` : ""}${localConflicts ? ` ${localConflicts} para revisar` : ""}</small>` : ""}</section>` : ""
    const bulk = this.snapshot.visit_only && this.isOperationalDate() && allStops.filter(({ stop }) => this.eligibleBulkStop(stop)).length > 1 ? `<details class="driver-bulk" data-action="toggle->driver-pwa#toggleBulkMode"><summary>Terminé de repartir</summary><div data-driver-bulk-panel></div></details>` : ""
    const bulkOpen = this.routesContainerTarget.querySelector(".driver-bulk")?.open
    const completedOpen = this.routesContainerTarget.querySelector(".driver-completed")?.open
    this.routesContainerTarget.innerHTML = `${header}${nextCard}${finishCard}${finished ? "" : `<div class="driver-list-tools"><strong>Clientes del día</strong><button type="button" class="driver-search-toggle" data-action="driver-pwa#toggleSearch" aria-label="Buscar visitas">⌕</button><button type="button" class="driver-revisits-toggle" data-driver-revisits-toggle data-action="driver-pwa#toggleRevisits" aria-pressed="${!!this.showRevisitsOnly}" ${revisitCount || this.showRevisitsOnly ? "" : "hidden"}>↻ ${revisitCount} ${revisitCount === 1 ? "repaso" : "repasos"}</button></div>${this.showSearch ? `<label class="driver-search"><input type="search" placeholder="Buscar cliente o domicilio" aria-label="Buscar nombre o domicilio" value="${this.esc(this.stopSearch)}" data-action="input->driver-pwa#searchStops"></label>` : ""}${bulk}<div data-driver-stop-groups></div>`}${done ? `<details class="driver-completed"><summary>${finished ? "Ver resumen del día" : `${done} ${done === 1 ? "visita resuelta" : "visitas resueltas"}`}</summary><div data-driver-completed-groups></div></details>` : ""}`
    if (bulkOpen) this.routesContainerTarget.querySelector(".driver-bulk")?.setAttribute("open", "")
    this.bulkModeOpen = !!bulkOpen
    if (completedOpen || this.showCompleted) this.routesContainerTarget.querySelector(".driver-completed")?.setAttribute("open", "")
    this.renderStopGroups()
    this.renderBulkPanel()
    if (!this.element.querySelector("[data-driver-detail-backdrop]")?.hidden) this.showStopSheet()
  }

  commercialForCustomer(customerId) {
    if (this.snapshot?.visit_only) return null
    return (this.opportunityCatalog?.commercial_suggestions || []).find((item) => item.customer_id === customerId)
  }

  nearbyCommercialHtml() {
    if (!this.isOperationalDate() || this.snapshot?.visit_only || !this.opportunityCatalog?.permissions?.commercial) return ""
    const suggestions = (this.opportunityCatalog.commercial_suggestions || [])
      .filter((item) => item.nearby_distance_km != null).sort((a, b) => a.nearby_distance_km - b.nearby_distance_km)
    if (!suggestions.length) return ""
    return `<details class="driver-commercial-nearby"><summary>Oportunidades cerca del recorrido · ${suggestions.length}</summary><div class="driver-commercial-nearby-list">${suggestions.map((item) => {
      const customer = this.opportunityCatalog.customers.find((entry) => entry.id === item.customer_id)
      if (!customer) return ""
      return `<article class="rh-card p-3 text-[12px]"><strong>${this.esc(customer.name)}</strong><div>${this.esc(customer.address)} · a ~${this.esc(item.nearby_distance_km)} km en distancia estimada, sin calcular tiempo de viaje</div><p>${this.esc(item.explanation)}</p>${this.commercialActionsHtml(item, customer)}</article>`
    }).join("")}</div></details>`
  }

  commercialActionsHtml(item, customer) {
    const digits = String(customer.phone || "").replace(/\D/g, "")
    const whatsappDigits = digits.length === 10 ? `549${digits}` : digits
    const whatsapp = whatsappDigits.length >= 8 && whatsappDigits.length <= 15 ? `https://wa.me/${whatsappDigits}` : ""
    const permissions = this.opportunityCatalog?.permissions || {}
    return `<div class="driver-commercial-actions">${customer.phone ? `<a href="tel:${this.esc(customer.phone)}">Llamar</a>` : ""}${whatsapp ? `<a href="${this.esc(whatsapp)}" target="_blank" rel="noopener">WhatsApp</a>` : ""}${customer.pendingStopId ? `<button type="button" data-stop-id="${customer.pendingStopId}" data-commercial-id="${item.id}" data-default-status="delivered" data-action="driver-pwa#openCloseModal">Usar esta visita</button>` : permissions.sales ? `<button type="button" data-commercial-id="${item.id}" data-commercial-mode="sale" data-action="driver-pwa#openCommercialAction">Vender ahora</button>` : ""}${permissions.orders ? `<button type="button" data-commercial-id="${item.id}" data-commercial-mode="order" data-action="driver-pwa#openCommercialAction">Programar pedido</button>` : ""}<button type="button" data-commercial-id="${item.id}" data-action="driver-pwa#dismissCommercial">Descartar</button></div>`
  }

  async openCommercialAction(event) {
    const item = (this.opportunityCatalog?.commercial_suggestions || []).find((entry) => entry.id === Number(event.currentTarget.dataset.commercialId))
    if (!item) return
    const mode = event.currentTarget.dataset.commercialMode
    if (!this.opportunityCatalog.permissions[mode === "sale" ? "sales" : "orders"]) return
    await this.openOpportunity()
    this.commercialSelection = item
    this.opportunityMode = mode
    this.selectOpportunityCustomerById(item.customer_id)
    this.updateOpportunityMode()
  }

  async dismissCommercial(event) {
    const item = (this.opportunityCatalog?.commercial_suggestions || []).find((entry) => entry.id === Number(event.currentTarget.dataset.commercialId))
    if (!item) return
    try {
      await OfflineDB.enqueueOperation({ operation_id: generateUuid(), action_type: "mark_commercial_opportunity",
        date: this.operationalDateValue, client_recorded_at: new Date().toISOString(), created_at: Date.now(),
        payload: { commercial_opportunity_id: item.id, source_signature: item.source_signature,
          observed_date: this.operationalDateValue, status: "dismissed" } })
      this.opportunityCatalog.commercial_suggestions = this.opportunityCatalog.commercial_suggestions.filter((entry) => entry.id !== item.id)
      await OfflineDB.saveOpportunityCatalog(this.opportunityCatalog)
      this.renderCommercialSuggestions()
      await this.updatePendingBadge()
      if (navigator.onLine) this.syncNow()
    } catch (_error) { this.showError("No se pudo guardar el descarte en el teléfono.") }
  }

  renderCommercialSuggestions() {
    const scroll = window.scrollY
    const focusedStopId = document.activeElement?.closest(".driver-stop")?.dataset.stopId
    const holder = this.routesContainerTarget.querySelector("[data-driver-commercial]")
    if (holder) {
      const wasOpen = holder.querySelector("details")?.open
      holder.innerHTML = this.nearbyCommercialHtml()
      if (wasOpen && holder.querySelector("details")) holder.querySelector("details").open = true
    }
    if (this.section === "stops") this.renderStopGroups()
    if (focusedStopId) this.routesContainerTarget.querySelector(`.driver-stop[data-stop-id='${focusedStopId}']`)?.focus({ preventScroll: true })
    if (window.scrollY !== scroll) window.scrollTo(0, scroll)
    this.refreshDetailAvailability()
  }

  pendingOpportunityHtml() {
    const pending = (this.pendingOpportunities || []).filter((op) => op.sync_state !== "superseded").map((op) => {
      const customer = this.opportunityCatalog?.customers?.find((item) => String(item.id) === String(op.payload?.customer_id))
      const label = op.action_type === "create_customer" ? "Alta de cliente" : op.action_type === "create_schedule" ? "Visita recurrente" : op.action_type === "create_visit" ? "Visita puntual" :
        op.action_type === "collect_payment" ? "Cobro" : op.action_type === "create_sale" ? "Venta espontánea" : "Pedido"
      const amount = op.action_type === "collect_payment" ? " · $" + centsToMoney(
        moneyToCents(op.payload?.payments?.cash || 0) + moneyToCents(op.payload?.payments?.transfer || 0)) : ""
      const conflict = op.action_type === "create_customer" && op.sync_state === "rejected" && op.payload?.duplicate_candidate_ids?.length ?
        `<button type="button" class="btn-link" data-customer-operation-id="${op.operation_id}" data-action="driver-pwa#resolveCustomerConflict">Resolver alta</button>` : ""
      return `<div class="rh-card p-3 mb-2 text-[12px]"><strong>${label} · ${this.esc(customer?.name || op.payload?.name || "Cliente")}${amount}</strong><div>${this.esc(op.payload?.scheduled_date || op.date || "")} · ${op.sync_state === "rejected" ? "Requiere atención" : "Guardado en el teléfono · sin confirmar"}</div>${conflict}</div>`
    }).join("")
    if (!this.collectionResult) return pending
    const result = this.collectionResult
    return pending + `<div class="rh-card p-3 mb-2 text-[12px]" style="background:var(--okbg)"><strong>Cobro sincronizado · ${this.esc(result.name)}</strong><div>Efectivo confirmado: $${this.esc(result.cash)} · Transferencia a confirmar: $${this.esc(result.transfer)}</div></div>`
  }

  routeCompletionHtml(route) {
    const closed = route.stops.filter((stop) => COMPLETED_STATUSES.includes(stop.status))
    const pending = route.pending_sync || closed.some((stop) => stop.pending_sync || stop.sync_error)
    const syncPending = (this.pendingSyncCount || 0) + (this.rejectedSyncCount || 0)
    const confirmed = route.status === "completed" && !pending
    return `<section class="driver-completion" role="status" aria-label="Estado del recorrido"><strong>${confirmed ? "Recorrido terminado" : "Visitas resueltas en el teléfono"}</strong>${!confirmed ? `<span>${syncPending ? `${syncPending} registros por sincronizar o revisar` : "Esperando confirmación del servidor"}</span>` : ""}</section>`
  }

  renderStopGroups() {
    const container = this.routesContainerTarget.querySelector("[data-driver-stop-groups]")
    if (!container || !this.snapshot) return
    const routes = this.snapshot.routes || []
    const doneStatuses = COMPLETED_STATUSES
    const query = this.stopSearch
    const pending = routes.flatMap((route) => route.stops || []).filter((stop) => stop.status === "pending")
    const nextId = this.routePositionId || (pending.find((stop) => !stop.postponed_at) || pending[0])?.id
    const buildGroups = (completed) => routes.map((route, routeIndex) => {
      const stops = route.stops.map((stop, index) => ({ stop, index })).filter(({ stop }) =>
        (completed === doneStatuses.includes(stop.status)) &&
        (completed || query || this.showRevisitsOnly || stop.id !== nextId || this.routePositionId != null) &&
        (completed || !this.showRevisitsOnly || (stop.status === "pending" && stop.postponed_at)) &&
        (!query || `${stop.customer_name} ${stop.address}`.toLocaleLowerCase("es-AR").includes(query)))
      if (!stops.length) return ""
      const heading = routes.length > 1 ? `<div class="driver-route-heading"><strong>Recorrido ${routeIndex + 1}</strong></div>` : ""
      return `<section class="driver-route-group" style="--route-color:${ROUTE_COLORS[routeIndex % ROUTE_COLORS.length]}">${heading}<div class="driver-stop-list">${stops.map(({ stop, index }) => this.renderStopRow(stop, index, !completed)).join("")}</div></section>`
    }).join("")
    const groups = buildGroups(false)
    const completedGroups = buildGroups(true)
    const html = groups || (query && completedGroups || pending.length <= 1 && !query && !this.showRevisitsOnly ? "" : `<div class="rh-card p-5 text-center text-[13px]">${query ? "No encontramos visitas con esa búsqueda." : this.showRevisitsOnly ? "No hay repasos pendientes." : "La próxima visita está arriba."}</div>`)
    if (container === this.stopGroupsContainer && html === this.stopGroupsHtml && completedGroups === this.completedGroupsHtml) { this.renderBulkPanel(); return }
    const focusedStopId = container.contains(document.activeElement) ? document.activeElement?.closest(".driver-stop")?.dataset.stopId : null
    container.innerHTML = html
    if (focusedStopId) container.querySelector(`.driver-stop[data-stop-id='${focusedStopId}']`)?.focus({ preventScroll: true })
    this.stopGroupsContainer = container
    this.stopGroupsHtml = html
    this.completedGroupsHtml = completedGroups
    const completedContainer = this.routesContainerTarget.querySelector("[data-driver-completed-groups]")
    if (completedContainer) {
      completedContainer.innerHTML = completedGroups
      if (query && completedGroups) completedContainer.closest("details").open = true
    }
    this.renderBulkPanel()
  }

  renderStopRow(stop, index, selectable = false) {
    const success = SUCCESS_STATUSES.includes(stop.status)
    const failed = ["not_delivered", "rescheduled"].includes(stop.status)
    const revisit = stop.status === "pending" && !!stop.postponed_at
    const hint = stop.sync_error ? "Requiere atención" : stop.pending_sync || stop.postponement_pending ? "Sin confirmar" : stop.time_window
    const quickActions = this.snapshot?.visit_only && stop.status === "pending" && !stop.pending_sync && !stop.sync_error && this.isOperationalDate() ?
      `<details class="driver-stop-menu"><summary aria-label="Acciones para ${this.esc(stop.customer_name)}">⋯</summary><div><button type="button" data-stop-id="${stop.id}" data-action="driver-pwa#confirmVisit">Visita realizada</button><button type="button" data-stop-id="${stop.id}" data-quick-status="not_delivered" data-action="driver-pwa#quickClosure">No atendió</button><button type="button" data-stop-id="${stop.id}" data-action="driver-pwa#postponeStop">Volver más tarde</button></div></details>` : ""
    return `<div class="driver-stop-wrap ${stop.id === this.routePositionId ? "is-selected" : ""}"><button type="button" class="driver-stop" data-action="driver-pwa#selectStop" data-stop-id="${stop.id}"><span class="driver-stop-number ${success ? "is-done" : failed ? "is-failed" : ""}">${success ? "✓" : failed ? "!" : index + 1}</span><span class="driver-stop-info"><strong>${this.esc(stop.customer_name)}</strong><span class="driver-stop-address">${this.esc(stop.address)}</span>${revisit ? `<span class="driver-revisit-label">◷ Volver más tarde${stop.postponement_time ? ` · ${this.esc(stop.postponement_time)}` : ""}</span>` : ""}${this.commercialForCustomer(stop.customer_id) ? `<span class="driver-commercial-hint">${this.esc(this.commercialForCustomer(stop.customer_id).explanation)}</span>` : ""}${hint && hint !== "Sin horario" ? `<span class="driver-time">${this.esc(hint)}</span>` : ""}</span><span class="driver-stop-chevron" aria-hidden="true">›</span></button><button type="button" class="driver-stop-navigate" data-stop-id="${stop.id}" data-action="driver-pwa#navigate" aria-label="Navegar a ${this.esc(stop.customer_name)}">↗</button>${quickActions}</div>`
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
    this.mapMarkerEntries = null
  }

  async renderMap(routes) {
    const generation = this.mapGeneration
    const container = this.element.querySelector("[data-driver-map]")
    const located = this.locatedStops(routes)
    this.mapStops = located
    if (located.length && !located.some(({ stop }) => stop.id === this.selectedStopId)) this.selectedStopId = (located.find(({ stop }) => stop.status === "pending") || located[0]).stop.id
    const unlocatedCount = routes.reduce((count, route) => count + route.stops.length, 0) - located.length
    this.renderMapCard(unlocatedCount)
    if (!located.length) {
      container.classList.add("is-empty")
      container.innerHTML = '<div>Sin ubicaciones para mostrar.<br><button type="button" class="btn-link" data-action="driver-pwa#showList">Ver lista de clientes</button></div>'
      this.element.querySelector("[data-action='driver-pwa#centerMap']")?.setAttribute("hidden", "")
      const card = this.element.querySelector("[data-driver-map-card]")
      if (card) card.hidden = true
      return
    }
    container.classList.remove("is-empty")
    try {
      const { createMapLibreMap, maplibregl } = await import("lib/maplibre_setup")
      if (!this.active || generation !== this.mapGeneration || !container.isConnected) return
      const coords = located.map(({ stop }) => [Number(stop.longitude), Number(stop.latitude)])
      this.map = createMapLibreMap(container, { center: coords[0], zoom: 13 })
      const map = this.map
      let mapLoaded = false
      map.once("load", () => { mapLoaded = true })
      map.on("error", () => { if (!mapLoaded) this.mapUnavailable() })
      map.on("webglcontextlost", () => this.mapUnavailable())
      this.maplibregl = maplibregl
      this.mapMarkerEntries = new Map()
      this.updateMapStops(this.snapshot?.routes || routes)
      const bounds = this.mapBounds
      this.mapAutoFit = true
      if (coords.length > 1) map.fitBounds(bounds, { padding: MAP_PADDING, maxZoom: 15, duration: 0 })
      map.on("dragstart", () => { this.mapAutoFit = false })
      map.on("zoomstart", (event) => { if (event.originalEvent) this.mapAutoFit = false })
      this.mapResizeObserver = new ResizeObserver(() => {
        if (generation !== this.mapGeneration || !container.isConnected) return
        map.resize()
        if (this.mapAutoFit && this.mapStops.length > 1) map.fitBounds(this.mapBounds, { padding: MAP_PADDING, maxZoom: 15, duration: 0 })
      })
      this.mapResizeObserver.observe(container)
      if (navigator.geolocation) {
        this.geolocateControl = new maplibregl.GeolocateControl({ positionOptions: { enableHighAccuracy: true }, trackUserLocation: true, showUserHeading: true })
        this.geolocateControl.on("trackuserlocationstart", () => { this.mapAutoFit = false })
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
      this.mapUnavailable()
    }
  }

  mapUnavailable() {
    if (this.section !== "map") return
    this.destroyMap()
    this.showList()
    this.showError("El mapa no está disponible. Tus visitas siguen en la lista y podés abrir la navegación externa.")
  }

  locatedStops(routes) {
    return routes.flatMap((route, routeIndex) => route.stops.map((stop, index) => ({ stop, index, routeIndex }))).filter(({ stop }) =>
      stop.latitude != null && stop.longitude != null && Number.isFinite(Number(stop.latitude)) && Number.isFinite(Number(stop.longitude)) && Math.abs(Number(stop.latitude)) <= 90 && Math.abs(Number(stop.longitude)) <= 180)
  }

  updateMapStops(routes) {
    const located = this.locatedStops(routes)
    this.mapStops = located
    if (located.length && !located.some(({ stop }) => stop.id === this.selectedStopId)) this.selectedStopId = (located.find(({ stop }) => stop.status === "pending") || located[0]).stop.id
    const unlocatedCount = routes.reduce((count, route) => count + route.stops.length, 0) - located.length
    if (this.map && this.mapMarkerEntries) {
      const nextIds = new Set(located.map(({ stop }) => stop.id))
      for (const [id, entry] of this.mapMarkerEntries) {
        if (nextIds.has(id)) continue
        entry.marker.remove()
        this.mapMarkerEntries.delete(id)
      }
      const duplicates = new Map()
      const bounds = new this.maplibregl.LngLatBounds()
      located.forEach(({ stop, index, routeIndex }) => {
        const coords = [Number(stop.longitude), Number(stop.latitude)]
        const key = coords.join(",")
        const duplicate = duplicates.get(key) || 0
        duplicates.set(key, duplicate + 1)
        let entry = this.mapMarkerEntries.get(stop.id)
        if (!entry) {
          const element = document.createElement("button")
          element.type = "button"
          element.addEventListener("click", () => { this.selectedStopId = stop.id; this.updateMapSelection(); this.renderMapCard(unlocatedCount) })
          const marker = new this.maplibregl.Marker({ element, anchor: "bottom", offset: [duplicate * 36, 0] }).setLngLat(coords).addTo(this.map)
          entry = { marker, element }
          this.mapMarkerEntries.set(stop.id, entry)
        } else {
          entry.marker.setLngLat(coords)
          entry.marker.setOffset([duplicate * 36, 0])
        }
        const success = SUCCESS_STATUSES.includes(stop.status)
        const failed = ["not_delivered", "rescheduled"].includes(stop.status)
        const approximate = stop.location_status !== "confirmed" || !["manual", "house_number", null].includes(stop.location_precision)
        entry.element.className = `driver-map-pin${success ? " is-done" : ""}${failed ? " is-failed" : ""}${approximate ? " is-approximate" : ""}${stop.status === "pending" && stop.postponed_at ? " is-revisit" : ""}`
        entry.element.style.setProperty("--route-color", ROUTE_COLORS[routeIndex % ROUTE_COLORS.length])
        entry.element.textContent = success ? "✓" : failed ? "!" : String(index + 1)
        entry.element.setAttribute("aria-label", `${index + 1}. ${stop.customer_name}, ${approximate ? "ubicación aproximada, " : ""}${stop.status === "pending" && stop.postponed_at ? "pendiente de repaso" : stop.status === "rescheduled" ? "reprogramada" : stop.status === "not_delivered" ? "no entregada" : success ? "realizada" : "pendiente"}`)
        bounds.extend(coords)
      })
      this.mapBounds = bounds
      this.updateMapSelection()
    }
    this.renderMapCard(unlocatedCount)
  }

  updateMapSelection() {
    this.mapMarkerEntries?.forEach(({ element }, id) => element.classList.toggle("is-selected", id === this.selectedStopId))
  }

  showList() {
    this.section = "stops"
    this.renderRoutes()
  }

  centerMap() {
    if (!this.map) return
    const fitVisits = () => { if (this.mapBounds && this.mapStops?.length) this.map.fitBounds(this.mapBounds, { padding: MAP_PADDING, maxZoom: 15 }) }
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
    const success = stop && SUCCESS_STATUSES.includes(stop.status)
    const failed = stop && ["not_delivered", "rescheduled"].includes(stop.status)
    const status = stop?.status === "pending" && stop.postponed_at ? "Volver más tarde" : stop?.status === "visited" ? "Visita realizada" : stop?.status === "no_purchase" ? "Sin compra" : stop?.status === "rescheduled" ? "Reprogramada" : failed ? "No entregada" : success ? "Con resultado" : "Pendiente"
    const revisitInfo = stop?.status === "pending" && stop.postponed_at ? `<p class="driver-revisit-map-info">${stop.postponement_time ? `Horario sugerido: ${this.esc(stop.postponement_time)}` : ""}${stop.postponement_reason ? `${stop.postponement_time ? " · " : ""}${this.esc(stop.postponement_reason)}` : ""}</p>` : ""
    card.style.setProperty("--route-color", stop ? ROUTE_COLORS[selected.routeIndex % ROUTE_COLORS.length] : ROUTE_COLORS[0])
    card.innerHTML = stop ? `<div class="driver-map-card-main"><span class="driver-stop-number ${success ? "is-done" : failed ? "is-failed" : ""}">${success ? "✓" : failed ? "!" : selected.index + 1}</span><div class="driver-map-card-info"><strong>${this.esc(stop.customer_name)}</strong><span>${this.esc(stop.address)}${stop.location_status !== "confirmed" ? " · Ubicación aproximada" : ""}</span></div><span class="driver-map-card-status">${status}</span></div>${revisitInfo}<div class="driver-map-card-actions"><button type="button" class="driver-map-step" aria-label="Visita anterior" data-direction="-1" data-action="driver-pwa#cycleMapStop">‹</button><button type="button" class="btn-primary" data-stop-id="${stop.id}" data-action="driver-pwa#navigate">Navegar</button><button type="button" class="btn-ghost" data-action="driver-pwa#openMapStop">Ver visita</button><button type="button" class="driver-map-step" aria-label="Visita siguiente" data-direction="1" data-action="driver-pwa#cycleMapStop">›</button></div>${hint}` : `${hint}<span>${unlocatedCount === totalStops ? "Todas las visitas están disponibles en Lista." : "Tocá un pin para ver la visita."}</span>`
  }

  cycleMapStop(event) {
    if (!this.mapStops?.length) return
    const current = this.mapStops.findIndex(({ stop }) => stop.id === this.selectedStopId)
    const next = (current + Number(event.currentTarget.dataset.direction) + this.mapStops.length) % this.mapStops.length
    this.selectedStopId = this.mapStops[next].stop.id
    this.updateMapSelection()
    this.mapAutoFit = false
    this.map?.easeTo({ center: [Number(this.mapStops[next].stop.longitude), Number(this.mapStops[next].stop.latitude)], duration: 300 })
    const unlocatedCount = (this.snapshot?.routes || []).reduce((count, route) => count + route.stops.length, 0) - this.mapStops.length
    this.renderMapCard(unlocatedCount)
  }

  renderStopCard(stop, idx, route, routeCount) {
    const waterProfile = this.isWaterDelivery() && !this.snapshot?.visit_only
    const isClosed = COMPLETED_STATUSES.includes(stop.status)
    const statusMap = {
      pending: ["Pendiente", "pill-blue"],
      visited: ["Visita realizada", "pill-green"],
      delivered: ["Entregado", "pill-green"],
      no_purchase: ["Sin compra", "pill-green"],
      partially_delivered: ["Entrega parcial", "pill-amber"],
      not_delivered: ["No entregado", "pill-amber"],
      rescheduled: ["Reprogramado", "pill-amber"]
    }
    const [statusLabel, statusClass] = stop.status === "pending" && stop.postponed_at ? ["Volver más tarde", "pill-amber"] : statusMap[stop.status] || ["Pendiente", "pill-grey"]

    const navButtons = `<div class="driver-water-links">${stop.google_maps_url ? `<button type="button" data-stop-id="${stop.id}" data-action="driver-pwa#navigate" class="btn-primary">Navegar</button>` : ""}${stop.customer_phone ? `<a href="tel:${this.esc(stop.customer_phone)}" class="btn-ghost">Llamar</a>` : ""}</div>`
    const locationWarning = stop.location_status === "needs_review" ? '<div class="text-[12px] mt-2" style="color:var(--amber);">Ubicación aproximada. La navegación buscará el domicilio escrito; verificá la altura.</div>' : stop.location_status === "unlocated" ? '<div class="text-[12px] mt-2" style="color:var(--muted);">Sin pin confirmado. La navegación buscará el domicilio escrito.</div>' : ""

    if (this.snapshot?.visit_only) {
      const available = !isClosed && !stop.pending_sync && !stop.sync_error && this.isOperationalDate()
      return `<article class="rh-card p-4 driver-visit-card"><div class="text-[13px]" style="color:var(--muted)">${this.esc(stop.address)}${stop.address_details ? ` · ${this.esc(stop.address_details)}` : ""}</div><span class="pill ${statusClass}">${statusLabel}</span>${stop.pending_sync ? '<span class="pill pill-grey">Guardada en el teléfono</span>' : ""}${stop.sync_error ? '<span class="pill pill-amber">Requiere atención</span>' : ""}${locationWarning}${navButtons}${stop.time_window && stop.time_window !== "Sin horario" ? `<p class="text-[12px] mt-2">Horario preferido: ${this.esc(stop.time_window)}</p>` : ""}${stop.notes ? `<p class="text-[12px] mt-2">${this.esc(stop.notes)}</p>` : ""}<div class="driver-detail-actions mt-3">${available ? `<button type="button" class="btn-primary min-h-[48px]" data-stop-id="${stop.id}" data-action="driver-pwa#confirmVisit">${stop.postponed_at ? "Sí, realicé el repaso" : "Visita realizada"}</button>` : ""}${available ? `<div class="driver-detail-quick"><button type="button" class="btn-ghost" data-stop-id="${stop.id}" data-quick-status="not_delivered" data-action="driver-pwa#quickClosure">No atendió</button><button type="button" class="btn-ghost" data-stop-id="${stop.id}" data-action="driver-pwa#postponeStop">Volver más tarde</button></div><details class="driver-revisit-options"><summary>Más opciones</summary><button type="button" class="btn-ghost" data-stop-id="${stop.id}" data-default-status="rescheduled" data-action="driver-pwa#openCloseModal">Reprogramar u otro resultado</button><label>Motivo del repaso<input type="text" maxlength="500" class="rh-input" data-revisit-reason></label>      <label>Horario sugerido<input type="time" class="rh-input" min="06:00" max="22:00" data-revisit-time></label><button type="button" class="btn-ghost" data-stop-id="${stop.id}" data-action="driver-pwa#postponeStop">Guardar repaso con detalle</button></details>` : ""}${stop.status === "visited" && !stop.pending_sync && this.isOperationalDate() ? `<button type="button" class="btn-ghost min-h-[44px]" data-stop-id="${stop.id}" data-action="driver-pwa#reopenVisit">Corregir visita</button>` : ""}</div></article>`
    }

    const plannedProducts = stop.dynamic_catalog?.additional_products_enabled ? stop.dynamic_catalog.products.filter((product) => Number(product.planned_quantity) > 0) : null
    const plannedSale = plannedProducts ? plannedProducts.every((product) => product.unit_price != null) ?
      centsToMoney(plannedProducts.reduce((sum, product) => sum + BigInt(product.planned_quantity) * moneyToCents(product.unit_price), 0n)) : null : stop.estimated_sale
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
      const balanceLabel = stop.account_opening_known !== true ? "Saldo previo pendiente de confirmar" : balance > 0 ? `Deuda $${balance.toLocaleString("es-AR")}` : balance < 0 ? `Saldo a favor $${(-balance).toLocaleString("es-AR")}` : ""
      const canCalculateSale = (stop.water_delivered_20l || 0) === 0 || stop.water_unit_price_20l != null
      const canCalculateSale12 = (stop.water_delivered_12l || 0) === 0 || stop.water_unit_price_12l != null
      const actualSale = stop.actual_sale ?? (stop.local_dynamic_payload || stop.dynamic_catalog?.additional_products_enabled ? null : (canCalculateSale && canCalculateSale12 ? centsToMoney(waterSaleCents(stop)) : null))
      const saleDescription = stop.sync_error ? "Venta declarada para revisión" : (stop.pending_sync ? "Venta guardada en teléfono" : "Venta realizada")
      const saleLabel = isClosed
        ? (actualSale == null ? `${saleDescription} no disponible sin conexión` : `${saleDescription} $${Number(actualSale).toLocaleString("es-AR")}`)
        : (plannedSale == null ? "Venta estimada sin precio" : `Venta estimada $${Number(plannedSale).toLocaleString("es-AR")}`)
      if (["delivered", "partially_delivered"].includes(stop.status)) metaParts.push(saleLabel)
    }

    const usualWater = [[stop.water_planned_20l, "20 L"], [stop.water_planned_12l, "12 L"]].filter(([quantity]) => Number(quantity) > 0).map(([quantity, size]) => `${quantity} × ${size}`).join(" · ") || "Sin consumo previsto"
    const containerBalances = (stop.container_balances || []).map((balance) => {
      const type = stop.dynamic_catalog?.container_types?.find((item) => Number(item.id) === Number(balance.type_id))
      return `${this.esc(type?.name || "Envase")}: ${balance.opening_known ? `${balance.quantity} (${balance.needs_review ? "conteo por conciliar" : "confirmado"})` : balance.historical_unverified ? "dato histórico provisorio" : `variación ${balance.quantity >= 0 ? "+" : ""}${balance.quantity} (inicio desconocido)`}${balance.needs_review && !balance.opening_known ? " · Revisar" : ""}`
    }).join(" · ")
    const plannedSummary = stop.dynamic_catalog?.additional_products_enabled ? stop.dynamic_catalog.products.filter((p) => Number(p.planned_quantity) > 0).map((p) => `${this.esc(p.name)} × ${p.planned_quantity}`).join(" · ") : (usualWater === "Sin consumo previsto" ? "" : usualWater)
    const quickSaleAvailable = Number(plannedSale) > 0
    const waterSummary = waterProfile && (plannedSummary || stop.account_opening_known === true && Number(stop.account_balance || 0) > 0 || containerBalances) ? `<div class="driver-water-summary">${plannedSummary ? `<div class="driver-water-consumption"><div><span>${stop.water_demand_confirmed ? "Pedido confirmado" : "Consumo previsto"}</span>${!isClosed && !stop.pending_sync && !stop.sync_error && this.isOperationalDate() ? `<button type="button" class="btn-link" data-action="driver-pwa#openCloseModal" data-stop-id="${stop.id}" data-default-status="delivered">Editar</button>` : ""}</div><strong>${plannedSummary}</strong>${plannedSale != null ? `<small>Total estimado: $${displayMoney(plannedSale)}</small>` : ""}</div>` : ""}${stop.account_opening_known === true && Number(stop.account_balance || 0) > 0 || containerBalances ? `<div class="driver-water-stats">${stop.account_opening_known === true && Number(stop.account_balance || 0) > 0 ? `<div><span>Deuda</span><strong>$${Number(stop.account_balance).toLocaleString("es-AR")}</strong></div>` : ""}${containerBalances ? `<div><span>Envases en poder</span><strong>${containerBalances}${stop.container_projection_provisional ? " · Provisorio" : ""}</strong></div>` : ""}</div>` : ""}</div>` : ""
    const commercial = waterProfile && this.isOperationalDate() ? this.commercialForCustomer(stop.customer_id) : null
    return `
      <article class="rh-card p-4 driver-visit-card" style="--route-color:${ROUTE_COLORS[this.snapshot.routes.indexOf(route) % ROUTE_COLORS.length]};${isClosed ? "opacity:0.86;" : ""}">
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
            ${stop.pending_sync || stop.postponement_pending ? `<span class="pill pill-grey text-[10.5px]">Sin confirmar</span>` : ""}
            ${stop.sync_error ? `<span class="pill pill-amber text-[10.5px]">Requiere atención</span>` : ""}
          </div>
        </div>

        ${routeCount > 1 ? `<div class="driver-detail-route">Ruta ${this.snapshot.routes.indexOf(route) + 1} · Visita ${idx + 1}</div>` : ""}
        ${locationWarning}
        ${navButtons}
        ${waterSummary}
        ${commercial ? `<div class="driver-commercial-detail"><strong>Oportunidad</strong><p>${this.esc(commercial.explanation)}</p><small>${this.esc(commercial.suggested_action)}</small>${this.commercialActionsHtml(commercial, { phone: stop.customer_phone, pendingStopId: stop.status === "pending" ? stop.id : null })}</div>` : ""}
        <div class="mt-2 text-[12.5px] space-y-1" style="color:var(--muted);">
          ${stop.time_window && stop.time_window !== "Sin horario" ? `<div>Horario preferido: <strong>${this.esc(stop.time_window)}</strong></div>` : ""}
          ${!waterProfile && metaParts.length ? `<div>${metaParts.join(" · ")}</div>` : ""}
          ${waterProfile && isClosed && metaParts.length ? `<div>${metaParts.join(" · ")}</div>` : ""}
          ${!waterProfile && stop.deliveries?.length ? `<div>${stop.deliveries.map(delivery => `Remito ${this.esc(delivery.remito_number || "s/n")}${delivery.external_code ? ` · ${this.esc(delivery.external_code)}` : ""} · ${delivery.packages_count} bultos${delivery.notes ? ` · ${this.esc(delivery.notes)}` : ""}`).join("<br>")}</div>` : ""}
          ${!waterProfile && stop.merchandise_summary ? `<div style="color:var(--text);">${this.esc(stop.merchandise_summary)}</div>` : ""}
          ${waterProfile && Number(stop.pending_transfers || 0) > 0 ? `<div>Transferencias pendientes de confirmación: $${Number(stop.pending_transfers).toLocaleString("es-AR")}</div>` : ""}
          ${stop.notes ? `<div>Nota: ${this.esc(stop.notes)}</div>` : ""}
          ${stop.status === "pending" && stop.postponed_at && (stop.postponement_reason || stop.postponement_time) ? `<div class="driver-revisit-detail">Repaso${stop.postponement_time ? ` · horario sugerido ${this.esc(stop.postponement_time)}` : ""}${stop.postponement_reason ? ` · ${this.esc(stop.postponement_reason)}` : ""}</div>` : ""}
          ${!stop.local_dynamic_payload && stop.dynamic_catalog?.additional_products_enabled && ["delivered", "partially_delivered", "no_purchase"].includes(stop.status) ? `<div>Productos: ${stop.dynamic_catalog.products.filter(p => Number(p.delivered_quantity) > 0).map(p => `${this.esc(p.name)} × ${p.delivered_quantity}`).join(" · ") || "Sin compra"}</div>` : ""}
          ${stop.local_dynamic_payload && ["delivered", "partially_delivered", "no_purchase"].includes(stop.status) ? `<div>Productos: ${stop.local_dynamic_payload.product_lines.filter(p => Number(p.delivered_quantity) > 0).map(p => `${this.esc(p.name)} × ${p.delivered_quantity}`).join(" · ") || "Sin compra"}</div><div>Cobrado: efectivo $${this.esc(stop.local_dynamic_payload.payments?.cash || "0")} · transferencia pendiente $${this.esc(stop.local_dynamic_payload.payments?.transfer || "0")}</div><div>Envases devueltos: ${stop.local_dynamic_payload.container_returns.map(r => `${this.esc(r.name)} × ${r.quantity}`).join(" · ") || "ninguno"}</div>` : ""}
          ${!stop.local_dynamic_payload && !stop.dynamic_catalog?.additional_products_enabled && (stop.water_planned_20l || stop.water_planned_12l || stop.water_returned_20l || stop.water_returned_12l) && ["delivered", "partially_delivered", "no_purchase"].includes(stop.status) ? `<div>Entregados: ${stop.water_delivered_20l || 0} × 20 L · ${stop.water_delivered_12l || 0} × 12 L · Vacíos: ${stop.water_returned_20l || 0} / ${stop.water_returned_12l || 0}</div>` : ""}
          ${!waterProfile && stop.customer_phone ? `<div>Tel: <a href="tel:${this.esc(stop.customer_phone)}" class="underline">${this.esc(stop.customer_phone)}</a></div>` : ""}
        </div>

        <div class="mt-3 pt-3 border-t driver-detail-actions" style="border-color:var(--stroke);">
          <button type="button" class="btn-primary flex-1 min-h-[42px]" ${isClosed || stop.pending_sync || stop.sync_error || !this.isOperationalDate() ? "disabled" : ""}
                  data-action="click->driver-pwa#${waterProfile && quickSaleAvailable ? this.snapshot.operation_mode === "sale_only" ? "quickClosure" : "openCompactSale" : "openCloseModal"}"
                  data-stop-id="${stop.id}"
                  data-quick-status="delivered"
                  data-default-status="delivered">
            ${isClosed ? "Visita registrada" : !this.isOperationalDate() ? "Solo consulta" : stop.sync_error ? "Requiere atención" : waterProfile && quickSaleAvailable ? this.snapshot.operation_mode === "sale_only" ? `Registrar venta · $${displayMoney(plannedSale)}` : "Registrar operación" : waterProfile ? "Registrar venta" : "Cerrar parada"}
          </button>
          ${waterProfile && quickSaleAvailable && this.snapshot.operation_mode !== "sale_only" && !isClosed && !stop.pending_sync && !stop.sync_error && this.isOperationalDate() ? `<button type="button" class="btn-link driver-compact-sale-link" data-action="driver-pwa#quickClosure" data-quick-status="delivered" data-stop-id="${stop.id}">Solo registrar venta</button>` : ""}
          ${waterProfile && !isClosed && !stop.pending_sync && !stop.sync_error && this.isOperationalDate() ? `<div class="driver-detail-quick"><button type="button" class="btn-ghost" data-action="driver-pwa#quickClosure" data-stop-id="${stop.id}" data-quick-status="no_purchase">Sin compra</button><button type="button" class="btn-ghost" data-action="driver-pwa#quickClosure" data-stop-id="${stop.id}" data-quick-status="not_delivered">No atendió</button></div>` : ""}
          ${!isClosed && !stop.pending_sync && !stop.sync_error && this.isOperationalDate() ? `<button type="button" class="btn-ghost min-h-[42px]" data-action="driver-pwa#postponeStop" data-stop-id="${stop.id}">Volver más tarde</button><details class="driver-revisit-options"><summary>Más opciones</summary>${waterProfile ? `<button type="button" class="btn-ghost" data-action="driver-pwa#openCloseModal" data-stop-id="${stop.id}" data-default-status="not_delivered">Otro resultado, parcial o evidencia</button>${this.opportunityCatalog?.permissions?.collections ? `<button type="button" class="btn-ghost" data-action="driver-pwa#openCollection" data-collection-customer-id="${stop.customer_id}" data-collection-route-id="${route.id}">Registrar cobro independiente</button>` : ""}` : ""}<label>Motivo del repaso<input type="text" maxlength="500" class="rh-input" data-revisit-reason></label>          <label>Horario sugerido<input type="time" class="rh-input" min="06:00" max="22:00" data-revisit-time></label><button type="button" class="btn-ghost" data-action="driver-pwa#postponeStop" data-stop-id="${stop.id}">Guardar repaso con detalle</button></details>` : ""}
          ${stop.status === "visited" && !stop.pending_sync && this.isOperationalDate() ? `<button type="button" class="btn-ghost min-h-[44px]" data-action="driver-pwa#reopenVisit" data-stop-id="${stop.id}">Corregir visita</button>` : ""}
          ${stop.sync_error && !isClosed && this.isOperationalDate() ? `<button type="button" class="btn-ghost min-h-[42px]" data-action="click->driver-pwa#reviewRejectedClosure" data-stop-id="${stop.id}">${waterProfile ? "Revisar cierre" : "Reintentar cierre"}</button>` : ""}
        </div>
      </article>
    `
  }

  openCloseModal(event) {
    const commercial = (this.opportunityCatalog?.commercial_suggestions || []).find((item) => item.id === Number(event.currentTarget.dataset.commercialId))
    this.openCloseModalForStop(parseInt(event.currentTarget.dataset.stopId, 10), event.currentTarget.dataset.defaultStatus, commercial)
  }

  openCompactSale(event) {
    const stop = this.findStop(Number(event.currentTarget.dataset.stopId))
    if (!stop || stop.status !== "pending" || stop.pending_sync || stop.sync_error || !this.isOperationalDate()) return
    const dialog = this.element.querySelector("[data-driver-compact-sale]")
    const planned = stop.dynamic_catalog?.additional_products_enabled ?
      stop.dynamic_catalog.products.filter((product) => Number(product.planned_quantity) > 0) : []
    let sale
    try {
      sale = planned.length ? planned.reduce((total, product) => total + BigInt(product.planned_quantity) * moneyToCents(product.unit_price), 0n) :
        waterSaleCents(stop, { water_delivered_20l: stop.water_planned_20l, water_delivered_12l: stop.water_planned_12l })
    } catch (_error) { return this.openCloseModalForStop(stop.id, "delivered") }
    if (sale <= 0n || planned.some((product) => product.unit_price == null)) return this.openCloseModalForStop(stop.id, "delivered")
    this.compactSaleStopId = stop.id
    this.compactSaleSignature = this.compactSaleSnapshot(stop)
    dialog.querySelector("[data-compact-sale-title]").textContent = stop.customer_name
    dialog.querySelector("[data-compact-sale-summary]").textContent = stop.water_demand_confirmed ? "Pedido confirmado" : "Consumo previsto"
    const lines = planned.length ? planned.map((product) => ({ name: product.name, quantity: Number(product.planned_quantity), price: product.unit_price })) :
      [20, 12].filter((size) => Number(stop[`water_planned_${size}l`] || 0) > 0).map((size) =>
        ({ name: `Bidón de ${size} L`, quantity: Number(stop[`water_planned_${size}l`]), price: stop[`water_unit_price_${size}l`] }))
    dialog.querySelector("[data-compact-sale-products]").innerHTML = lines.map((line) =>
      `<div><span>${line.quantity} × ${this.esc(line.name)}</span><strong>$${displayMoney(line.price)} c/u</strong></div>`).join("")
    dialog.querySelector("[data-compact-sale-total]").textContent = `Venta: $${displayMoney(centsToMoney(sale))}`
    dialog.querySelector("[data-compact-cash-label]").textContent = `Efectivo $${displayMoney(centsToMoney(sale))}`
    dialog.querySelector("[data-compact-transfer-label]").textContent = `Transferencia $${displayMoney(centsToMoney(sale))}`
    const form = dialog.querySelector("form")
    form.reset()
    form.querySelector("[data-compact-sale-payment-amount]").value = centsToMoney(sale)
    form.querySelector("[type=submit]").dataset.stopId = stop.id
    const types = (stop.dynamic_catalog?.container_types || []).filter((type) => planned.length ?
      planned.some((product) => Number(product.returnable_container_type_id) === Number(type.id)) :
      type.historical_key === "water_20l" && Number(stop.water_planned_20l || 0) > 0 ||
      type.historical_key === "water_12l" && Number(stop.water_planned_12l || 0) > 0)
    form.querySelector("[data-compact-sale-returns]").hidden = !types.length
    form.querySelector("[data-compact-sale-return-fields]").innerHTML = types.map((type) => {
      const equivalent = planned.length ? planned.reduce((sum, product) => sum +
        (Number(product.returnable_container_type_id) === Number(type.id) ? Number(product.planned_quantity) * Number(product.containers_per_unit || 1) : 0), 0) :
        type.historical_key === "water_20l" ? Number(stop.water_planned_20l || 0) :
          type.historical_key === "water_12l" ? Number(stop.water_planned_12l || 0) : 0
      return `<div class="driver-compact-return"><strong>${this.esc(type.name)}</strong><div class="driver-compact-return-buttons"><button type="button" data-return-id="${type.id}" data-return-quantity="0" data-action="driver-pwa#setCompactReturn" aria-pressed="true">Ninguno</button><button type="button" data-return-id="${type.id}" data-return-quantity="1" data-action="driver-pwa#setCompactReturn" aria-pressed="false">Una unidad</button>${equivalent > 1 ? `<button type="button" data-return-id="${type.id}" data-return-quantity="${equivalent}" data-action="driver-pwa#setCompactReturn" aria-pressed="false">Igual a la entrega (${equivalent})</button>` : ""}<button type="button" data-return-id="${type.id}" data-return-custom data-action="driver-pwa#setCompactReturn" aria-pressed="false">Otra cantidad</button></div><label hidden>Otra cantidad<input type="number" min="0" step="1" inputmode="numeric" value="0" class="rh-input" data-compact-return-id="${type.id}" data-compact-return-key="${this.esc(type.historical_key || "")}" data-action="input->driver-pwa#customCompactReturn"></label></div>`
    }).join("")
    this.changeCompactSalePayment()
    dialog.showModal()
  }

  compactSaleSnapshot(stop) {
    const route = (this.snapshot?.routes || []).find((item) => item.stops.some((entry) => entry.id === stop.id))
    return JSON.stringify({ route_id: route?.id, status: stop.status, visit_version: stop.visit_version,
      water_visit_version: stop.water_visit_version, customer_id: stop.customer_id,
      planned_20l: stop.water_planned_20l, planned_12l: stop.water_planned_12l,
      price_20l: stop.water_unit_price_20l, price_12l: stop.water_unit_price_12l,
      products: stop.dynamic_catalog?.products?.filter((item) => Number(item.planned_quantity) > 0).map((item) =>
        [item.id, item.planned_quantity, item.unit_price, item.snapshot_token]),
      container_types: stop.dynamic_catalog?.container_types?.map((item) => [item.id, item.historical_key]) })
  }

  changeCompactSalePayment() {
    const dialog = this.element.querySelector("[data-driver-compact-sale]")
    const method = dialog.querySelector("[name=compact_payment]:checked")?.value
    dialog.querySelector("[data-compact-sale-custom-method]").hidden = method !== "custom"
    dialog.querySelector("[data-compact-sale-amount]").hidden = method !== "custom"
    dialog.querySelector("[data-compact-sale-reference]").hidden = method !== "transfer" && !(method === "custom" && dialog.querySelector("[data-compact-sale-custom-select]").value === "transfer")
  }

  setCompactReturn(event) {
    const button = event.currentTarget
    const row = button.closest(".driver-compact-return")
    const input = row.querySelector("[data-compact-return-id]")
    row.querySelectorAll("[data-return-id]").forEach((option) => option.setAttribute("aria-pressed", String(option === button)))
    const custom = button.hasAttribute("data-return-custom")
    input.closest("label").hidden = !custom
    if (custom) input.focus()
    else input.value = button.dataset.returnQuantity
  }

  customCompactReturn(event) {
    const row = event.currentTarget.closest(".driver-compact-return")
    row.querySelectorAll("[data-return-id]").forEach((option) => option.setAttribute("aria-pressed", String(option.hasAttribute("data-return-custom"))))
  }

  closeCompactSale() {
    this.element.querySelector("[data-driver-compact-sale]")?.close()
    this.compactSaleStopId = null
    this.compactSaleSignature = null
  }

  openFullSaleFromCompact() {
    const stopId = this.compactSaleStopId
    const dialog = this.element.querySelector("[data-driver-compact-sale]")
    const choice = dialog.querySelector("[name=compact_payment]:checked")?.value
    const method = choice === "custom" ? dialog.querySelector("[data-compact-sale-custom-select]").value : choice
    const amount = dialog.querySelector("[data-compact-sale-payment-amount]").value
    const reference = dialog.querySelector("[data-compact-sale-payment-reference]").value.trim()
    const returns = Array.from(dialog.querySelectorAll("[data-compact-return-id]")).map((input) =>
      ({ id: Number(input.dataset.compactReturnId), key: input.dataset.compactReturnKey, quantity: Number(input.value) || 0 }))
    this.closeCompactSale()
    if (!stopId) return
    this.openCloseModalForStop(stopId, "delivered")
    if (method === "cash") this.waterCashTarget.value = amount
    if (method === "transfer") {
      this.waterTransferTarget.value = amount
      this.waterTransferReferenceTarget.value = reference
    }
    if (this.dynamicMode) {
      returns.forEach((item) => {
        const target = this.dynamicReturns.find((type) => type.id === item.id)
        if (target) target.returned = item.quantity
      })
      this.renderDynamicWater()
    } else {
      returns.forEach((item) => {
        if (item.key === "water_20l") this.waterReturned20Target.value = item.quantity
        if (item.key === "water_12l") this.waterReturned12Target.value = item.quantity
      })
    }
    this.updateWaterPending()
  }

  async submitCompactSale(event) {
    event.preventDefault()
    if (this.compactSaleSubmitting) return
    const dialog = this.element.querySelector("[data-driver-compact-sale]")
    const stop = this.findStop(this.compactSaleStopId)
    if (!stop || stop.status !== "pending" || this.compactSaleSnapshot(stop) !== this.compactSaleSignature) {
      const id = this.compactSaleStopId
      this.closeCompactSale()
      if (stop?.status === "pending") this.openCompactSale({ currentTarget: { dataset: { stopId: id } } })
      return this.showError("La visita cambió. Revisá los productos y precios actuales antes de confirmar.")
    }
    const choice = dialog.querySelector("[name=compact_payment]:checked")?.value || "none"
    const method = choice === "custom" ? dialog.querySelector("[data-compact-sale-custom-select]").value : choice
    const amount = dialog.querySelector("[data-compact-sale-payment-amount]").value
    let sale
    try {
      sale = stop.dynamic_catalog?.additional_products_enabled ?
        stop.dynamic_catalog.products.filter((product) => Number(product.planned_quantity) > 0).reduce((total, product) => total + BigInt(product.planned_quantity) * moneyToCents(product.unit_price), 0n) :
        waterSaleCents(stop, { water_delivered_20l: stop.water_planned_20l, water_delivered_12l: stop.water_planned_12l })
      if (method !== "none" && (moneyToCents(amount) <= 0n || moneyToCents(amount) > sale)) throw new Error("importe")
    } catch (_error) { return this.showError("Revisá el importe cobrado. Para cobrar deuda anterior usá las opciones completas.") }
    const returns = Array.from(dialog.querySelectorAll("[data-compact-return-id]"))
      .map((input) => ({ id: Number(input.dataset.compactReturnId), key: input.dataset.compactReturnKey, quantity: Number(input.value) }))
    if (returns.some((item) => !Number.isSafeInteger(item.quantity) || item.quantity < 0)) return this.showError("Revisá los envases retirados.")
    const button = dialog.querySelector("[type=submit]")
    this.compactSaleSubmitting = true
    try {
      const saved = await this.quickClosure({ currentTarget: button }, {
        payments: { cash: method === "cash" ? amount : "0", transfer: method === "transfer" ? amount : "0" },
        transfer_reference: method === "transfer" ? dialog.querySelector("[data-compact-sale-payment-reference]").value.trim() || null : null,
        returns
      })
      if (saved) this.closeCompactSale()
    } finally { this.compactSaleSubmitting = false }
  }

  async quickClosure(event, extras = null) {
    const stop = this.findStop(Number(event.currentTarget.dataset.stopId))
    if (!stop || stop.status !== "pending" || stop.pending_sync || stop.sync_error || !this.isOperationalDate()) return
    const button = event.currentTarget
    if (extras && this.compactSaleSnapshot(stop) !== this.compactSaleSignature) return this.showError("La visita cambió. Revisá la operación antes de confirmar.")
    const status = button.dataset.quickStatus
    button.disabled = true
    try {
      const delivered = status === "delivered"
      const dynamic = stop.dynamic_catalog?.additional_products_enabled === true
      const planned = dynamic ? stop.dynamic_catalog.products.filter((product) => Number(product.planned_quantity) > 0) : []
      if (delivered && (dynamic ? !planned.length || planned.some((product) => product.unit_price == null) :
        ![20, 12].some((size) => Number(stop[`water_planned_${size}l`] || 0) > 0) ||
        [20, 12].some((size) => Number(stop[`water_planned_${size}l`] || 0) > 0 && stop[`water_unit_price_${size}l`] == null))) {
        if (extras) this.closeCompactSale()
        this.openCloseModalForStop(stop.id, status)
        return false
      }
      const route = (this.snapshot?.routes || []).find((item) => item.stops.some((entry) => entry.id === stop.id))
      const loadEntries = dynamic ? planned.map((product) => [product.id, Number(product.planned_quantity)]) :
        (stop.dynamic_catalog?.products || []).filter((product) => product.historical_key).map((product) =>
          [product.id, Number(stop[`water_planned_${product.historical_key.replace("water_", "")}`] || 0)])
      if (delivered && this.snapshot?.load_control_mode === "strict" && this.loadShortages(route?.id, loadEntries).length) {
        if (extras) this.closeCompactSale()
        this.openCloseModalForStop(stop.id, status)
        return false
      }
      const coords = await this.captureQuickPosition()
      const payload = {
        stop_id: stop.id, customer_id: stop.customer_id, status,
        payload_version: dynamic ? 3 : 2, water_visit_version: stop.water_visit_version,
        failure_reason: status === "not_delivered" ? "absent" : null,
        ...(dynamic ? {
          product_lines: delivered ? planned.map((product) => ({ product_id: product.id, name: product.name,
            delivered_quantity: Number(product.planned_quantity), pending_quantity: 0, unit_price: product.unit_price,
            snapshot_token: product.snapshot_token, returnable_container_type_id: product.returnable_container_type_id,
            containers_per_unit: product.containers_per_unit })) : [],
          container_returns: [], water_extra_confirmed: false
        } : {
          water_delivered_20l: delivered ? Number(stop.water_planned_20l || 0) : 0,
          water_delivered_12l: delivered ? Number(stop.water_planned_12l || 0) : 0,
          water_returned_20l: 0, water_returned_12l: 0,
          water_pending_20l: 0, water_pending_12l: 0, water_extra_confirmed: false
        }),
        rescheduled_to_date: null, payments: { cash: "0", transfer: "0" },
        ...(status === "no_purchase" ? { quick_no_purchase: true } : {}),
        transfer_reference: null, overpayment_confirmed: false, overpayment_reason: null,
        receiver_name: null, driver_notes: null,
        recorded_latitude: coords?.lat ?? null, recorded_longitude: coords?.lon ?? null
      }
      if (extras && delivered) {
        payload.payments = extras.payments
        payload.transfer_reference = extras.transfer_reference
        if (dynamic) payload.container_returns = extras.returns.filter((item) => item.quantity > 0)
          .map((item) => ({ container_type_id: item.id, quantity: item.quantity }))
        else extras.returns.forEach((item) => {
          if (item.key === "water_20l" || item.key === "water_12l") payload[`water_returned_${item.key.slice(6)}`] = item.quantity
        })
      }
      const operationId = generateUuid()
      await this.saveClosurePayload(payload, [], null, operationId)
      if (status === "no_purchase") this.offerUndoVisit({ operation_id: operationId, action_type: "close_stop",
        date: this.dateValue, payload })
      else this.showSavedNotice(status === "delivered" ? "Venta guardada en el teléfono." : "Excepción guardada en el teléfono.")
      return true
    } catch (_error) {
      this.showError("No se pudo guardar en el teléfono. Revisá los datos y volvé a intentar.")
      return false
    }
    finally { button.disabled = false }
  }

  openCloseModalForStop(stopId, defaultStatus = "delivered", commercial = null, showDialog = true) {
    if (!this.isOperationalDate()) return
    const stop = this.findStop(stopId)
    if (!stop) return
    this.commercialClosureSelection = commercial

    this.dynamicMode = this.isWaterDelivery() && stop.dynamic_catalog?.additional_products_enabled === true
    this.closeDialogTarget.classList.toggle("driver-sale-only", this.snapshot?.operation_mode === "sale_only")
    this.closureVisitVersion = stop.water_visit_version
    this.stopIdTarget.value = stop.id
    this.closeTitleTarget.textContent = stop.customer_name
    this.statusInputTarget.value = ["delivered", "no_purchase", "partially_delivered", "not_delivered", "rescheduled"].includes(stop.status) ? stop.status : defaultStatus
    this.statusInputTarget.querySelectorAll("option").forEach((option) => {
      option.disabled = !!this.snapshot?.visit_only && ["delivered", "no_purchase", "partially_delivered"].includes(option.value)
    })
    this.collectedAmountTarget.value = stop.collected_amount ?? ""
    this.paymentMethodTarget.value = stop.payment_method || ""
    this.failureReasonTarget.value = stop.failure_reason || "absent"
    this.syncClosureSelects()
    this.rescheduleDateTarget.value = stop.rescheduled_to_date || ""
    this.pendingPackagesTarget.value = ""
    this.pendingMerchandiseTarget.value = ""
    this.waterBoxTarget.hidden = !this.snapshot?.water_enabled || !!this.snapshot?.visit_only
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
    if (!showDialog) return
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
    if (this.closeDialogTarget.open) this.closeDialogTarget.close()
    this.revisingOperationId = null
  }

  toggleClosureFields() {
    const st = this.statusInputTarget.value
    const waterProfile = this.isWaterDelivery()
    const isDelivered = st === "delivered"
    if (waterProfile) {
      const sale = st === "delivered" || st === "partially_delivered"
      if (this.hasWaterDetailsTarget) {
        this.waterDetailsTarget.hidden = !!this.snapshot?.visit_only
        this.waterDetailsTarget.open = sale
        this.waterDetailsTarget.querySelector("summary").textContent = sale ? "Productos y envases" : "Retirar envases sin venta (opcional)"
      }
      if (this.hasPaymentDetailsTarget) {
        this.paymentDetailsTarget.hidden = !!this.snapshot?.visit_only || this.snapshot?.operation_mode === "sale_only"
        this.paymentDetailsTarget.open = sale
        this.paymentDetailsTarget.querySelector("summary").textContent = sale ? "Cobro" : "Cobrar deuda anterior (opcional)"
      }
      if (this.hasReceiverBoxTarget) this.receiverBoxTarget.hidden = !sale
      if (this.hasWaterSaleTotalTarget) this.waterSaleTotalTarget.hidden = !!this.snapshot?.visit_only
      if (this.hasClosureSubmitTarget) this.closureSubmitTarget.textContent = st === "no_purchase" ? "Confirmar sin compra" : st === "not_delivered" ? "Confirmar visita no realizada" : "Guardar cierre"
    }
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
    const deliveredByType = new Map()
    this.dynamicProducts.forEach((product) => {
      if (product.returnable_container_type_id && product.container_snapshot_known) {
        const id = Number(product.returnable_container_type_id)
        deliveredByType.set(id, (deliveredByType.get(id) || 0) + product.delivered * Number(product.containers_per_unit || 0))
      }
    })
    const balances = this.findStop(Number(this.stopIdTarget.value))?.container_balances || []
    const hasContainers = deliveredByType.size > 0 || this.dynamicReturns.some((type) => type.returned > 0)
    const quantityControl = (kind, id, value, label) => `<div class="flex items-center gap-2"><button type="button" class="btn-ghost min-h-[44px] min-w-[44px]" aria-label="Disminuir ${this.esc(label)}" data-dynamic-kind="${kind}" data-dynamic-id="${id}" data-delta="-1" data-action="driver-pwa#changeDynamicQuantity">−</button><input type="number" min="0" step="1" inputmode="numeric" class="rh-input text-center" aria-label="${this.esc(label)}" value="${value}" data-dynamic-kind="${kind}" data-dynamic-id="${id}" data-action="input->driver-pwa#inputDynamicQuantity"><button type="button" class="btn-ghost min-h-[44px] min-w-[44px]" aria-label="Aumentar ${this.esc(label)}" data-dynamic-kind="${kind}" data-dynamic-id="${id}" data-delta="1" data-action="driver-pwa#changeDynamicQuantity">+</button></div>`
    this.dynamicWaterTarget.innerHTML = `<div class="space-y-3"><div class="font-bold text-[13px]">Productos entregados</div>
      ${this.dynamicProducts.map((p) => `<div class="rounded-xl border p-3 space-y-2" style="border-color:var(--stroke)"><div class="font-semibold">${this.esc(p.name)}</div><div class="text-[12px]" style="color:var(--muted)">Previstos: ${p.planned_quantity} · ${p.unit_price == null ? "Precio sin configurar" : `$${displayMoney(p.unit_price)} por ${this.esc({ unit: "unidad", pack: "pack", crate: "cajón" }[p.sale_unit] || p.sale_unit)}`}</div>${quantityControl("delivered", p.id, p.delivered, `Entregados ${p.name}`)}${partial ? `<div class="text-[12px]">Pendientes confirmados</div>${quantityControl("pending", p.id, p.pending, `Pendientes ${p.name}`)}` : ""}</div>`).join("")}
      ${addable.length ? `<details><summary class="btn-ghost min-h-[44px] cursor-pointer">+ Agregar producto</summary><label class="rh-field"><span>Buscar producto</span><input type="search" class="rh-input" data-action="input->driver-pwa#filterDynamicProducts"></label><div>${addable.map((p) => `<button type="button" class="btn-ghost w-full min-h-[44px]" data-dynamic-add="${p.id}" data-search-name="${this.esc(p.name.toLocaleLowerCase())}" data-action="driver-pwa#addDynamicProduct">${this.esc(p.name)} · $${displayMoney(p.unit_price)}</button>`).join("")}</div></details>` : ""}
      ${this.dynamicReturns.length ? `<details data-container-details ${hasContainers ? "open" : ""}><summary class="font-bold text-[13px] cursor-pointer min-h-[44px] flex items-center">Envases vacíos retirados</summary>
      ${deliveredByType.size ? `<button type="button" class="btn-ghost min-h-[44px] my-2" data-action="driver-pwa#copyDeliveredReturns">Retiré la misma cantidad que entregué</button>` : ""}
      ${this.dynamicReturns.map((type) => {
        const previous = balances.find((balance) => balance.type_id === type.id)
        const next = Number(previous?.quantity || 0) + (deliveredByType.get(type.id) || 0) - type.returned
        const provisional = this.findStop(Number(this.stopIdTarget.value))?.container_projection_provisional ? " · Provisorio" : ""
        const summary = previous?.opening_known ? `Registrados: ${previous.quantity} → ${next}${next < 0 ? " · Revisar diferencia" : ""}${provisional}` : previous?.historical_unverified ? `Dato histórico por confirmar · Anotá la variación de esta visita${provisional}` : `Cantidad inicial desconocida · cambio registrado: ${next >= 0 ? "+" : ""}${next}${provisional}`
        return `<div class="rounded-xl border p-3 space-y-2" style="border-color:var(--stroke)"><div class="font-semibold">${this.esc(type.name)}</div>${quantityControl("returned", type.id, type.returned, `Retirados ${type.name}`)}<div class="text-[12px]" style="color:var(--muted)" data-container-summary-id="${type.id}">${summary}</div></div>`
      }).join("")}</details>` : ""}</div>`
  }

  copyDeliveredReturns() {
    if (this.dynamicMode) {
      const totals = new Map()
      this.dynamicProducts.forEach((product) => {
        if (!product.returnable_container_type_id || !product.container_snapshot_known) return
        const id = Number(product.returnable_container_type_id)
        totals.set(id, (totals.get(id) || 0) + product.delivered * Number(product.containers_per_unit || 0))
      })
      this.dynamicReturns.forEach((type) => { type.returned = totals.get(type.id) || 0 })
      this.renderDynamicWater()
    } else {
      this.waterReturned20Target.value = this.waterDelivered20Target.value || 0
      this.waterReturned12Target.value = this.waterDelivered12Target.value || 0
      this.updateWaterPending()
    }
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
    this.updateClosureLoadWarning()
  }

  inputDynamicQuantity(event) {
    const input = event.currentTarget
    const value = Number(input.value || 0)
    const item = input.dataset.dynamicKind === "returned" ? this.dynamicReturns.find((p) => p.id === Number(input.dataset.dynamicId)) : this.dynamicProducts.find((p) => p.id === Number(input.dataset.dynamicId))
    if (!item) return
    item[input.dataset.dynamicKind] = Number.isSafeInteger(value) && value >= 0 && value <= 2147483647 ? value : -1
    this.updateDynamicContainerSummaries()
    this.updateWaterAccountSummary()
    this.updateClosureLoadWarning()
  }

  updateDynamicContainerSummaries() {
    const delivered = new Map()
    this.dynamicProducts.forEach((product) => {
      if (!product.returnable_container_type_id || !product.container_snapshot_known) return
      const id = Number(product.returnable_container_type_id)
      delivered.set(id, (delivered.get(id) || 0) + product.delivered * Number(product.containers_per_unit || 0))
    })
    if ([...delivered.values()].some((value) => value > 0)) this.dynamicWaterTarget.querySelector("[data-container-details]")?.setAttribute("open", "")
    const stop = this.findStop(Number(this.stopIdTarget.value))
    this.dynamicReturns.forEach((type) => {
      const element = this.dynamicWaterTarget.querySelector(`[data-container-summary-id="${type.id}"]`)
      if (!element) return
      const previous = stop?.container_balances?.find((balance) => Number(balance.type_id) === type.id)
      const next = Number(previous?.quantity || 0) + (delivered.get(type.id) || 0) - type.returned
      const provisional = stop?.container_projection_provisional ? " · Provisorio" : ""
      element.textContent = previous?.opening_known ? `Registrados: ${previous.quantity} → ${next}${next < 0 ? " · Revisar diferencia" : ""}${provisional}` : previous?.historical_unverified ? `Dato histórico por confirmar · Anotá la variación de esta visita${provisional}` : `Cantidad inicial desconocida · cambio registrado: ${next >= 0 ? "+" : ""}${next}${provisional}`
    })
  }

  changeDynamicQuantity(event) {
    const button = event.currentTarget
    const input = button.parentElement.querySelector("input")
    input.value = Math.max(0, Number(input.value || 0) + Number(button.dataset.delta))
    this.inputDynamicQuantity({ currentTarget: input })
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

  applyLocalDynamicOperation(snapshot, target, payload, operationId) {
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
      })
    }
    const deltas = new Map()
    lines.forEach((line) => {
      if (!line.returnable_container_type_id) return
      const id = Number(line.returnable_container_type_id)
      deltas.set(id, (deltas.get(id) || 0) + Number(line.delivered_quantity || 0) * Number(line.containers_per_unit || 0))
    })
    const returned = payload.container_returns || []
    returned.forEach((item) => {
      const id = Number(item.container_type_id)
      deltas.set(id, (deltas.get(id) || 0) - Number(item.quantity || 0))
    })
    this.projectLocalContainers(snapshot, target.customer_id, deltas, operationId)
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
      if (!product && planned === 0 && delivered === 0) {
        row.hidden = true
        addButton.hidden = true
        continue
      }
      const name = product?.name || `Bidón de ${size} L`
      const price = product ? product.unit_price : stop[`water_unit_price_${size}l`]
      row.querySelector(`[data-water-product-name="${size}"]`).textContent = name
      row.querySelector(`[data-water-product-info="${size}"]`).textContent = `Previstos: ${planned} · ${price == null ? "Precio sin configurar" : `$${Number(price).toLocaleString("es-AR")} por unidad`}`
      row.hidden = planned === 0 && delivered === 0
      addButton.hidden = !row.hidden || !product
      addButton.textContent = name
      if (!addButton.hidden) addable += 1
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

  updateWaterPending() {
    if (this.waterBoxTarget.hidden) return
    if (this.dynamicMode) {
      this.updateWaterAccountSummary()
      this.updateClosureLoadWarning()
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
      const summaries = [20, 12].flatMap((size) => {
        const type = stop.dynamic_catalog?.container_types?.find((item) => item.historical_key === `water_${size}l`)
        if (!type) return []
        const delivered = Number(this[`waterDelivered${size}Target`].value || 0)
        const returned = Number(this[`waterReturned${size}Target`].value || 0)
        const balance = stop.container_balances?.find((item) => Number(item.type_id) === type.id)
        if (!balance?.opening_known) return []
        const next = balance.quantity + delivered - returned
        return [`${size} L: ${balance.quantity} → ${next}${next < 0 ? " (revisar)" : ""}`]
      })
      if (summaries.length) this.waterPendingTarget.textContent += ` Envases registrados: ${summaries.join(" · ")}${stop.container_projection_provisional ? " · Provisorio" : ""}.`
      this.updateWaterAccountSummary()
      this.updateClosureLoadWarning()
    }
  }

  loadShortages(routeId, entries) {
    const route = (this.snapshot?.routes || []).find((item) => item.id === Number(routeId))
    if (!route?.load) return []
    return entries.filter(([, count]) => Number(count) > 0).filter(([id, count]) =>
      Number(count) > Number(route.load.products.find((item) => item.id === Number(id))?.available || 0))
      .map(([id, count]) => ({ name: route.load.products.find((item) => item.id === Number(id))?.name ||
        this.snapshot?.load_catalog?.find((item) => item.id === Number(id))?.name || `Producto #${id}`, count }))
  }

  loadShortageMessage(shortages) {
    return `La venta supera la carga registrada: ${shortages.map((item) => item.name).join(", ")}. ${this.snapshot?.load_control_mode === "strict" ? "Registrá una reposición antes de vender." : "La diferencia quedará para revisión."}`
  }

  closureLoadShortages() {
    const stop = this.findStop(Number(this.stopIdTarget.value))
    const route = (this.snapshot?.routes || []).find((item) => item.stops?.some((entry) => entry.id === stop?.id))
    if (!route) return []
    const entries = this.dynamicMode ? this.dynamicProducts.map((item) => [item.id, item.delivered]) :
      (stop.dynamic_catalog?.products || []).filter((item) => item.historical_key).map((item) =>
        [item.id, Number(this[`waterDelivered${item.historical_key.replace("water_", "")}Target`]?.value || 0)])
    return this.loadShortages(route.id, entries)
  }

  updateClosureLoadWarning() {
    if (!this.hasLoadWarningTarget) return
    const shortages = this.closureLoadShortages()
    this.loadWarningTarget.hidden = !shortages.length
    this.loadWarningTarget.textContent = shortages.length ? this.loadShortageMessage(shortages) : ""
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
      lines.push(`Datos actualizados ${this.snapshot.fetched_at ? `a las ${new Date(this.snapshot.fetched_at).toLocaleTimeString("es-AR", { hour: "2-digit", minute: "2-digit", hour12: false })}` : "sin conexión"}`)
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

  async postponeStop(event) {
    if (!this.isOperationalDate()) return
    const button = event.currentTarget
    const stopId = Number(button.dataset.stopId)
    const stop = this.findStop(stopId)
    if (!stop || stop.status !== "pending" || stop.pending_sync || stop.sync_error) return
    const options = button.closest(".driver-revisit-options")
    const payload = { stop_id: stopId, reason: options?.querySelector("[data-revisit-reason]")?.value.trim() || "",
      suggested_time: options?.querySelector("[data-revisit-time]")?.value || "",
      before_position: stop.position, before_postponed_at: stop.postponed_at,
      before_postponement_reason: stop.postponement_reason, before_postponement_time: stop.postponement_time,
      before_postponement_count: Number(stop.postponement_count || 0) }
    button.disabled = true
    try {
      const operation = { operation_id: generateUuid(), action_type: "postpone_stop",
        date: this.dateValue, client_recorded_at: new Date().toISOString(), payload, created_at: Date.now() }
      await OfflineDB.enqueueOperation(operation,
      (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))
      this.snapshot = this.mergeOperationsIntoSnapshot(this.snapshot, [operation])
      this.backToStops()
      this.refreshVisibleRoutes()
      await this.updatePendingBadge()
      this.offerUndoVisit(operation)
      if (navigator.onLine) this.syncNow()
    } catch (_error) {
      button.disabled = false
      this.showError("No se pudo guardar el repaso en el teléfono.")
    }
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
    if (waterProfile && this.snapshot?.load_control_mode === "strict" && this.closureLoadShortages().length) {
      this.showError(this.loadShortageMessage(this.closureLoadShortages()))
      return
    }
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
      customer_id: this.findStop(stopId)?.customer_id,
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
    if (this.commercialClosureSelection?.customer_id === payload.customer_id) {
      payload.commercial_opportunity_id = this.commercialClosureSelection.id
      payload.commercial_source_signature = this.commercialClosureSelection.source_signature
    }

    if (!this.isOperationalDate() || this.dateValue !== operationDate) {
      this.showError("Cambió la jornada. Conectate para validar la fecha antes de registrar un cierre.")
      return
    }
    await this.saveClosurePayload(payload, queuedEvidences, this.revisingOperationId, operationId, nowIso, operationDate)
    return true
  }

  async saveClosurePayload(payload, queuedEvidences = [], revisingOperationId = null,
    operationId = generateUuid(), nowIso = new Date().toISOString(), operationDate = this.dateValue) {
    if (!this.isOperationalDate() || this.dateValue !== operationDate) throw new Error("Cambió la jornada")
    await OfflineDB.enqueueClosure({
      operation_id: operationId,
      action_type: "close_stop",
      date: operationDate,
      client_recorded_at: nowIso,
      payload,
      created_at: Date.now()
    }, queuedEvidences, revisingOperationId,
    (snapshot, op) => this.mergeOperationsIntoSnapshot(snapshot, [op]))

    this.advanceRoutePosition(Number(payload.stop_id))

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
      let resolutionDetails = []
      {
        const url = new URL(`${this.syncUrlValue}/resoluciones`, window.location.origin)
        try {
          const response = await fetch(url, { headers: { Accept: "application/json" }, redirect: "manual", signal: AbortSignal.timeout(15000) })
          if (response.status === 401 || response.type === "opaqueredirect") {
            this.showSessionExpired()
            transientFailure = true
            return
          }
          if (!response.ok) { transientFailure = true; this.showTransientSyncError("No se pudieron consultar las conciliaciones. Los registros nuevos seguirán sincronizándose.") }
          else {
          const resolutions = await response.json()
          if (this.accountChanged) return
          resolvedIds = resolutions.resolved || []
          resolutionDetails = resolutions.details || []
          await OfflineDB.saveResolutions(resolutionDetails.map((item) => ({ ...item,
            date: item.date || ops.find((op) => op.operation_id === item.operation_id)?.date })))
          }
        } catch (_error) {
          transientFailure = true
          this.showTransientSyncError("No se pudieron consultar las conciliaciones. Los registros nuevos seguirán sincronizándose.")
        }
      }
      for (const op of ops) {
        if (this.accountChanged) break
        if (["rejected", "superseded"].includes(op.sync_state)) continue
        if (op.payload?.customer_creation_operation_id && ops.some((parent) =>
          parent.operation_id === op.payload.customer_creation_operation_id && parent.sync_state === "rejected")) continue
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
            if (op.action_type === "create_customer") {
              if (!Number.isSafeInteger(Number(data.customer_id)) || Number(data.customer_id) <= 0) throw new Error("Cliente sin identificador confirmado")
              await OfflineDB.resolveCreatedCustomer(op.operation_id, Number(data.customer_id))
              const local = this.opportunityCatalog?.customers?.find((item) => item.id === `local:${op.operation_id}`)
              if (local) local.id = Number(data.customer_id)
            }
            await this.refreshAndCompleteOperation(op, data.scheduled_date)
          } else if ([400, 404, 409, 422].includes(res.status)) {
            const data = await res.json().catch(() => ({}))
            if (data.code === "session_changed") {
              this.lockForAccountChange()
              break
            }
            const message = data.error_message || data.error || "No se pudo aplicar una operación por datos inválidos."
            if (op.action_type === "create_customer" && data.duplicate_candidate_ids?.length) {
              op.payload = { ...op.payload, duplicate_candidate_ids: data.duplicate_candidate_ids }
            }
            this.showError(`${message} Avisá a administración; el registro permanece en este teléfono.`)
            const date = data.scheduled_date || await OfflineDB.findOperationDate(op)
            this.loadGeneration++
            await OfflineDB.rejectOperationWithSnapshot(op, message, date)
            op.sync_state = "rejected"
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

          const receipt = ev.kind === "payment_receipt"
          const attachmentUrl = receipt ? `/repartidor/cobros/${ev.operation_id}/comprobante` :
            `/repartidor/paradas/${ev.stop_id}/evidencias`
          const res = await fetch(attachmentUrl, {
            method: "POST",
            redirect: "manual",
            signal: AbortSignal.timeout(15000),
            headers: {
              "Content-Type": "application/json",
              "X-CSRF-Token": csrf,
              Accept: "application/json"
            },
            body: JSON.stringify(receipt ? {
              client_company_id: this.companyIdValue,
              client_user_id: this.userIdValue,
              evidence_uuid: ev.evidence_uuid,
              signed_blob_id: ev.signed_blob_id
            } : {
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
            if (!data.id || (!receipt && data.evidence_uuid && data.evidence_uuid !== ev.evidence_uuid)) throw new Error("Confirmación de evidencia inválida")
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
              const detail = resolutionDetails.find((item) => item.operation_id === id)
              if (resolved.action_type === "create_customer" && detail?.resolution_decision === "discard") {
                await OfflineDB.archiveDiscardedCustomerDependents(id, detail.resolution_reason)
              }
              if (resolved.action_type === "create_customer" && detail?.customer_id) {
                await OfflineDB.resolveCreatedCustomer(id, detail.customer_id)
                this.syncRequested = true
              }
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
      if (ops.some((op) => ["create_order", "create_sale", "collect_payment", "create_customer", "create_schedule", "create_visit", "mark_commercial_opportunity"].includes(op.action_type))) await this.loadOpportunityCatalog()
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
    if (op.action_type === "collect_payment") {
      this.collectionResult = {
        name: this.opportunityCatalog?.customers?.find((customer) => customer.id === Number(op.payload?.customer_id))?.name || "Cliente",
        cash: op.payload?.payments?.cash || "0", transfer: op.payload?.payments?.transfer || "0"
      }
    }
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
    if (navigator.onLine) this.showError(message)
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
    this.pendingOperations = ops
    this.pendingOpportunities = ops.filter((op) => ["create_order", "create_sale", "collect_payment", "create_customer", "create_schedule", "create_visit"].includes(op.action_type))
    const pendingContainer = this.routesContainerTarget.querySelector("[data-driver-opportunities-pending]")
    if (pendingContainer) pendingContainer.innerHTML = this.pendingOpportunityHtml()
    const evs = await OfflineDB.listEvidences()
    const resolutions = await OfflineDB.listResolutions()
    const resolved = new Set(resolutions.map((item) => item.operation_id))
    const rejectedOps = ops.filter((op) => op.sync_state === "rejected" && !resolved.has(op.operation_id))
    this.syncIssues = [ ...await Promise.all(rejectedOps.map(async (op) => {
      const date = await OfflineDB.findOperationDate(op)
      const snapshot = date && await OfflineDB.loadSnapshot(date)
      const stop = snapshot?.routes?.flatMap((route) => route.stops || []).find((item) => Number(item.id) === Number(op.payload?.stop_id))
      const customer = this.opportunityCatalog?.customers?.find((item) => item.id === Number(op.payload?.customer_id))
      return { date, customer_name: stop?.customer_name || customer?.name,
        collection: op.action_type === "collect_payment", load: op.action_type === "replenish_load",
        closure: op.action_type === "close_stop", revisit: op.action_type === "postpone_stop",
        commercial: op.action_type === "mark_commercial_opportunity",
        error_message: op.error_message }
    })), ...evs.filter((ev) => ev.sync_state === "rejected").map((ev) => ({ date: ev.date,
      evidence: true, evidence_uuid: ev.evidence_uuid, receipt: ev.kind === "payment_receipt",
      error_message: ev.error_message })), ...resolutions,
      ...(await OfflineDB.listArchivedEvidences()).map((ev) => ({ date: ev.date, evidence: true,
        receipt: ev.kind === "payment_receipt", error_message: ev.error_message,
        resolution_reason: ev.resolution_reason, resolved_at: ev.resolved_at })),
      ...(await OfflineDB.listArchivedCustomerDependents()).map((entry) => ({
        date: entry.original.date, action: entry.original.action_type,
        error_message: "Alta de cliente descartada", resolution_reason: entry.resolution_reason,
        resolved_at: entry.resolved_at })) ]
    const rejected = rejectedOps.length + evs.filter((item) => item.sync_state === "rejected").length
    const pending = ops.filter((item) => !["rejected", "superseded"].includes(item.sync_state)).length + evs.filter((item) => item.sync_state !== "rejected").length
    this.pendingSyncCount = pending
    this.rejectedSyncCount = rejected
    if (this.hasPendingBadgeTarget) {
      const syncButton = this.pendingBadgeTarget.closest("button")
      syncButton.hidden = false
      this.pendingBadgeTarget.textContent = rejected > 0 ? `Atención (${rejected})` : pending > 0 ? `Guardado (${pending})` : navigator.onLine ? "Al día" : "Sin conexión"
      syncButton.title = rejected > 0 ? "Hay operaciones que requieren atención" : pending > 0 ? "Guardado en el teléfono; pendiente de confirmar" : "Sin conexión. Podés seguir trabajando"
    }
    this.updateIncidentBadge()
    if (this.section === "issues" || this.routesContainerTarget.querySelector("[aria-label='Estado del recorrido']")) this.renderRoutes()
  }

  async retryRejectedEvidence(event) {
    try {
      await OfflineDB.retryEvidence(event.currentTarget.dataset.evidenceUuid)
      await this.updatePendingBadge()
      if (navigator.onLine) this.syncNow()
    } catch (error) { this.showError(error.message) }
  }

  async archiveRejectedEvidence(event) {
    const reason = window.prompt("Explicá por qué se descarta este archivo. El original quedará guardado en este teléfono.")?.trim()
    if (!reason) return
    try {
      await OfflineDB.archiveRejectedEvidence(event.currentTarget.dataset.evidenceUuid, reason)
      await this.updatePendingBadge()
    } catch (error) { this.showError(error.message) }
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
    const brand = this.element.querySelector("[data-driver-brand-name]")
    if (brand) brand.textContent = ""
    const logo = this.element.querySelector(".driver-brand img")
    if (logo) logo.src = "/icon.png"
    document.querySelectorAll('link[rel="icon"], link[rel="apple-touch-icon"]').forEach((link) => { link.href = "/icon.png" })
    document.title = "Repartidor · RutaHoy"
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

  async captureQuickPosition() {
    if (!("geolocation" in navigator) || !("permissions" in navigator)) return null
    try {
      if ((await navigator.permissions.query({ name: "geolocation" })).state !== "granted") return null
    } catch (_error) { return null }
    return new Promise((resolve) => {
      const timer = setTimeout(() => resolve(null), 150)
      navigator.geolocation.getCurrentPosition(
        (pos) => {
          clearTimeout(timer)
          resolve({ lat: pos.coords.latitude, lon: pos.coords.longitude })
        },
        () => {
          clearTimeout(timer)
          resolve(null)
        },
        { maximumAge: 60000, timeout: 150, enableHighAccuracy: false }
      )
    })
  }

  esc(t) {
    return String(t ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]))
  }
}
