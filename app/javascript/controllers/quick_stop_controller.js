import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { photonPlaces } from "photon_places"

export default class extends Controller {
  static targets = ["form", "title", "operationId", "error", "customerQuery", "customerResults", "customerStatus", "chosenCustomer", "locationWarning", "customerId", "newCustomerFields", "name", "address", "city", "externalCode", "duplicates", "addressQuery", "addressResults", "locationStatus", "latitude", "longitude", "locationConfirmed", "merchandise", "itemRows", "workSection", "date", "recurring", "recurrenceFields", "weekday", "firstOccurrence", "draftChoices", "draftNotice", "runRevision", "save", "kindSelect", "timingSelect", "timingFields", "dayNotice", "dayRetry", "dayPlanningLink", "switchDialog", "switchText", "switchConfirm", "existingOrderId", "existingScheduleId", "existingRevision", "existingItemsRevision"]
  static values = { customersUrl: String, productsUrl: String, duplicatesUrl: String, draftsUrl: String, dayUrl: String, newCustomerUrl: String, photonUrl: String, context: String }

  connect() {
    this.customerMode = this.contextValue === "customers"
    this.dirty = false
    this.initialDraftChoices = [...this.draftChoicesTarget.children].map(row => row.cloneNode(true))
    this.draftDate = this.dateTarget.value
    this.itemIndex = 0
    this.customerRows = []; this.customerEpoch = 0; this.selectedCustomer = null; this.suggestedTiming = null; this.manualTiming = false; this.removedItemIds = new Set(); this.dayContext = null
    this.addItem()
    this.kindChanged()
    this.selectTiming()
    this.manualTiming = false
    this.initialState = this.formState()
    this.outsideCustomerClick = event => { if (!this.customerResultsTarget.hidden && !this.opener?.contains(event.target) && !this.customerResultsTarget.contains(event.target) && !this.customerQueryTarget.parentElement.contains(event.target)) this.closeCustomerChoices(this.customerMode && !!this.dayContext) }
    document.addEventListener("click", this.outsideCustomerClick)
  }

  disconnect() {
    clearTimeout(this.searchTimer)
    this.abort?.abort()
    this.addressAbort?.abort()
    this.draftsAbort?.abort()
    this.dayAbort?.abort()
    if (this.switchResolver) this.keepEditing()
    this.customerEpoch++
    document.removeEventListener("click", this.outsideCustomerClick)
  }

  open(event) {
    this.opener = event?.currentTarget || document.activeElement
    this.element.hidden = false
    if (this.customerMode) this.element.previousElementSibling?.setAttribute("inert", "")
    const alreadyFocused = document.activeElement === this.customerQueryTarget
    this.customerQueryTarget.focus()
    if (alreadyFocused) this.openCustomerChoices()
  }

