import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    this.modal = document.getElementById("modal")
    this.origin = null
    this.filterTimer = null
    this.refreshSerial = 0
    this.panelSerial = 0
    this.pollTimer = setInterval(() => {
      if (document.visibilityState === "visible" && this.element.querySelector(".ixWrap") &&
          !this.element.querySelector(".ixFilters:focus-within")) this.refresh()
    }, 5000)
    this.dirty = false
    this.modal?.addEventListener("input", this.markDirty = () => { this.dirty = true })
    this.modal?.addEventListener("cancel", this.cancel = event => {
      if (this.dirty && !window.confirm("¿Descartar los cambios de este formulario?")) event.preventDefault()
    })
    this.modal?.addEventListener("close", this.closed = () => { if (!this.reopening) this.afterClose() })
    if (new URLSearchParams(window.location.search).get("report") === "1") queueMicrotask(() => this.new())
  }

  disconnect() {
    clearTimeout(this.filterTimer)
    clearInterval(this.pollTimer)
    clearTimeout(this.previewTimer)
    this.previewRequest?.abort()
    if (this.cancel) this.modal?.removeEventListener("cancel", this.cancel)
    if (this.closed) this.modal?.removeEventListener("close", this.closed)
    if (this.markDirty) this.modal?.removeEventListener("input", this.markDirty)
    this.clearManualPhotos()
  }

  async new() {
    this.origin = this.element.querySelector('[data-action="incident-inbox#new"]')
    const incoming = new URLSearchParams(window.location.search)
    const query = new URLSearchParams()
    for (const key of ["date", "delivery_run_id", "visit_id"]) if (incoming.has(key)) query.set(key, incoming.get(key))
    await this.loadPanel(`/admin/incidencias/new${query.size ? `?${query}` : ""}`)
    this.manualChanged()
    if (incoming.get("report") === "1") {
      for (const key of ["report", "date", "delivery_run_id", "visit_id"]) incoming.delete(key)
      history.replaceState({}, "", `${window.location.pathname}${incoming.size ? `?${incoming}` : ""}`)
    }
  }

  manualChanged(event) {
    const form = this.modal?.querySelector(".ixManualForm")
    if (!form) return
    const runField = form.querySelector('[name="report[delivery_run_id]"]')
    if (!runField) return
    const run = runField.value
    const visit = form.querySelector('[name="report[visit_id]"]')
    Array.from(visit.options).forEach(option => { option.hidden = !!option.value && option.dataset.runId !== run })
    if (visit.selectedOptions[0]?.hidden) visit.value = ""
    const outcome = form.querySelector('[name="report[outcome]"]')
    const pending = form.querySelector("[data-manual-pending-check]")
    if (event?.target === pending) outcome.value = pending.checked ? "pending_notice" : "failed"
    if (event?.target === outcome && outcome.value === "partial") pending.checked = false
    Array.from(outcome.options).forEach(option => {
      option.hidden = visit.value ? option.value === "route_problem" ||
        (option.value === "partial" && !form.querySelector(`[data-manual-visit="${CSS.escape(visit.value)}"]`)) ||
        (option.value === "pending_notice" && !pending.checked) : option.value !== "route_problem"
    })
    if (outcome.selectedOptions[0]?.hidden) outcome.value = visit.value ? "failed" : "route_problem"
    form.querySelector("[data-manual-outcome]").hidden = !visit.value
    form.querySelector("[data-manual-pending]").hidden = !visit.value || outcome.value === "partial"
    const group = outcome.value === "route_problem" ? ["route"] : outcome.value === "partial" ? ["goods"] : ["visit", "goods"]
    const cause = form.querySelector('[name="report[cause_id]"]')
    Array.from(cause.options).forEach(option => { option.hidden = !!option.value && !group.includes(option.dataset.group) })
    if (cause.selectedOptions[0]?.hidden) cause.value = ""
    form.querySelector("[data-manual-vehicle]").hidden = !!visit.value
    const selectedCause = cause.selectedOptions[0]
    form.querySelector('[name="report[description]"]').required = selectedCause?.dataset.required === "true"
    form.querySelector('[name="report[description]"]').closest("label").querySelector("span").textContent = selectedCause?.dataset.required === "true" ? "Comentario (obligatorio)" : "Comentario (opcional)"
    form.querySelector("[data-manual-help]").textContent = outcome.value === "partial" ?
      "Se registrarán las cantidades entregadas y el saldo pendiente. La hoja original conservará el resultado parcial." :
      outcome.value === "route_problem" ? "El problema de ruta no cambia los resultados pendientes de las paradas." :
      outcome.value === "pending_notice" ? "La parada seguirá pendiente hasta que el conductor o Administración confirmen un resultado." :
      "La parada quedará como no realizada. Administración podrá coordinar otro intento."
    form.querySelectorAll("[data-manual-visit]").forEach(panel => {
      const active = outcome.value === "partial" && panel.dataset.manualVisit === visit.value
      panel.hidden = !active
      panel.querySelectorAll("input").forEach(input => {
        input.disabled = !active
        input.required = active && !!input.dataset.manualItem
      })
      if (active) {
        const rows = Array.from(panel.querySelectorAll("[data-manual-item]"))
        panel.querySelector("[data-manual-balance]").textContent = rows.every(row => row.value !== "") ?
          `Saldo: ${rows.map(row => `${Math.max(0, Number(row.dataset.planned) - Number(row.value))} ${row.dataset.unit}`).join(" · ")}` : "El saldo se mostrará al completar todas las cantidades."
      }
    })
  }

  manualSubmit(event) {
    const form = event.target
    if (!form.matches(".ixManualForm")) return
    const visit = form.querySelector('[name="report[visit_id]"]').value
    const outcome = form.querySelector('[name="report[outcome]"]').value
    const panel = form.querySelector(`[data-manual-visit="${CSS.escape(visit)}"]`)
    const rows = outcome === "partial" && panel ? Array.from(panel.querySelectorAll("[data-manual-item]")) : []
    form.querySelector('[name="report[items_json]"]').value = JSON.stringify(rows.map(row => ({ id: row.dataset.manualItem, delivered_quantity: row.value })))
  }

  manualContinue() {
    const form = this.modal.querySelector(".ixManualForm")
    const run = form.querySelector('[name="report[delivery_run_id]"]')
    const visit = form.querySelector('[name="report[visit_id]"]')
    const outcome = form.querySelector('[name="report[outcome]"]').value
    const context = form.querySelector("[data-manual-context]")
    const title = document.createElement("b")
    title.textContent = visit.value ? visit.selectedOptions[0].textContent.replace(/ · parada \d+$/, "") : run.selectedOptions[0]?.textContent || "En la ruta"
    const detail = document.createElement("small")
    detail.textContent = visit.value ? `${visit.selectedOptions[0].dataset.address || "Dirección no informada"} · ${context.dataset.date}` : "En la ruta"
    context.replaceChildren(title, document.createElement("br"), detail)
    this.modal.querySelector("#modtitle").textContent = { partial: "Entrega parcial", failed: "No pude entregar", route_problem: "Problema en ruta" }[outcome] || "Reportar incidencia"
    form.querySelector(".ixManualPickerStep").hidden = true
    form.querySelector(".ixManualReportStep").hidden = false
    this.modal.classList.remove("ixManualPicker")
    this.modal.classList.add("drawer", "ixSheet")
    this.manualChanged()
    this.modal.querySelector("#modtitle").focus()
  }

  manualBack() {
    const form = this.modal.querySelector(".ixManualForm")
    form.querySelector(".ixManualReportStep").hidden = true
    form.querySelector(".ixManualPickerStep").hidden = false
    this.modal.classList.remove("drawer", "ixSheet")
    this.modal.classList.add("ixManualPicker")
    form.querySelector('[name="report[visit_id]"]').focus()
  }

  manualPhotoPick() { this.modal.querySelector("[data-manual-photo]")?.click() }

  clearManualPhotos() {
    this.modal?.querySelectorAll("[data-manual-photo-url]").forEach(image => URL.revokeObjectURL(image.dataset.manualPhotoUrl))
  }

  manualPhotoPreview() {
    const input = this.modal.querySelector("[data-manual-photo]")
    const target = this.modal.querySelector("[data-manual-photos]")
    this.clearManualPhotos()
    target.replaceChildren()
    if (input.files.length > 4) {
      const warning = document.createElement("p")
      warning.textContent = "Podés adjuntar hasta 4 fotos. Quitá las sobrantes."
      target.append(warning)
    }
    Array.from(input.files).forEach((file, index) => {
      const card = document.createElement("div")
      card.className = "ixManualPhoto"
      const image = document.createElement("img")
      image.src = URL.createObjectURL(file)
      image.dataset.manualPhotoUrl = image.src
      image.alt = `Fotografía ${index + 1}: ${file.name}`
      const remove = document.createElement("button")
      remove.type = "button"
      remove.textContent = "Quitar"
      remove.setAttribute("aria-label", `Quitar fotografía ${file.name}`)
      remove.addEventListener("click", () => {
        const files = new DataTransfer()
        Array.from(input.files).forEach((selected, position) => { if (position !== index) files.items.add(selected) })
        input.files = files.files
        this.manualPhotoPreview()
      })
      card.append(image, remove)
      target.append(card)
    })
  }

  async navigate(event) {
    event.preventDefault()
    await this.refresh(event.currentTarget.href)
  }

  filter(event) {
    if (event.target.type === "search") {
      clearTimeout(this.filterTimer)
      this.filterTimer = setTimeout(() => this.applyFilter(), 250)
    } else this.applyFilter()
  }

  applyFilter() {
    const form = this.element.querySelector(".ixFilters")
    if (!form) return
    const query = new URLSearchParams(new FormData(form))
    this.refresh(`${form.action}?${query}`)
  }

  async refresh(url = window.location.href) {
    const serial = ++this.refreshSerial
    let response
    try {
      response = await fetch(url, { headers: { Accept: "text/html", "X-Requested-With": "XMLHttpRequest" }, credentials: "same-origin" })
    } catch {
      if (serial === this.refreshSerial) this.error("No se pudo actualizar la bandeja. Intentá nuevamente.")
      return
    }
    if (serial !== this.refreshSerial) return
    if (!response.ok) return this.error("No se pudo actualizar la bandeja. Intentá nuevamente.")
    const doc = new DOMParser().parseFromString(await response.text(), "text/html")
    if (serial !== this.refreshSerial) return
    const next = doc.querySelector(".ixWrap")
    const current = this.element.querySelector(".ixWrap")
    if (!next || !current) return this.error("La bandeja cambió. Recargá la página.")
    const active = document.activeElement
    const name = active?.name
    const selection = active?.selectionStart
    const scroll = window.scrollY
    current.replaceWith(next)
    history.replaceState({}, "", url)
    if (name) {
      const replacement = this.element.querySelector(`[name="${CSS.escape(name)}"]`)
      replacement?.focus({ preventScroll: true })
      if (replacement?.setSelectionRange && selection != null) replacement.setSelectionRange(selection, selection)
    }
    window.scrollTo(0, scroll)
  }

  async open(event) {
    this.origin = event.currentTarget
    await this.loadPanel(this.origin.dataset.url)
  }

  async loadPanel(url) {
    const serial = ++this.panelSerial
    let response
    try { response = await fetch(url, { credentials: "same-origin" }) }
    catch { if (serial === this.panelSerial) this.error("No se pudo abrir la incidencia. Revisá la conexión."); return }
    if (serial !== this.panelSerial) return
    if (!response.ok) return this.error("No se pudo abrir la incidencia.")
    this.clearManualPhotos()
    this.modal.classList.remove("drawer", "ixSheet", "ixManualPicker")
    this.modal.classList.add(...(url.startsWith("/admin/incidencias/new") ? ["ixManualPicker"] : ["drawer", "ixSheet"]))
    this.modal.innerHTML = await response.text()
    this.dirty = false
    this.modal.showModal()
    this.modal.querySelector(".modhead button")?.focus()
    this.initMap()
  }

  close() {
    if (this.dirty && !window.confirm("¿Descartar los cambios de este formulario?")) return
    this.modal?.close()
  }

  afterClose() {
    this.clearManualPhotos()
    this.dirty = false
    const origin = this.origin?.isConnected ? this.origin :
      Array.from(this.element.querySelectorAll("[data-url]")).find(node => node.dataset.url === this.origin?.dataset.url)
    const fallback = this.element.querySelector('.ixFilters input[type="search"]') || this.element.querySelector('[data-action="incident-inbox#new"]')
    const target = origin || fallback
    target?.focus({ preventScroll: true })
  }

  decision(event) {
    const choice = event.currentTarget.dataset.decision
    const form = this.modal.querySelector(".ixDecisionForm") || this.element.querySelector(".ixDecisionForm")
    form.hidden = false
    form.querySelector('[name="decision[action]"]').value = choice
    form.querySelector("[data-incident-inbox-decision-label]").textContent = { note: "Nota para el conductor", resolve: "¿Cómo se resolvió?", dismiss: "¿Por qué se descarta?" }[choice]
    form.querySelector("[data-incident-inbox-decision-submit]").textContent = { note: "Guardar nota", resolve: "Resolver", dismiss: "Descartar" }[choice];
    (this.modal?.open ? this.modal : this.element).querySelector("#modtitle").textContent = { note: "Añadir nota", resolve: "Resolver incidencia", dismiss: "Descartar incidencia" }[choice]
    this.hideMain()
    form.querySelector("textarea").focus()
  }

  retry(event) {
    const form = this.modal.querySelector(".ixRetryForm") || this.element.querySelector(".ixRetryForm")
    form.hidden = false;
    (this.modal?.open ? this.modal : this.element).querySelector("#modtitle").textContent = { today: "Reintentar hoy", later: "Reprogramar", other: "Asignar a otro conductor" }[event.currentTarget.dataset.retryMode]
    if (event.currentTarget.dataset.retryMode === "later") {
      const date = form.querySelector('[name="retry[date]"]')
      const next = new Date(`${date.value}T12:00:00`)
      next.setDate(next.getDate() + 1)
      date.value = next.toISOString().slice(0, 10)
    }
    this.hideMain()
    form.querySelector("input:not([type=hidden])")?.focus()
    this.previewRetry()
  }

  previewRetry() {
    clearTimeout(this.previewTimer)
    const root = this.modal?.open ? this.modal : this.element
    const form = root.querySelector(".ixRetryForm:not([hidden])")
    if (!form) return
    const output = form.querySelector("[data-incident-inbox-retry-preview]")
    const submit = form.querySelector("[type=submit]")
    const departure = form.querySelector('[name="retry[departure]"]').value
    if (!departure) { submit.disabled = true; output.textContent = "Elegí la hora de salida para comprobar disponibilidad."; return }
    submit.disabled = true
    output.textContent = "Comprobando disponibilidad…"
    this.previewTimer = setTimeout(async () => {
      this.previewRequest?.abort()
      this.previewRequest = new AbortController()
      try {
        const url = `${form.dataset.previewUrl}?${new URLSearchParams(new FormData(form))}`
        const response = await fetch(url, { credentials: "same-origin", headers: { Accept: "application/json" }, signal: this.previewRequest.signal })
        const body = await response.json()
        if (!form.isConnected || form.hidden) return
        if (!response.ok) { output.textContent = body.error || "No se pudo comprobar la vuelta."; submit.disabled = true; return }
        output.textContent = `Vuelta disponible · ${body.departure} · ${body.package_count ?? "paquetes sin dato"} paquetes${body.available_packages == null ? "" : ` · ${body.available_packages} lugares disponibles`}.`
        submit.disabled = false
      } catch (error) {
        if (error.name !== "AbortError") { output.textContent = "No se pudo comprobar la vuelta. Reintentá."; submit.disabled = true }
      }
    }, 250)
  }

  hideMain() {
    const root = this.modal?.open ? this.modal : this.element
    root.classList.add("ixEditing")
    root.querySelector("[data-incident-inbox-main-footer]").hidden = true
    root.querySelector(".ixChoices")?.setAttribute("hidden", "")
    this.dirty = false
  }

  cancelForm() {
    const root = this.modal?.open ? this.modal : this.element
    root.classList.remove("ixEditing")
    root.querySelector("#modtitle").textContent = root.querySelector(".ixTitle small")?.textContent?.match(/#\d+/)?.[0]?.replace("#", "Incidencia #") || "Incidencia"
    root.querySelectorAll(".ixDecisionForm,.ixRetryForm").forEach(form => { form.hidden = true; form.reset() })
    root.querySelector("[data-incident-inbox-main-footer]").hidden = false
    root.querySelector(".ixChoices")?.removeAttribute("hidden")
    this.dirty = false
  }

  async submit(event) {
    event.preventDefault()
    const form = event.currentTarget
    const submit = form.querySelector('[type="submit"]')
    submit.disabled = true
    try {
      const response = await fetch(form.action, { method: "POST", credentials: "same-origin", headers: { Accept: "application/json", "X-Requested-With": "XMLHttpRequest", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content }, body: new FormData(form) })
      if (!response.ok) {
        const body = await response.json().catch(() => ({}))
        return this.error(body.error || "No se pudo guardar. Revisá el caso y volvé a intentar.")
      }
      const result = await response.json()
      this.dirty = false
      if (this.modal?.open) {
        this.reopening = true
        this.modal.close()
        await this.refresh()
        await this.loadPanel(`/admin/incidencias/${result.incident_id}?panel=1`)
      } else window.location.reload()
    } catch {
      this.error("No se pudo conectar. El formulario sigue abierto para reintentar.")
    } finally {
      submit.disabled = false
      if (this.reopening) {
        this.reopening = false
        if (!this.modal?.open) this.afterClose()
      }
    }
  }

  initMap() {
    const container = this.modal.querySelector(".ixMap")
    if (!container || !window.L) return
    const lat = Number(container.dataset.incidentInboxMapLat)
    const lon = Number(container.dataset.incidentInboxMapLon)
    const map = window.L.map(container, { scrollWheelZoom: false }).setView([lat, lon], 15)
    window.L.tileLayer(container.dataset.incidentInboxTiles || "https://tile.openstreetmap.org/{z}/{x}/{y}.png", { maxZoom: 19, attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors' }).addTo(map)
    window.L.marker([lat, lon]).addTo(map)
    setTimeout(() => map.invalidateSize(), 120)
  }

  error(message) {
    const toast = document.getElementById("toast")
    if (toast) { toast.textContent = message; toast.hidden = false; toast.setAttribute("role", "alert") }
  }
}
