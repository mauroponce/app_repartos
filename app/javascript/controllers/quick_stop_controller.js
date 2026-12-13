import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { photonPlaces } from "photon_places"

export default class extends Controller {
  static targets = ["form", "operationId", "error", "customerQuery", "customerResults", "chosenCustomer", "customerId", "newCustomerFields", "name", "address", "city", "externalCode", "duplicates", "addressQuery", "addressResults", "locationStatus", "latitude", "longitude", "locationConfirmed", "merchandise", "itemRows", "date", "recurring", "recurrenceFields", "weekday", "firstOccurrence", "draftChoices", "draftNotice", "runRevision", "save"]
  static values = { customersUrl: String, productsUrl: String, duplicatesUrl: String, draftsUrl: String, photonUrl: String }

  connect() {
    this.dirty = false
    this.initialDraftChoices = [...this.draftChoicesTarget.children].map(row => row.cloneNode(true))
    this.draftDate = this.dateTarget.value
    this.itemIndex = 0
    this.addItem()
    this.kindChanged()
    this.initialState = this.formState()
  }

  disconnect() {
    clearTimeout(this.searchTimer)
    this.abort?.abort()
    this.addressAbort?.abort()
    this.draftsAbort?.abort()
  }

  open(event) {
    this.opener = event?.currentTarget || document.activeElement
    this.element.hidden = false
    this.customerQueryTarget.focus()
  }

  close() {
    const changed = this.hasUnsavedChanges()
    if (changed && !window.confirm("Tenés cambios sin guardar. ¿Querés descartarlos y continuar?")) return
    this.element.hidden = true
    this.dispatch("location", { detail: { clear: true } })
    if (changed) this.resetForm()
    this.opener?.focus()
  }

  escape(event) { if (event.key === "Escape" && !this.element.hidden) { event.preventDefault(); this.close() } }
  formState() {
    return JSON.stringify({ fields: [...new FormData(this.formTarget)].filter(([key]) => !["authenticity_token", "operation_id"].includes(key)),
      searches: [...this.formTarget.querySelectorAll("input:not([name])")].map(input => input.value) })
  }
  hasUnsavedChanges() { return !this.element.hidden && this.formState() !== this.initialState }
  markDirty() { this.dirty = true }

  resetForm() {
    this.draftsAbort?.abort()
    this.formTarget.reset()
    this.operationIdTarget.value = crypto.randomUUID()
    this.customerIdTarget.value = ""
    this.chosenCustomerTarget.textContent = "Elegí un cliente o creá uno nuevo."
    this.customerResultsTarget.replaceChildren()
    this.addressResultsTarget.replaceChildren()
    this.duplicatesTarget.replaceChildren()
    this.newCustomerFieldsTarget.hidden = true
    this.recurrenceFieldsTarget.hidden = true
    this.merchandiseTarget.hidden = false
    this.saveTarget.textContent = "Agregar entrega"
    this.draftChoicesTarget.replaceChildren(...this.initialDraftChoices.map(row => row.cloneNode(true)))
    this.draftDate = this.dateTarget.value
    this.draftNoticeTarget.textContent = ""
    this.itemRowsTarget.replaceChildren()
    this.itemIndex = 0
    this.addItem()
    this.errorTarget.hidden = true
    this.dirty = false
    this.firstOccurrenceTarget.textContent = ""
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
    if (this.recurringTarget.checked && !this.weekdayTargets.some(input => input.checked)) return this.fail("Elegí al menos un día semanal.", this.weekdayTargets[0])
    const ending = this.formTarget.querySelector('[name="quick_stop[ends_on]"]')
    if (this.recurringTarget.checked && ending.value && ending.value < this.firstOccurrence) return this.fail("La fecha final debe ser posterior a la primera entrega.", ending)
    return true
  }