  close() {
    if (this.customerMode && this.switchResolver) return
    const changed = this.hasUnsavedChanges()
    if (changed && !window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y continuar?")) return
    this.element.hidden = true
    if (this.customerMode) this.element.previousElementSibling?.removeAttribute("inert")
    this.dispatch("location", { detail: { clear: true } })
    if (changed) this.resetForm()
    this.opener?.focus()
  }

  escape(event) { if (event.key === "Escape" && !this.element.hidden) { event.preventDefault(); if (this.switchResolver) this.keepEditing(); else if (!this.customerResultsTarget.hidden) this.closeCustomerChoices(true); else this.close() } }
  formState() {
    return JSON.stringify({ fields: [...new FormData(this.formTarget)].filter(([key]) => !["authenticity_token", "operation_id"].includes(key)),
      searches: [...this.formTarget.querySelectorAll("input:not([name])")].map(input => input.value) })
  }
  hasUnsavedChanges() { return !this.element.hidden && !this.presetting && this.formState() !== this.initialState }
  markDirty() { this.dirty = true; this.presetting = false }

  resetForm() {
    clearTimeout(this.searchTimer); this.abort?.abort(); this.customerEpoch++
    this.draftsAbort?.abort()
    this.dayAbort?.abort()
    this.formTarget.reset()
    this.saveTarget.disabled = false
    this.operationIdTarget.value = crypto.randomUUID()
    this.customerIdTarget.value = ""
    this.chosenCustomerTarget.textContent = ""; this.customerStatusTarget.textContent = ""
    this.locationWarningTarget.hidden = true
    this.selectedCustomer = null; this.suggestedTiming = null; this.manualTiming = false; this.customerRows = []
    this.customerResultsTarget.replaceChildren()
    this.closeCustomerChoices(false)
    this.addressResultsTarget.replaceChildren()
    this.duplicatesTarget.replaceChildren()
    this.newCustomerFieldsTarget.hidden = true
    this.recurrenceFieldsTarget.hidden = true
    this.merchandiseTarget.hidden = false
    this.kindSelectTarget.value = "delivery"
    this.selectTiming()
    this.manualTiming = false
    this.saveTarget.textContent = "Agregar parada"
    this.titleTarget.textContent = "Agregar entrega o visita"
    this.draftChoicesTarget.replaceChildren(...this.initialDraftChoices.map(row => row.cloneNode(true)))
    this.draftDate = this.dateTarget.value
    this.draftNoticeTarget.textContent = ""
    this.itemRowsTarget.replaceChildren()
    this.removedItemIds.clear()
    this.itemIndex = 0
    this.addItem()
    this.errorTarget.hidden = true
    this.dirty = false
    this.firstOccurrenceTarget.textContent = ""
    if (this.customerMode) {
      this.existingOrderIdTarget.value = ""; this.existingScheduleIdTarget.value = ""; this.existingRevisionTarget.value = ""; this.existingItemsRevisionTarget.value = ""
      this.dayItemsCount = 0; this.dayContext = null
      this.workSectionTarget.hidden = false
      this.formTarget.querySelector("[name='quick_stop[notes]']").value = ""
      this.dayNoticeTarget.hidden = true; this.dayNoticeTarget.textContent = ""
      this.dayNoticeTarget.dataset.state = ""
      this.dayRetryTarget.hidden = true; this.dayPlanningLinkTarget.hidden = true
      this.updateCustomerSaveLabel()
    }
    this.initialState = this.formState()
  }

  validateForm() {
    if (!this.customerIdTarget.value && (this.newCustomerFieldsTarget.hidden || ![this.nameTarget, this.addressTarget, this.cityTarget].every(input => input.value.trim()))) {
      return this.fail("Elegí un cliente o completá nombre, calle y localidad.", this.newCustomerFieldsTarget.hidden ? this.customerQueryTarget : [this.nameTarget, this.addressTarget, this.cityTarget].find(input => !input.value.trim()))
    }
    if (this.kind() === "delivery") {
      const valid = [...this.itemRowsTarget.querySelectorAll(".quick-stop-item")].some(row =>
        (row.querySelector("[name$='[product_id]']")?.value || row.querySelector("[name$='[description]']")?.value.trim()) && row.querySelector("[name$='[quantity]']")?.value)
      if (!valid) return this.fail("Agregá un producto o ítem manual con cantidad.", this.itemRowsTarget.querySelector("input[type=search]"))
    }
    if (!this.dateTarget.value) return this.fail("Elegí una fecha.", this.dateTarget)
    if (this.customerMode && (!this.dayNoticeTarget.dataset.state || this.dayNoticeTarget.dataset.state === "error" || this.saveTarget.disabled)) return this.fail("Esperá la consulta de esta fecha o reintentá antes de guardar.")
    if (this.recurringTarget.checked && !this.weekdayTargets.some(input => input.checked)) return this.fail("Elegí al menos un día semanal.", this.weekdayTargets[0])
    const ending = this.formTarget.querySelector('[name="quick_stop[ends_on]"]')
    if (this.recurringTarget.checked && ending.value && ending.value < this.firstOccurrence) return this.fail("La fecha final debe ser posterior a la primera entrega.", ending)
    return true
  }

  fail(message, field = null) { this.errorTarget.textContent = message; this.errorTarget.hidden = false; (field || this.errorTarget).scrollIntoView({ block: "center" }); field?.focus(); return false }
  kind() { return this.formTarget.querySelector("[name='quick_stop[operation_kind]']:checked")?.value }
  kindChanged() {
    this.merchandiseTarget.hidden = this.kind() === "visit"
    this.kindSelectTarget.value = this.kind()
    if (this.customerMode) this.updateCustomerSaveLabel()
    else this.saveTarget.textContent = this.kind() === "visit" ? "Agregar visita" : "Agregar parada"
  }
  selectKind() {
    this.formTarget.querySelector(`[name='quick_stop[operation_kind]'][value='${this.kindSelectTarget.value}']`).checked = true
    this.kindChanged()
  }
  selectTiming() {
    const mode = this.timingSelectTarget.value
    this.timingFieldsTarget.hidden = !["preferred", "window"].includes(mode)
    this.timingFieldsTarget.querySelector("[data-timing-preferred]").hidden = mode !== "preferred"
    this.timingFieldsTarget.querySelector("[data-timing-window]").hidden = mode !== "window"
    for (const input of this.timingFieldsTarget.querySelectorAll("input")) if (input.closest("[hidden]")) input.value = ""
    this.manualTiming = true
  }
  recurrenceChanged() {
    this.recurrenceFieldsTarget.hidden = !this.recurringTarget.checked
    this.dateChanged()
  }
  previewRecurrence() {
    this.firstOccurrence = null
    if (!this.recurringTarget.checked || !this.dateTarget.value) { this.firstOccurrenceTarget.textContent = ""; return }
    const weekdays = new Set(this.weekdayTargets.filter(input => input.checked).map(input => Number(input.value)))
    if (!weekdays.size) { this.firstOccurrenceTarget.textContent = "Elegí al menos un día semanal."; return }
    const start = new Date(`${this.dateTarget.value}T12:00:00Z`)
    for (let offset = 0; offset < 7; offset++) {
      const candidate = new Date(start); candidate.setUTCDate(start.getUTCDate() + offset)
      if (weekdays.has(candidate.getUTCDay() || 7)) {
        this.firstOccurrence = candidate.toISOString().slice(0, 10)
        break
      }
    }
    const end = this.formTarget.querySelector('[name="quick_stop[ends_on]"]')?.value
    this.firstOccurrenceTarget.textContent = end && end < this.firstOccurrence ?
      `La fecha final es anterior a la primera entrega (${this.firstOccurrence}).` :
      `Primera entrega: ${new Intl.DateTimeFormat("es-AR", { weekday: "long", day: "numeric", month: "long", timeZone: "UTC" }).format(new Date(`${this.firstOccurrence}T12:00:00Z`))}.`
  }
  async dateChanged() {
    if (this.customerMode) { this.updateCustomerSaveLabel(); await this.refreshDay(); return }
    this.draftsAbort?.abort()
    const requested = this.dateTarget.value
    this.previewRecurrence()
    if (!requested) return
    const destinationDate = this.firstOccurrence || requested
    const chosen = this.formTarget.querySelector("[name='quick_stop[destination]']:checked")
    const chosenId = chosen && this.draftChoicesTarget.contains(chosen) ? chosen.value : null
    const chosenRevision = this.runRevisionTarget.value
    const sameDate = destinationDate === this.draftDate
    this.draftNoticeTarget.textContent = ""
    if (!sameDate) {
      if (chosenId) {
        this.draftNoticeTarget.textContent = "La primera entrega cambió de fecha; elegí una hoja para el nuevo día o dejala sin ruta."
        this.formTarget.querySelector("[name='quick_stop[destination]'][value='unassigned']").checked = true
      }
      this.runRevisionTarget.value = ""
      this.draftChoicesTarget.replaceChildren()
    }
    const controller = new AbortController(); this.draftsAbort = controller
    try {
      const response = await fetch(`${this.draftsUrlValue}?${new URLSearchParams({ date: destinationDate })}`, { signal: controller.signal, credentials: "same-origin" })
      if (!response.ok) throw new Error("Borradores no disponibles")
      const rows = await response.json()
      if (this.dateTarget.value !== requested || (this.firstOccurrence || requested) !== destinationDate) return
      const available = sameDate && rows.some(row => String(row.id) === chosenId)
      this.draftChoicesTarget.replaceChildren()
      rows.forEach(row => {
        const label = document.createElement("label")
        const input = document.createElement("input")
        input.type = "radio"; input.name = "quick_stop[destination]"; input.value = row.id; input.dataset.revision = row.revision
        input.addEventListener("change", event => this.destinationChanged(event))
        if (available && String(row.id) === chosenId) input.checked = true
        label.append(input, document.createTextNode(` Agregar a ${row.name}`))
        this.draftChoicesTarget.append(label)
      })
      this.draftDate = destinationDate
      if (available) {
        // Keep the revision the user reviewed. A concurrent change must fail validation on save.
        this.runRevisionTarget.value = chosenRevision
      } else if (chosenId && sameDate) {
        this.formTarget.querySelector("[name='quick_stop[destination]'][value='unassigned']").checked = true
        this.runRevisionTarget.value = ""
        this.draftNoticeTarget.textContent = "La hoja elegida ya no está disponible; elegí otra o dejá la parada sin ruta."
      }
    } catch (error) { if (error.name !== "AbortError") this.fail("No pudimos cargar los borradores de esta fecha. Podés dejar la parada sin ruta o crear una hoja nueva.") }
  }

  updateCustomerSaveLabel() {
    if (!this.customerMode || !this.dateTarget.value) return
    const date = new Date(`${this.dateTarget.value}T12:00:00Z`)
    if (Number.isNaN(date.valueOf())) return
    const short = new Intl.DateTimeFormat("es-AR", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" }).format(date).replaceAll(".", "")
    this.saveTarget.textContent = `Guardar para el ${short}`
  }

  workState() {
    const field = name => this.formTarget.querySelector(`[name='quick_stop[${name}]']`)?.value || ""
    const items = [...(this.itemRowsTarget.children || [])].map(row => ["id", "product_id", "description", "quantity", "unit"]
      .map(name => row.querySelector(`[name$='[${name}]']`)?.value || "").concat(row.querySelector("input[type=search]")?.value || ""))
    return JSON.stringify({ kind: this.kind(), notes: field("notes"), timing: this.timingSelectTarget.value,
      preferred: field("preferred_time"), from: field("window_start"), to: field("window_end"), items,
      removed: [...this.removedItemIds].sort() })
  }

  hasWorkEdits() { return !!this.dayContext && this.workState() !== this.dayContext.baselineWork }

  confirmSwitch(kind) {
    if (!this.hasSwitchDialogTarget) return Promise.resolve(window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y continuar?"))
    if (this.switchResolver) return Promise.resolve(false)
    this.switchTextTarget.textContent = `La carga actual tiene cambios sin guardar. Si cambiás de ${kind}, se descartarán.`
    this.switchConfirmTarget.textContent = `Descartar cambios y cambiar de ${kind}`
    this.switchDialogTarget.oncancel = event => { event.preventDefault(); this.keepEditing() }
    this.switchDialogTarget.showModal()
    return new Promise(resolve => { this.switchResolver = resolve })
  }

  finishSwitch(confirmed) {
    if (!this.switchResolver) return
    const resolve = this.switchResolver; this.switchResolver = null
    this.switchDialogTarget.close()
    resolve(confirmed)
  }
  keepEditing() { this.finishSwitch(false) }
  discardAndSwitch() { this.finishSwitch(true) }

  clearDayWork() {
    this.existingOrderIdTarget.value = ""; this.existingScheduleIdTarget.value = ""; this.existingRevisionTarget.value = ""; this.existingItemsRevisionTarget.value = ""
    this.formTarget.querySelector("[name='quick_stop[notes]']").value = ""
    this.formTarget.querySelector("[name='quick_stop[operation_kind]'][value='delivery']").checked = true
    this.kindChanged()
    if (this.itemRowsTarget.replaceChildren) { this.itemRowsTarget.replaceChildren(); this.itemIndex = 0; this.addItem() }
    this.removedItemIds.clear(); this.dayItemsCount = 0
    this.timingSelectTarget.value = "none"; this.selectTiming(); this.manualTiming = false
    this.dayPlanningLinkTarget.hidden = true
  }

  retryDay() { return this.refreshDay() }

  async refreshDay() {
    if (!this.customerMode) return
    this.dayAbort?.abort()
    const previous = this.dayContext
    this.dayNoticeTarget.hidden = true; this.dayNoticeTarget.textContent = ""
    this.dayNoticeTarget.dataset.state = "loading"
    this.removedItemIds ||= new Set()
    this.saveTarget.disabled = true
    this.dayRetryTarget.hidden = true; this.dayPlanningLinkTarget.hidden = true
    const customerId = this.customerIdTarget.value, date = this.dateTarget.value
    if (!customerId || !date) return
    const before = this.formState(), edited = this.hasWorkEdits()
    const request = new AbortController(); this.dayAbort = request
    try {
      const response = await fetch(`${this.dayUrlValue}?${new URLSearchParams({ customer_id: customerId, date })}`, { credentials: "same-origin", signal: request.signal })
      if (!response.ok) throw new Error("No pudimos revisar las paradas de esta fecha.")
      const day = await response.json()
      if (request.signal.aborted || this.customerIdTarget.value !== customerId || this.dateTarget.value !== date) return
      if (this.formState() !== before) throw new Error("El formulario cambió mientras se consultaba la fecha. Volvé a elegirla para revisar la parada.")
      const sameDay = previous?.customerId === customerId && previous.date === date
      const carryNew = edited && previous?.customerId === customerId && previous.state === "new" && day.state === "new"
      const keepSame = edited && sameDay && previous.state === day.state &&
        this.existingRevisionTarget.value === (day.revision || "") && this.existingItemsRevisionTarget.value === (day.items_revision || "")
      if (edited && !carryNew && !keepSame) {
        if (!await this.confirmSwitch(previous?.customerId === customerId ? "fecha" : "cliente")) {
          if (previous) {
            this.dateTarget.value = previous.date
            this.customerIdTarget.value = previous.customerId
            this.updateCustomerSaveLabel()
          }
          this.dayNoticeTarget.textContent = previous?.notice || ""
          this.dayNoticeTarget.dataset.state = previous?.state || ""
          this.dayNoticeTarget.hidden = !previous?.notice
          this.dayPlanningLinkTarget.hidden = !["assigned", "multiple", "cancelled"].includes(previous?.state)
          if (!this.dayPlanningLinkTarget.hidden) this.dayPlanningLinkTarget.href = `/admin/planificar-rutas?date=${encodeURIComponent(previous.date)}`
          this.saveTarget.disabled = !previous || ["assigned", "multiple", "cancelled"].includes(previous.state)
          this.dateTarget.focus()
          return
        }
      }
      if (request.signal.aborted || this.customerIdTarget.value !== customerId || this.dateTarget.value !== date) return
      if (!carryNew && !keepSame) this.clearDayWork()
      this.existingOrderIdTarget.value = day.order_id || ""
      this.existingScheduleIdTarget.value = day.schedule_id || ""
      this.existingRevisionTarget.value = day.revision || ""
      this.existingItemsRevisionTarget.value = day.items_revision || ""
      const messages = {
        existing: "Ya figura en este día. Editá el pedido de esta fecha; los productos existentes se conservan hasta que los quites.",
        scheduled: "Ya figura en este día. Editá solo esta fecha; la plantilla semanal se conserva.",
        assigned: "Ya está incluido en una ruta de esta fecha. Revisalo en Planificar rutas.",
        cancelled: "La parada de esta fecha fue cancelada. Revisala en Planificar rutas.",
        multiple: "Hay varias paradas para este cliente en esta fecha. Revisalas en Planificar rutas.",
        new: "Parada puntual. No se repetirá la semana siguiente."
      }
      this.dayNoticeTarget.textContent = messages[day.state] || ""
      this.dayNoticeTarget.hidden = !messages[day.state]
      this.dayNoticeTarget.dataset.state = day.state
      this.dayRetryTarget.hidden = true
      this.dayPlanningLinkTarget.hidden = !["assigned", "multiple", "cancelled"].includes(day.state)
      if (!this.dayPlanningLinkTarget.hidden) this.dayPlanningLinkTarget.href = `/admin/planificar-rutas?date=${encodeURIComponent(date)}`
      if (this.hasTitleTarget) {
        const weekday = new Intl.DateTimeFormat("es-AR", { weekday: "long", day: "numeric", timeZone: "UTC" }).format(new Date(`${date}T12:00:00Z`)).replace(",", "")
        this.titleTarget.textContent = ["existing", "scheduled"].includes(day.state) ? `Editar ${day.operation_kind === "visit" ? "visita" : "pedido"} del ${weekday}` : "Agregar entrega o visita"
      }
      this.saveTarget.disabled = ["assigned", "multiple", "cancelled"].includes(day.state)
      if (["existing", "scheduled", "new"].includes(day.state) && !carryNew && !keepSame) {
        this.dayItemsCount = day.items?.length || 0
        this.formTarget.querySelector("[name='quick_stop[notes]']").value = day.notes || ""
        this.formTarget.querySelector(`[name='quick_stop[operation_kind]'][value='${day.operation_kind || "delivery"}']`).checked = true
        this.kindChanged()
        if (Array.isArray(day.items)) {
          this.removedItemIds.clear()
          this.itemRowsTarget.replaceChildren(); this.itemIndex = 0
          for (const item of day.items) this.addItem(item)
          if (!this.itemRowsTarget.children.length) this.addItem()
        }
      }
      if (!this.manualTiming) {
        this.timingSelectTarget.value = day.time_preference || "none"
        this.selectTiming()
        for (const field of ["preferred_time", "window_start", "window_end"]) {
          this.formTarget.querySelector(`[name='quick_stop[${field}]']`).value = day[field] || ""
        }
        this.manualTiming = false
      }
      this.dayContext = { customerId, date, state: day.state, notice: this.dayNoticeTarget.textContent,
        baselineWork: carryNew || keepSame ? previous.baselineWork : this.workState() }
      if (!carryNew && !keepSame) this.initialState = this.formState()
    } catch (error) {
      if (error.name !== "AbortError" && !request.signal.aborted && this.customerIdTarget.value === customerId && this.dateTarget.value === date) {
        this.dayNoticeTarget.textContent = error.message || "No pudimos revisar esta fecha. Reintentá antes de guardar."
        this.dayNoticeTarget.hidden = false
        this.dayNoticeTarget.dataset.state = "error"
        this.dayRetryTarget.hidden = false
        this.saveTarget.disabled = true
      }
    } finally {
      if (this.presetting) { this.initialState = this.formState(); this.presetting = false }
    }
  }
  destinationChanged(event) { this.runRevisionTarget.value = event.target.dataset.revision || "" }

  newCustomer() {
    if (this.customerMode) {
      if (this.hasUnsavedChanges() && !window.confirm("¿Salir de la carga actual para crear un cliente?")) return
      this.element.hidden = true
      this.element.previousElementSibling?.removeAttribute("inert")
      this.resetForm()
      document.querySelector("turbo-frame#modal").src = this.newCustomerUrlValue
      return
    }
    this.dirty = true
    this.customerIdTarget.value = ""
    this.selectedCustomer = null; this.customerQueryTarget.value = ""
    this.closeCustomerChoices(false)
    this.chosenCustomerTarget.textContent = "Completá nombre, calle y localidad."
    this.locationWarningTarget.hidden = true
    this.newCustomerFieldsTarget.hidden = false
    this.nameTarget.focus()
    if (this.customerMode) this.refreshDay()
  }

  openCustomerChoices() {
    if (this.element.hidden || !this.newCustomerFieldsTarget.hidden) return
    this.customerResultsTarget.hidden = false
    this.customerQueryTarget.setAttribute("aria-expanded", "true")
    this.customerQueryTarget.removeAttribute("aria-activedescendant")
    this.customerSearchQuery = ""
    this.loadCustomers("", 1)
  }

  closeCustomerChoices(restore = false) {
    clearTimeout(this.searchTimer); this.abort?.abort(); this.customerEpoch++
    this.customerResultsTarget.hidden = true
    this.customerQueryTarget.setAttribute("aria-expanded", "false")
    this.customerQueryTarget.removeAttribute("aria-activedescendant")
    if (restore) {
      this.customerQueryTarget.value = this.selectedCustomer?.name || ""; this.customerIdTarget.value = this.selectedCustomer?.id || ""
      this.chosenCustomerTarget.textContent = this.selectedCustomer ? `${this.selectedCustomer.address}, ${this.selectedCustomer.city}` : ""
      this.locationWarningTarget.hidden = !this.selectedCustomer || this.selectedCustomer.located
      if (this.customerMode && this.dayContext?.customerId === String(this.customerIdTarget.value))
        this.saveTarget.disabled = ["assigned", "multiple", "cancelled", "error"].includes(this.dayNoticeTarget.dataset.state)
    }
    if (this.customerMode) this.workSectionTarget.hidden = false
    this.activeCustomerIndex = -1
  }

  searchCustomers() {
    if (this.customerMode) this.dayAbort?.abort()
    this.customerIdTarget.value = ""; this.chosenCustomerTarget.textContent = ""
    if (this.customerMode && this.dayContext) { this.workSectionTarget.hidden = true; this.saveTarget.disabled = true }
    clearTimeout(this.searchTimer); this.abort?.abort(); this.customerEpoch++
    this.customerRows = []; this.nextCustomerPage = null; this.activeCustomerIndex = -1
    this.customerResultsTarget.replaceChildren(); this.customerStatusTarget.textContent = "Buscando clientes…"
    this.customerResultsTarget.hidden = false; this.customerQueryTarget.setAttribute("aria-expanded", "true")
    const query = this.customerQueryTarget.value.trim()
    this.searchTimer = setTimeout(() => this.loadCustomers(query, 1), 200)
  }

  async loadCustomers(query, page) {
    if (page > 1 && this.loadingCustomers) return new Promise(resolve => { (this.customerLoadWaiters ||= []).push(resolve) })
    if (page > 1 && !this.nextCustomerPage) return
    if (page === 1) { this.abort?.abort(); (this.customerLoadWaiters || []).splice(0).forEach(resolve => resolve()); this.customerEpoch++; this.customerRows = []; this.nextCustomerPage = null; this.activeCustomerIndex = -1; this.customerResultsTarget.replaceChildren(); this.customerSearchQuery = query; this.loadingCustomers = false }
    const epoch = this.customerEpoch, controller = new AbortController(); this.abort = controller
    this.loadingCustomers = true; this.customerStatusTarget.textContent = "Cargando clientes…"
    try {
      const response = await fetch(`${this.customersUrlValue}?${new URLSearchParams({ picker: "1", q: query, page })}`, { signal: controller.signal, credentials: "same-origin" })
      if (!response.ok) throw new Error("Catálogo no disponible")
      const data = await response.json()
      if (epoch !== this.customerEpoch || this.customerResultsTarget.hidden) return
      this.customerRows.push(...data.customers)
      this.nextCustomerPage = data.next_page
      data.customers.forEach((row, index) => {
        const option = document.createElement("div")
        option.id = `quick-stop-customer-${row.id}`; option.className = "quick-stop-customer-option"
        option.setAttribute("role", "option"); option.setAttribute("aria-selected", String(String(row.id) === this.customerIdTarget.value))
        option.innerHTML = `<span><strong></strong><small></small></span><span class="quick-stop-code"></span>`
        option.querySelector("strong").textContent = row.name
        option.querySelector("small").textContent = `${row.address}, ${row.city}${row.located ? "" : " · Ubicación pendiente"}`
        option.querySelector(".quick-stop-code").textContent = row.external_code || `#${row.id}`
        option.addEventListener("pointerdown", event => event.preventDefault())
        option.addEventListener("click", () => this.chooseCustomer(row))
        this.customerResultsTarget.append(option)
      })
      this.customerResultsTarget.dataset.total = `${data.total} clientes activos`
      this.customerStatusTarget.textContent = data.total ? `${this.customerRows.length} de ${data.total} clientes activos` : "Sin resultados. Podés crear un cliente."
    } catch (error) {
      if (error.name !== "AbortError" && epoch === this.customerEpoch) {
        this.customerStatusTarget.textContent = "No se pudo cargar el catálogo. Reintentá."
        this.customerResultsTarget.insertAdjacentHTML("beforeend", '<button type="button" class="text-action" data-action="quick-stop#retryCustomers">Reintentar</button>')
      }
    } finally { if (epoch === this.customerEpoch) { this.loadingCustomers = false; (this.customerLoadWaiters || []).splice(0).forEach(resolve => resolve()) } }
  }

  retryCustomers() { this.loadCustomers(this.customerQueryTarget.value.trim(), 1) }
  customerScrolled() { const list = this.customerResultsTarget; if (this.nextCustomerPage && list.scrollTop + list.clientHeight >= list.scrollHeight - 40) this.loadCustomers(this.customerSearchQuery, this.nextCustomerPage) }
  customerKeydown(event) {
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault()
      if (this.customerResultsTarget.hidden) { this.openCustomerChoices(); return }
      const next = this.activeCustomerIndex + (event.key === "ArrowDown" ? 1 : -1)
      if (next >= this.customerRows.length && this.nextCustomerPage) { const epoch = this.customerEpoch; this.loadCustomers(this.customerSearchQuery, this.nextCustomerPage).then(() => { if (epoch === this.customerEpoch) this.setActiveCustomer(next) }) }
      else this.setActiveCustomer(Math.max(0, Math.min(next, this.customerRows.length - 1)))
    } else if (event.key === "Enter" && !this.customerResultsTarget.hidden) {
      event.preventDefault(); if (this.activeCustomerIndex >= 0) this.chooseCustomer(this.customerRows[this.activeCustomerIndex])
    } else if (event.key === "Escape" && !this.customerResultsTarget.hidden) {
      event.preventDefault(); event.stopPropagation(); this.closeCustomerChoices(true)
    } else if (event.key === "Tab") this.closeCustomerChoices(this.customerMode && !!this.dayContext)
  }
  setActiveCustomer(index) {
    if (index < 0 || index >= this.customerRows.length) return
    this.activeCustomerIndex = index
    const option = this.customerResultsTarget.children[index]
    this.customerQueryTarget.setAttribute("aria-activedescendant", option.id)
    option.scrollIntoView({ block: "nearest" })
  }
  async clearCustomer() {
    if (this.customerMode && this.customerIdTarget.value && this.hasWorkEdits() && !await this.confirmSwitch("cliente")) return
    if (this.customerMode) { this.dayAbort?.abort(); this.clearDayWork(); this.dayContext = null; this.dayNoticeTarget.hidden = true; this.workSectionTarget.hidden = false; this.saveTarget.disabled = true }
    this.customerIdTarget.value = ""; this.selectedCustomer = null; this.customerQueryTarget.value = ""; this.chosenCustomerTarget.textContent = ""
    this.locationWarningTarget.hidden = true
    this.newCustomerFieldsTarget.hidden = true
    const alreadyFocused = document.activeElement === this.customerQueryTarget
    this.customerQueryTarget.focus()
    if (alreadyFocused) this.openCustomerChoices()
    if (this.customerMode) this.refreshDay()
  }

  async chooseCustomer(row, { focusProduct = true, initial = false } = {}) {
    if (!row.active) return this.fail("El cliente está inactivo. Reactivalo desde Clientes antes de agregar una parada.")
    if (this.customerMode && this.dayContext && this.dayContext.customerId !== String(row.id)) {
      if (this.hasWorkEdits() && !await this.confirmSwitch("cliente")) { this.closeCustomerChoices(true); this.customerQueryTarget.focus(); return }
      this.dayAbort?.abort(); this.clearDayWork(); this.dayContext = null
    }
    this.presetting = initial
    this.dirty = true
    this.customerIdTarget.value = row.id
    this.selectedCustomer = row
    this.customerQueryTarget.value = row.name
    this.chosenCustomerTarget.textContent = `${row.address}, ${row.city}`
    this.locationWarningTarget.hidden = !!row.located
    this.newCustomerFieldsTarget.hidden = true
    this.closeCustomerChoices(false)
    if (this.customerMode) this.workSectionTarget.hidden = false
    this.customerStatusTarget.textContent = ""
    const timing = ["preferred_time", "window_start", "window_end"]
    const suggested = Object.fromEntries(timing.map(field => [field, row[`usual_${field}`] || ""]))
    if (suggested.window_start && suggested.window_end) suggested.preferred_time = ""
    else { suggested.window_start = ""; suggested.window_end = "" }
    if (!this.manualTiming) {
      timing.forEach(field => { const input = this.formTarget.querySelector(`[name='quick_stop[${field}]']`); if (input) input.value = suggested[field] })
      this.timingSelectTarget.value = suggested.window_start ? "window" : suggested.preferred_time ? "preferred" : "none"
      this.selectTiming(); this.manualTiming = false
    }
    this.suggestedTiming = suggested
    if (this.customerMode) this.refreshDay()
    if (focusProduct) this.itemRowsTarget.querySelector("input[type=search]")?.focus()
  }
  timingEdited() { this.manualTiming = true }

  async checkDuplicates() {
    const values = { name: this.nameTarget.value, address: this.addressTarget.value, city: this.cityTarget.value,
      external_code: this.externalCodeTarget.value, phone: this.formTarget.querySelector("[name='quick_stop[customer][phone]']")?.value || "" }
    try {
      const response = await fetch(`${this.duplicatesUrlValue}?${new URLSearchParams(values)}`, { credentials: "same-origin" })
      if (!response.ok) throw new Error("Búsqueda no disponible")
      const rows = await response.json()
      this.duplicatesTarget.replaceChildren()
      if (rows.length) {
        const label = document.createElement("p"); label.textContent = "Encontramos clientes parecidos. ¿Querés utilizar uno existente?"; this.duplicatesTarget.append(label)
        this.renderChoices(this.duplicatesTarget, rows, row => `${row.name} · ${row.address}, ${row.city}${row.active ? "" : " · inactivo: reactivá en Clientes"}`, row => this.chooseCustomer(row), false, row => row.active)
      }
    } catch { this.fail("No pudimos buscar clientes parecidos. Podés continuar; el servidor volverá a comprobarlos al guardar.") }
  }

  async searchAddress() {
    clearTimeout(this.addressTimer)
    this.addressAbort?.abort()
    this.addressResultsTarget.replaceChildren()
    const query = this.addressQueryTarget.value.trim()
    if (query.length < 3) return
    this.addressTimer = setTimeout(async () => {
      const controller = new AbortController(); this.addressAbort = controller
      try {
        const url = new URL(this.photonUrlValue, window.location.origin)
        url.search = new URLSearchParams({ q: query, limit: "6", countrycode: "ar" })
        const response = await fetch(url, { signal: controller.signal, credentials: "omit" })
        if (!response.ok) throw new Error("Direcciones no disponibles")
        const places = photonPlaces((await response.json()).features || [])
        if (this.addressQueryTarget.value.trim() !== query) return
        this.renderChoices(this.addressResultsTarget, places, place => `${place.label}${place.completeAddress ? "" : " · dirección incompleta"}`, place => this.chooseAddress(place))
      } catch (error) { if (error.name !== "AbortError") this.locationStatusTarget.textContent = "No pudimos verificar la dirección. Podés guardar con ubicación pendiente." }
    }, 350)
  }

  chooseAddress(place) {
    this.addressTarget.value = place.address || this.addressTarget.value
    this.cityTarget.value = place.city || this.cityTarget.value
    this.latitudeTarget.value = place.latitude
    this.longitudeTarget.value = place.longitude
    this.locationConfirmedTarget.value = String(place.completeAddress)
    this.locationStatusTarget.textContent = place.completeAddress ? "Punto propuesto. Revisá la calle y ajustá el marcador en el mapa si hace falta." : "Dirección incompleta. Ajustá el marcador y verificá calle y altura, o guardá con ubicación pendiente."
    this.addressResultsTarget.replaceChildren()
    this.dispatch("location", { detail: { latitude: place.latitude, longitude: place.longitude } })
  }

  addressChanged() {
    this.locationConfirmedTarget.value = "false"
    this.locationStatusTarget.textContent = "La dirección cambió. Volvé a verificarla o guardá con ubicación pendiente."
    this.dispatch("location", { detail: { clear: true } })
  }

  locationAdjusted(event) {
    this.latitudeTarget.value = event.detail.latitude
    this.longitudeTarget.value = event.detail.longitude
    this.locationConfirmedTarget.value = "true"
    this.locationStatusTarget.textContent = "Punto ajustado en el mapa."
  }

  addItem(item = null) {
    if (item?.currentTarget) item = null
    const index = this.itemIndex++
    const row = document.createElement("div"); row.className = "quick-stop-item"
    row.innerHTML = `<div class="quick-stop-product-line"><label>Producto<input type="search" autocomplete="off" placeholder="Ej. Agua mineral" maxlength="255" data-action="input->quick-stop#searchProduct" data-item-index="${index}"></label><button type="button" class="quick-stop-remove-item" aria-label="Quitar producto" data-action="quick-stop#removeItem"><svg class="icon" width="17" height="17" aria-hidden="true"><use href="#i-trash"/></svg></button></div><div class="quick-stop-results" data-product-results="${index}"></div><input type="hidden" name="quick_stop[items][][id]"><input type="hidden" name="quick_stop[items][][product_id]"><input type="hidden" name="quick_stop[items][][description]"><div class="quick-stop-two"><label>Cantidad<input type="number" name="quick_stop[items][][quantity]" min="0.001" max="999999999" step="any" value="${this.customerMode ? "1" : ""}" data-action="keydown.enter->quick-stop#nextItem"></label><label>Unidad<select name="quick_stop[items][][unit]">${Object.entries({ unit: "Unidad", pack: "Paquete", bag: "Bolsa", box: "Caja", kg: "kg", g: "g", l: "L" }).map(([unit, label]) => `<option value="${unit}" ${unit === "box" ? "selected" : ""}>${label}</option>`).join("")}</select></label></div>`
    this.itemRowsTarget.append(row)
    if (item) {
      row.querySelector("input[type=search]").value = item.description || ""
      for (const field of ["id", "product_id", "description", "unit", "quantity"]) row.querySelector(`[name$='[${field}]']`).value = item[field] ?? ""
    }
  }

  removeItem(event) {
    const row = event.currentTarget.closest(".quick-stop-item")
    const id = row?.querySelector("[name$='[id]']")?.value
    if (this.customerMode && id) this.removedItemIds.add(id)
    row?.remove()
    if (!this.itemRowsTarget.children.length) this.addItem()
  }

  nextItem(event) {
    event.preventDefault()
    const row = event.currentTarget.closest(".quick-stop-item")
    if (!row.querySelector("[name$='[quantity]']")?.value ||
        !(row.querySelector("[name$='[product_id]']")?.value || row.querySelector("[name$='[description]']")?.value.trim())) return
    const last = this.itemRowsTarget.lastElementChild
    if (last !== row && !last.querySelector("[name$='[quantity]']")?.value) { last.querySelector("input[type=search]")?.focus(); return }
    this.addItem()
    this.itemRowsTarget.lastElementChild.querySelector("input[type=search]")?.focus()
  }

  async searchProduct(event) {
    const input = event.target, row = input.closest(".quick-stop-item"), query = input.value.trim()
    const results = row.querySelector("[data-product-results]"); results.replaceChildren()
    row.querySelector("[name$='[product_id]']").value = ""
    row.querySelector("[name$='[description]']").value = query
    if (query.length < 2) return
    const response = await fetch(`${this.productsUrlValue}?${new URLSearchParams({ q: query })}`, { credentials: "same-origin" })
    if (!response.ok || input.value.trim() !== query) return
    this.renderChoices(results, await response.json(), product => `${product.name}${product.sku ? ` · ${product.sku}` : ""}`, product => {
      input.value = product.name
      row.querySelector("[name$='[product_id]']").value = product.id
      row.querySelector("[name$='[description]']").value = product.name
      row.querySelector("[name$='[unit]']").value = product.unit
      results.replaceChildren()
      row.querySelector("[name$='[quantity]']")?.focus()
    })
  }

  renderChoices(container, rows, label, choose, clear = true, enabled = () => true) {
    if (clear) container.replaceChildren()
    rows.forEach(row => {
      const button = document.createElement("button"); button.type = "button"; button.className = "quick-stop-choice"
      button.textContent = label(row); button.disabled = !enabled(row); button.addEventListener("click", () => choose(row)); container.append(button)
    })
  }

  async submit(event) {
    event.preventDefault()
    if (!this.validateForm()) return
    this.saveTarget.disabled = true; this.saveTarget.textContent = "Guardando…"; this.errorTarget.hidden = true
    try {
      const data = new FormData(this.formTarget)
      if (this.customerMode) for (const id of this.removedItemIds) data.append("quick_stop[removed_item_ids][]", id)
      if (this.customerMode && this.kind() === "visit" && this.dayItemsCount) {
        if (!window.confirm("Esta visita tiene mercadería cargada. ¿Querés quitar todos sus productos solo de esta fecha?")) { this.saveTarget.disabled = false; this.kindChanged(); return }
        data.set("quick_stop[clear_merchandise_confirmed]", "1")
      }
      if (this.kind() === "visit") for (const key of [...data.keys()]) if (key.startsWith("quick_stop[items]")) data.delete(key)
      if (!this.recurringTarget.checked) data.delete("quick_stop[weekdays][]")
      const response = await fetch(this.formTarget.action, { method: "POST", credentials: "same-origin", body: data, headers: { Accept: "application/json" } })
      const result = await response.json()
      if (!response.ok) {
        if (result.duplicate) this.renderChoices(this.duplicatesTarget, [result.duplicate], row => `${row.name} · ${row.address}${row.active ? "" : " · inactivo: reactivá en Clientes"}`, row => this.chooseCustomer(row), true, row => row.active)
        throw new Error(result.error || "No se pudo guardar")
      }
      this.initialState = this.formState()
      if (this.element.dataset.integrated === "true") {
        this.element.hidden = true
        this.resetForm()
        this.opener?.focus()
        this.dispatch("created", { detail: result })
        return
      }
      if (this.customerMode) {
        this.element.hidden = true
        this.element.previousElementSibling?.removeAttribute("inert")
        this.resetForm()
        this.opener?.focus()
        this.dispatch("created", { detail: result })
        return
      }
      Turbo.visit(result.redirect_url)
    } catch (error) { this.fail(error.message || "Sin conexión. Reintentá cuando vuelva la conexión."); this.saveTarget.disabled = false; this.kindChanged() }
  }
}
