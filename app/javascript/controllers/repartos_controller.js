import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["row", "search", "status", "count", "empty", "zeroState", "filterPanel", "tableContent", "viewSwitch", "mapSection", "mapToggle", "tableToggle", "tableSection", "clearButton", "finishOrdering"]

  connect() {
    this.map = this.application.getControllerForElementAndIdentifier(this.element, "map")
    this.mutationVersion = 0
    this.refreshSequence = 0
    this.mutationBusy = false
    this.ordering = false
    if (new URLSearchParams(window.location.search).get("view") === "map") this.showMap()
    else this.showTable()
    this.navigate = event => this.retainFilters(event)
    this.submitDate = event => this.retainDateFilters(event)
    document.addEventListener("click", this.navigate, true)
    document.addEventListener("submit", this.submitDate, true)
    this.applyFilters(false)
    this.element.dataset.repartosReady = "true"
  }

  disconnect() {
    clearTimeout(this.timer)
    this.request?.abort()
    document.removeEventListener("click", this.navigate, true)
    document.removeEventListener("submit", this.submitDate, true)
    delete this.element.dataset.repartosReady
  }

  retainFilters(event) {
    if (event.target.closest?.("[popovertarget]")) this.positionMenu(event)
    const link = event.target.closest("a[href]")
    if (!link || link.origin !== window.location.origin || link.pathname !== window.location.pathname) return
    const url = new URL(link.href)
    if (this.view !== "map") url.searchParams.delete("view")
    else url.searchParams.set("view", "map")
    if (link.dataset.resetFilter || link.dataset.filterAction) {
      link.href = url.toString()
      return
    }
    if (url.searchParams.has("selection") && this.statusTarget.value === "unassigned") {
      url.searchParams.delete("visit_status")
      if (this.searchTarget.value.trim()) url.searchParams.set("search", this.searchTarget.value.trim())
      link.href = url.toString()
      return
    }
    if (url.searchParams.get("visit_status") === "unassigned") {
      link.href = url.toString()
      return
    }
    for (const [key, value] of [["search", this.searchTarget.value.trim()], ["visit_status", this.statusTarget.value]]) {
      if (value) url.searchParams.set(key, value)
      else url.searchParams.delete(key)
    }
    link.href = url.toString()
  }

  retainDateFilters(event) {
    const form = event.target
    if (!(form instanceof HTMLFormElement) || form.method.toLowerCase() !== "get" || new URL(form.action).pathname !== window.location.pathname || !form.querySelector('input[name="date"]')) return
    for (const [key, value] of [["search", this.searchTarget.value.trim()], ["visit_status", this.statusTarget.value], ["view", this.view === "map" ? "map" : ""]]) {
      let input = form.querySelector(`input[name="${key}"]`)
      if (key === "view" && !value) {
        input?.remove()
        continue
      }
      if (!input) {
        input = document.createElement("input")
        input.type = "hidden"
        input.name = key
        form.append(input)
      }
      input.value = value
    }
  }

  filter() { this.applyFilters(true) }

  clear() {
    this.searchTarget.value = ""
    this.statusTarget.value = ""
    this.applyFilters(true)
  }

  applyFilters(updateUrl) {
    const query = this.searchTarget.value.trim().toLocaleLowerCase("es-AR")
    const status = this.statusTarget.value
    const ids = []
    for (const row of this.element.querySelectorAll('[data-repartos-target~="row"]')) {
      const rowStatus = row.dataset.status
      const closed = this.element.dataset.pastDay === "true" ? ["visited", "delivered", "no_purchase", "partially_delivered", "not_delivered"].includes(rowStatus) : !["pending", "unassigned", "unresolved"].includes(rowStatus)
      const matchesStatus = !status || rowStatus === status || (status === "unresolved" && rowStatus === "unassigned") || (status === "closed" && closed) || (status === "pending" && rowStatus === "unassigned") || (status === "sale" && row.dataset.sale === "true")
      row.hidden = !matchesStatus || !row.dataset.search.includes(query)
      if (!row.hidden) ids.push(Number(row.dataset.stopId))
    }
    const hasVisits = this.rowTargets.length > 0
    this.countTarget.textContent = hasVisits ? `${ids.length} de ${this.rowTargets.length} ${this.rowTargets.length === 1 ? "visita" : "visitas"}` : ""
    this.filterPanelTarget.hidden = !hasVisits
    this.tableContentTarget.hidden = !hasVisits || ids.length === 0
    this.viewSwitchTarget.hidden = !hasVisits
    this.zeroStateTarget.hidden = hasVisits
    this.emptyTarget.hidden = !hasVisits || ids.length > 0
    this.clearButtonTarget.hidden = !query && !status
    this.map?.showStops(ids)
    this.application.getControllerForElementAndIdentifier(this.tableSectionTarget, "planning-bulk")?.toggle()
    if (this.view === "map") {
      const hasVisibleVisits = ids.length > 0
      this.mapSectionTarget.hidden = !hasVisibleVisits
      this.tableSectionTarget.hidden = hasVisibleVisits
      if (hasVisibleVisits) requestAnimationFrame(() => this.map?.map?.resize())
    } else {
      this.mapSectionTarget.hidden = true
      this.tableSectionTarget.hidden = false
    }
    if (updateUrl) {
      const url = new URL(window.location.href)
      for (const [key, value] of [["search", this.searchTarget.value.trim()], ["visit_status", status]]) {
        if (value) url.searchParams.set(key, value)
        else url.searchParams.delete(key)
      }
      history.replaceState(history.state, "", url)
    }
  }

  showMap() {
    this.view = "map"
    const hasVisibleVisits = this.rowTargets.some(row => !row.hidden)
    this.mapSectionTarget.hidden = !hasVisibleVisits
    this.tableSectionTarget.hidden = hasVisibleVisits
    this.mapToggleTarget.setAttribute("aria-pressed", "true")
    this.tableToggleTarget.setAttribute("aria-pressed", "false")
    this.updateViewUrl("map")
    this.updateSelectorLinks("map")
    requestAnimationFrame(() => this.map?.map?.resize())
  }

  showTable() {
    this.view = "table"
    this.mapSectionTarget.hidden = true
    this.tableSectionTarget.hidden = false
    this.mapToggleTarget.setAttribute("aria-pressed", "false")
    this.tableToggleTarget.setAttribute("aria-pressed", "true")
    this.updateViewUrl("")
    this.updateSelectorLinks("")
  }

  startOrdering() {
    if (this.searchTarget.value || this.statusTarget.value) this.clear()
    this.showTable()
    this.ordering = true
    this.renderOrdering()
    document.getElementById("route-actions")?.hidePopover()
  }

  finishOrdering() {
    this.ordering = false
    this.renderOrdering()
  }

  renderOrdering() {
    this.finishOrderingTarget.hidden = !this.ordering
    this.element.querySelectorAll(".rh-order-controls").forEach((controls) => { controls.hidden = !this.ordering })
  }

  showTransfer() {
    const transfer = this.element.querySelector("#repartos-transfer")
    if (transfer) transfer.hidden = false
    document.getElementById("route-actions")?.hidePopover()
  }

  hideTransfer() {
    const transfer = this.element.querySelector("#repartos-transfer")
    if (transfer) transfer.hidden = true
  }

  positionMenu(event) {
    const button = event.target.closest("[popovertarget]")
    const menu = document.getElementById(button?.getAttribute("popovertarget"))
    if (!menu) return
    const rect = button.getBoundingClientRect()
    const width = 210
    menu.style.left = `${Math.max(8, Math.min(rect.right - width, innerWidth - width - 8))}px`
    menu.style.top = `${rect.bottom + 240 > innerHeight ? Math.max(8, rect.top - 240) : rect.bottom + 4}px`
  }

  updateViewUrl(view) {
    const url = new URL(window.location.href)
    if (view) url.searchParams.set("view", view)
    else url.searchParams.delete("view")
    history.replaceState(history.state, "", url)
  }

  updateSelectorLinks(view) {
    for (const link of this.element.querySelectorAll(".rh-control-selector a[href]")) {
      const url = new URL(link.href)
      if (view) url.searchParams.set("view", view)
      else url.searchParams.delete("view")
      link.href = url.toString()
    }
  }

  openStop(event) {
    if (event.type === "keydown" && !["Enter", " "].includes(event.key)) return
    if (event.target instanceof Element && event.target.closest("a, button, input, select, textarea")) return
    if (event.type === "keydown") event.preventDefault()
    event.currentTarget.querySelector("[data-stop-detail-link]")?.click()
  }

  assignChanged(event) {
    const select = event.currentTarget
    const form = select.closest("form")
    const button = form?.querySelector('button[type="submit"]')
    if (button) button.hidden = select.value === select.dataset.original
    else if (select.value !== select.dataset.original) form?.requestSubmit()
  }

  async assign(event) {
    event.preventDefault()
    const form = event.currentTarget
    const select = form.querySelector('[name="assign_target"]')
    if (!select || select.value === select.dataset.original || form.dataset.busy) return
    if (this.mutationBusy) { this.notify("Esperá a que termine la operación anterior.", true); return false }
    this.mutationBusy = true
    form.dataset.busy = "true"
    this.mutationVersion++
    this.request?.abort()
    clearTimeout(this.timer)
    const data = new FormData(form)
    data.set("return_to", window.location.pathname + window.location.search)
    const destination = select.options[select.selectedIndex]?.textContent?.trim()
    const target = select.value
    select.disabled = true
    try {
      const response = await fetch(form.action, {
        method: "PATCH",
        body: data,
        headers: { Accept: "text/html", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
      })
      if (!response.ok) throw new Error("No se pudo guardar la asignación.")
      const doc = new DOMParser().parseFromString(await response.text(), "text/html")
      if (!doc.getElementById("tracking-stops")) throw new Error("No se pudo actualizar la jornada. Recargá la página.")
      const alert = doc.querySelector('.rh-toast[role="alert"]')?.textContent?.trim()
      if (alert) {
        select.value = select.dataset.original
        select.dispatchEvent(new Event("change", { bubbles: true }))
        this.notify(alert, true)
        return false
      }
      this.map?.closeStopPopup()
      this.updateFromDocument(doc, true)
      const selectedRoute = this.map?.payloadValue?.selected_route_id
      const destinationUrl = target && target !== `route:${selectedRoute}` ? new URL(window.location.href) : null
      if (destinationUrl) {
        destinationUrl.searchParams.set("selection", target)
        destinationUrl.searchParams.delete("route_id")
        destinationUrl.searchParams.delete("tab")
        destinationUrl.searchParams.delete("visit_status")
        destinationUrl.searchParams.delete("search")
      }
      this.notify(doc.querySelector('.rh-toast[role="status"]')?.textContent?.trim() || `Visita asignada a ${destination}.`, false, destinationUrl)
      return true
    } catch (error) {
      select.value = select.dataset.original
      select.dispatchEvent(new Event("change", { bubbles: true }))
      this.notify(error.message, true)
      return false
    } finally {
      select.disabled = false
      delete form.dataset.busy
      this.mutationBusy = false
    }
  }

  async bulkAssign(event) {
    event.preventDefault()
    const form = event.currentTarget
    if (form.dataset.busy) return
    if (this.mutationBusy) return this.notify("Esperá a que termine la operación anterior.", true)
    this.mutationBusy = true
    form.dataset.busy = "true"
    this.mutationVersion++
    this.request?.abort()
    clearTimeout(this.timer)
    const data = new FormData(form)
    data.set("return_to", window.location.pathname + window.location.search)
    form.querySelectorAll("select, button").forEach((control) => { control.disabled = true })
    try {
      const response = await fetch(form.action, {
        method: "PATCH",
        body: data,
        headers: { Accept: "text/html", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
      })
      if (!response.ok) throw new Error("No se pudo guardar la asignación masiva.")
      const doc = new DOMParser().parseFromString(await response.text(), "text/html")
      if (!doc.getElementById("tracking-stops")) throw new Error("No se pudo actualizar la jornada. Recargá la página.")
      const alert = doc.querySelector('.rh-toast[role="alert"]')?.textContent?.trim()
      if (alert) {
        this.notify(alert, true)
        return
      }
      this.map?.closeStopPopup()
      this.updateFromDocument(doc, true, false)
      this.notify(doc.querySelector('.rh-toast[role="status"]')?.textContent?.trim())
    } catch (error) {
      this.notify(error.message, true)
    } finally {
      form.querySelectorAll("select, button").forEach((control) => { control.disabled = false })
      delete form.dataset.busy
      this.mutationBusy = false
    }
  }

  async visitAction(event) {
    event.preventDefault()
    const form = event.currentTarget
    if (form.dataset.busy) return
    if (this.mutationBusy) return this.notify("Esperá a que termine la operación anterior.", true)
    this.mutationBusy = true
    form.dataset.busy = "true"
    this.mutationVersion++
    this.request?.abort()
    clearTimeout(this.timer)
    try {
      const response = await fetch(form.action, {
        method: "PATCH",
        headers: { Accept: "text/html", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }
      })
      if (!response.ok) throw new Error("No se pudo omitir la visita.")
      const result = new DOMParser().parseFromString(await response.text(), "text/html")
      const alert = result.querySelector('.rh-toast[role="alert"]')?.textContent?.trim()
      if (alert) return this.notify(alert, true)
      const current = await fetch(window.location.href, { headers: { Accept: "text/html" } })
      if (!current.ok) throw new Error("La visita cambió, pero no se pudo actualizar la jornada. Recargá la página.")
      this.map?.closeStopPopup()
      this.updateFromDocument(new DOMParser().parseFromString(await current.text(), "text/html"), true)
      this.notify(result.querySelector('.rh-toast[role="status"]')?.textContent?.trim() || "Jornada actualizada.")
    } catch (error) {
      this.notify(error.message, true)
    } finally {
      delete form.dataset.busy
      this.mutationBusy = false
    }
  }

  notify(message, error = false, destinationUrl = null) {
    if (!message) return
    const container = document.querySelector(".rh-toasts") || document.body.appendChild(document.createElement("div"))
    container.classList.add("rh-toasts")
    const toast = document.createElement("div")
    toast.className = "rh-toast"
    toast.setAttribute("role", error ? "alert" : "status")
    toast.style.cssText = error ? "background:var(--amberbg);color:var(--amber)" : "background:var(--okbg);color:var(--ok)"
    toast.textContent = message
    if (destinationUrl) {
      const link = document.createElement("a")
      link.href = destinationUrl
      link.textContent = " Ver recorrido →"
      link.className = "btn-link"
      link.dataset.resetFilter = "true"
      toast.append(link)
    }
    container.append(toast)
    setTimeout(() => toast.remove(), destinationUrl ? 12000 : 6500)
  }

  stream(event) {
    if (event.target.getAttribute("target") !== "tracking-refresh-signal") return
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.refresh(), 150)
  }

  async refresh(force = false) {
    if (this.mutationBusy) {
      clearTimeout(this.timer)
      this.timer = setTimeout(() => this.refresh(), 1200)
      return false
    }
    this.request?.abort()
    const request = new AbortController()
    this.request = request
    const version = this.mutationVersion
    const sequence = ++this.refreshSequence
    try {
      const response = await fetch(window.location.href, { signal: request.signal, headers: { Accept: "text/html" } })
      if (!response.ok) return false
      const doc = new DOMParser().parseFromString(await response.text(), "text/html")
      if (sequence !== this.refreshSequence || version !== this.mutationVersion || request.signal.aborted || !doc.getElementById("tracking-stops")) return false
      this.updateFromDocument(doc, force)
      return true
    } catch (error) {
      if (error.name !== "AbortError") console.error("No se pudieron actualizar las visitas", error)
      return false
    }
  }

  updateFromDocument(doc, force = false, preserveSelection = true) {
    if (!force && (document.querySelector("#rh-drawer[open]") || document.activeElement?.closest(".rh-control-header form, #repartos-transfer") ||
      this.element.querySelector("select:focus, input:focus, textarea:focus") ||
      this.element.querySelector('form[data-busy="true"], [popover]:popover-open') || document.querySelector("#day-actions:popover-open") || this.map?.popupPinned)) {
      clearTimeout(this.timer)
      this.timer = setTimeout(() => this.refresh(), 1200)
      return
    }
    const nextRows = doc.getElementById("tracking-stops")
    if (!nextRows) return
    if (force) { this.refreshSequence++; this.request?.abort() }
    const selectedIds = preserveSelection ? new Set([...this.element.querySelectorAll('[data-planning-bulk-target="checkbox"]:checked')].map((checkbox) => checkbox.value)) : new Set()
    const selectorScroll = this.element.querySelector(".rh-control-selector")?.scrollTop || 0
    const idleOpen = this.element.querySelector(".rh-control-idle")?.open || false
    const breakdownOpen = document.querySelector(".rh-indicator-breakdown")?.open || false
    this.element.querySelector("#tracking-stops")?.replaceWith(nextRows)
    nextRows.querySelectorAll('[data-planning-bulk-target="checkbox"]').forEach((checkbox) => { checkbox.checked = selectedIds.has(checkbox.value) })

    for (const selector of ["#repartos-indicators", ".rh-control-header", ".rh-pane-top",
      ".rh-control-selector", ".rh-control-context", ".rh-control-zero", ".rh-map-legend", "#repartos-issues",
      "#repartos-skipped", "#repartos-transfer", ".rh-control-table thead", ".rh-bulk-bar"]) {
      const current = document.querySelector(selector)
      const next = doc.querySelector(selector)
      if (current && next) {
        if (current instanceof HTMLDetailsElement) next.open = current.open
        if (selector === ".rh-control-selector") {
          const idle = next.querySelector(".rh-control-idle")
          if (idle) idle.open = idleOpen || idle.querySelector(".is-active") !== null
        }
        if (selector === "#repartos-indicators") {
          const breakdown = next.querySelector(".rh-indicator-breakdown")
          if (breakdown) breakdown.open = breakdownOpen
        }
        if (selector === "#repartos-transfer") next.hidden = current.hidden
        current.replaceWith(next)
        if (selector === ".rh-control-selector") next.scrollTop = selectorScroll
      } else if (current && !next) current.remove()
      else if (!current && next) {
        if (selector === "#repartos-issues") this.element.querySelector(".rh-control-main")?.prepend(next)
        else if (selector === ".rh-bulk-bar") this.tableSectionTarget.querySelector(".rh-control-filters")?.after(next)
        else if (selector === "#repartos-skipped" || selector === "#repartos-transfer") this.element.querySelector(".rh-control-main")?.append(next)
      }
    }

    const payload = doc.querySelector("[data-map-payload-value]")?.getAttribute("data-map-payload-value")
    if (payload && this.map) this.map.setPayload(JSON.parse(payload))
    this.applyFilters(false)
    this.view === "map" ? this.showMap() : this.showTable()
    this.renderOrdering()
  }
}
