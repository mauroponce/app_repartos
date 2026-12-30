import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["row", "search", "status", "count", "empty", "mapSection", "mapToggle", "tableSection", "clearButton", "reconciliationsDialog"]

  connect() {
    this.map = this.application.getControllerForElementAndIdentifier(this.element, "map")
    if (new URLSearchParams(window.location.search).get("view") === "map") this.showMap()
    else this.showTable()
    this.navigate = event => this.retainFilters(event)
    this.submitDate = event => this.retainDateFilters(event)
    document.addEventListener("click", this.navigate, true)
    document.addEventListener("submit", this.submitDate, true)
    this.applyFilters(false)
  }

  disconnect() {
    clearTimeout(this.timer)
    this.request?.abort()
    document.removeEventListener("click", this.navigate, true)
    document.removeEventListener("submit", this.submitDate, true)
  }

  retainFilters(event) {
    const link = event.target.closest("a[href]")
    if (!link || link.origin !== window.location.origin || link.pathname !== window.location.pathname) return
    if (link.hash === "#tracking-reconciliations") {
      event.preventDefault()
      this.showReconciliations()
      return
    }
    const url = new URL(link.href)
    if (this.mapSectionTarget.hidden) url.searchParams.delete("view")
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
    for (const [key, value] of [["search", this.searchTarget.value.trim()], ["visit_status", this.statusTarget.value], ["view", this.mapSectionTarget.hidden ? "" : "map"]]) {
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
      const matchesStatus = !status || rowStatus === status || (status === "closed" && !["pending", "unassigned"].includes(rowStatus)) || (status === "pending" && rowStatus === "unassigned")
      row.hidden = !matchesStatus || !row.dataset.search.includes(query)
      if (!row.hidden) ids.push(Number(row.dataset.stopId))
    }
    this.countTarget.textContent = `${ids.length} de ${this.rowTargets.length} ${this.rowTargets.length === 1 ? "visita" : "visitas"}`
    this.emptyTarget.hidden = ids.length > 0
    this.clearButtonTarget.hidden = !query && !status
    this.map?.showStops(ids)
    this.application.getControllerForElementAndIdentifier(this.tableSectionTarget, "planning-bulk")?.toggle()
    if (updateUrl) {
      const url = new URL(window.location.href)
      for (const [key, value] of [["search", this.searchTarget.value.trim()], ["visit_status", status]]) {
        if (value) url.searchParams.set(key, value)
        else url.searchParams.delete(key)
      }
      history.replaceState(history.state, "", url)
    }
  }

  toggleMap() {
    if (this.mapSectionTarget.hidden) this.showMap()
    else this.showTable()
  }

  showMap() {
    this.mapSectionTarget.hidden = false
    this.tableSectionTarget.hidden = true
    this.mapToggleTarget.textContent = "Ver tabla"
    this.mapToggleTarget.setAttribute("aria-pressed", "true")
    this.updateViewUrl("map")
    this.updateSelectorLinks("map")
    requestAnimationFrame(() => this.map?.map?.resize())
  }

  showTable() {
    this.mapSectionTarget.hidden = true
    this.tableSectionTarget.hidden = false
    this.mapToggleTarget.textContent = "Ver mapa"
    this.mapToggleTarget.setAttribute("aria-pressed", "false")
    this.updateViewUrl("")
    this.updateSelectorLinks("")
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

  showReconciliations() {
    this.reconciliationsDialogTarget.querySelector("#tracking-reconciliations").open = true
    if (!this.reconciliationsDialogTarget.open) this.reconciliationsDialogTarget.showModal()
  }

  closeReconciliations() {
    this.reconciliationsDialogTarget.close()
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
    form.dataset.busy = "true"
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
      this.updateFromDocument(doc, true)
      const selectedRoute = this.map?.payloadValue?.selected_route_id
      const destinationUrl = selectedRoute && target && target !== `route:${selectedRoute}` ? new URL(window.location.href) : null
      if (destinationUrl) {
        destinationUrl.searchParams.set("selection", target)
        destinationUrl.searchParams.delete("route_id")
        destinationUrl.searchParams.delete("visit_status")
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
    }
  }

  async bulkAssign(event) {
    event.preventDefault()
    const form = event.currentTarget
    if (form.dataset.busy) return
    form.dataset.busy = "true"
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
      this.updateFromDocument(doc, true, false)
      this.notify(doc.querySelector('.rh-toast[role="status"]')?.textContent?.trim())
    } catch (error) {
      this.notify(error.message, true)
    } finally {
      form.querySelectorAll("select, button").forEach((control) => { control.disabled = false })
      delete form.dataset.busy
    }
  }

  async visitAction(event) {
    event.preventDefault()
    const form = event.currentTarget
    if (form.dataset.busy) return
    form.dataset.busy = "true"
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
      this.updateFromDocument(new DOMParser().parseFromString(await current.text(), "text/html"), true)
      this.notify(result.querySelector('.rh-toast[role="status"]')?.textContent?.trim() || "Visita omitida.")
    } catch (error) {
      this.notify(error.message, true)
    } finally {
      delete form.dataset.busy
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
      toast.append(link)
    }
    container.append(toast)
    setTimeout(() => toast.remove(), 5000)
  }

  stream(event) {
    if (event.target.getAttribute("target") !== "tracking-refresh-signal") return
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.refresh(), 150)
  }

  async refresh() {
    this.request?.abort()
    this.request = new AbortController()
    try {
      const response = await fetch(window.location.href, { signal: this.request.signal, headers: { Accept: "text/html" } })
      if (!response.ok) return
      const doc = new DOMParser().parseFromString(await response.text(), "text/html")
      this.updateFromDocument(doc)
    } catch (error) {
      if (error.name !== "AbortError") console.error("No se pudieron actualizar las visitas", error)
    }
  }

  updateFromDocument(doc, force = false, preserveSelection = true) {
      if (!force && (this.element.querySelector("select:focus, input:focus, textarea:focus") || this.element.querySelector('form[data-busy="true"]'))) {
        clearTimeout(this.timer)
        this.timer = setTimeout(() => this.refresh(), 1000)
        return
      }
      const nextRows = doc.getElementById("tracking-stops")
      if (!nextRows) return
      const selectedIds = preserveSelection ? new Set([...this.element.querySelectorAll('[data-planning-bulk-target="checkbox"]:checked')].map((checkbox) => checkbox.value)) : new Set()
      document.getElementById("tracking-stops").replaceWith(nextRows)
      nextRows.querySelectorAll('[data-planning-bulk-target="checkbox"]').forEach((checkbox) => { checkbox.checked = selectedIds.has(checkbox.value) })
      const payload = doc.querySelector("[data-map-payload-value]")?.getAttribute("data-map-payload-value")
      if (payload && this.map) {
        this.map.payloadValue = JSON.parse(payload)
        if (this.map.map?.isStyleLoaded()) this.map.renderOverlays(false)
      }
      const indicators = doc.getElementById("repartos-indicators")
      if (indicators) document.getElementById("repartos-indicators")?.replaceWith(indicators)
      for (const selector of [".rh-map-legend", ".rh-control-pane-footer", "#repartos-order", "#repartos-skipped", "#repartos-issues", ".rh-control-attention"]) {
        const current = document.querySelector(selector)
        const next = doc.querySelector(selector)
        if (current && next) {
          if (current instanceof HTMLDetailsElement) next.open = current.open
          current.replaceWith(next)
        } else if (current && !next) current.remove()
        else if (!current && next) {
          if (selector === ".rh-control-attention") document.getElementById("repartos-indicators")?.after(next)
          else if (selector === "#repartos-issues") this.element.querySelector(".rh-control-main")?.prepend(next)
          else if (selector === "#repartos-order" || selector === "#repartos-skipped") this.element.querySelector(".rh-reconciliations-dialog")?.before(next)
        }
      }
      const context = doc.querySelector(".rh-control-context")
      if (context) {
        this.element.querySelector(".rh-control-context")?.replaceWith(context)
        this.mapToggleTarget.textContent = this.mapSectionTarget.hidden ? "Ver mapa" : "Ver tabla"
        this.mapToggleTarget.setAttribute("aria-pressed", this.mapSectionTarget.hidden ? "false" : "true")
      }
      const selector = this.element.querySelector(".rh-control-selector")
      const nextSelector = doc.querySelector(".rh-control-selector")
      if (selector && nextSelector) {
        const currentLinks = selector.querySelectorAll("a")
        const nextLinks = nextSelector.querySelectorAll("a")
        if (currentLinks.length === nextLinks.length) {
          currentLinks.forEach((link, index) => {
            link.innerHTML = nextLinks[index].innerHTML
            link.className = nextLinks[index].className
            link.href = nextLinks[index].href
          })
        }
      }
      this.applyFilters(false)
  }
}