  fail(message, field = null) { this.errorTarget.textContent = message; this.errorTarget.hidden = false; (field || this.errorTarget).scrollIntoView({ block: "center" }); field?.focus(); return false }
  kind() { return this.formTarget.querySelector("[name='quick_stop[operation_kind]']:checked")?.value }
  kindChanged() {
    this.merchandiseTarget.hidden = this.kind() === "visit"
    this.saveTarget.textContent = this.kind() === "visit" ? "Agregar visita" : "Agregar entrega"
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
  destinationChanged(event) { this.runRevisionTarget.value = event.target.dataset.revision || "" }

  newCustomer() {
    this.dirty = true
    this.customerIdTarget.value = ""
    this.chosenCustomerTarget.textContent = "Cliente nuevo · completá los tres campos obligatorios."
    this.newCustomerFieldsTarget.hidden = false
    this.nameTarget.focus()
  }

  async searchCustomers() {
    clearTimeout(this.searchTimer)
    this.abort?.abort()
    const query = this.customerQueryTarget.value.trim()
    this.customerResultsTarget.replaceChildren()
    if (query.length < 2) return
    this.searchTimer = setTimeout(async () => {
      const controller = new AbortController(); this.abort = controller
      try {
        const response = await fetch(`${this.customersUrlValue}?${new URLSearchParams({ q: query })}`, { signal: controller.signal, credentials: "same-origin" })
        if (!response.ok) throw new Error("Búsqueda no disponible")
        const customers = await response.json()
        if (this.customerQueryTarget.value.trim() !== query) return
        this.renderChoices(this.customerResultsTarget, customers, row => `${row.name} · ${row.address}, ${row.city}${row.external_code ? ` · ${row.external_code}` : ""}${row.active ? "" : " · inactivo: reactivá en Clientes"}`, row => this.chooseCustomer(row), true, row => row.active)
      } catch (error) { if (error.name !== "AbortError") this.fail("No se pudieron buscar clientes. Intentá nuevamente.") }
    }, 250)
  }

  chooseCustomer(row) {
    if (!row.active) return this.fail("El cliente está inactivo. Reactivalo desde Clientes antes de agregar una parada.")
    this.dirty = true
    this.customerIdTarget.value = row.id
    this.chosenCustomerTarget.textContent = `${row.name} · ${row.address}, ${row.city}${row.located ? "" : " · Ubicación pendiente"}`
    this.newCustomerFieldsTarget.hidden = true
    this.customerResultsTarget.replaceChildren()
    const timing = ["preferred_time", "window_start", "window_end"]
    if (timing.every(field => !this.formTarget.querySelector(`[name='quick_stop[${field}]']`)?.value)) {
      timing.forEach(field => { const input = this.formTarget.querySelector(`[name='quick_stop[${field}]']`); if (input) input.value = row[`usual_${field}`] || "" })
    }
    this.itemRowsTarget.querySelector("input[type=search]")?.focus()
  }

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

  addItem() {
    const index = this.itemIndex++
    const row = document.createElement("div"); row.className = "quick-stop-item"
    row.innerHTML = `<label>Buscar producto<input type="search" autocomplete="off" data-action="input->quick-stop#searchProduct" data-item-index="${index}"></label><div class="quick-stop-results" data-product-results="${index}"></div><input type="hidden" name="quick_stop[items][][product_id]"><label>Descripción manual<input name="quick_stop[items][][description]" maxlength="255"></label><div class="quick-stop-two"><label>Unidad<select name="quick_stop[items][][unit]">${["unit", "pack", "bag", "box", "kg", "g", "l"].map(unit => `<option value="${unit}">${unit}</option>`).join("")}</select></label><label>Cantidad<input type="number" name="quick_stop[items][][quantity]" min="0.001" max="999999999" step="any" data-action="keydown.enter->quick-stop#nextItem"></label></div>`
    this.itemRowsTarget.append(row)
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
    if (query.length < 2) return
    const response = await fetch(`${this.productsUrlValue}?${new URLSearchParams({ q: query })}`, { credentials: "same-origin" })
    if (!response.ok || input.value.trim() !== query) return
    this.renderChoices(results, await response.json(), product => `${product.name}${product.sku ? ` · ${product.sku}` : ""}`, product => {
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
      Turbo.visit(result.redirect_url)
    } catch (error) { this.fail(error.message || "Sin conexión. Reintentá cuando vuelva la conexión."); this.saveTarget.disabled = false; this.kindChanged() }
  }
}
