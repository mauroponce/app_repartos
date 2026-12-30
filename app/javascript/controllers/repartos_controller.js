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
      const nextRows = doc.getElementById("tracking-stops")
      if (!nextRows) return
      document.getElementById("tracking-stops").replaceWith(nextRows)
      const payload = doc.querySelector("[data-map-payload-value]")?.getAttribute("data-map-payload-value")
      if (payload && this.map) this.map.payloadValue = JSON.parse(payload)
      const indicators = doc.getElementById("repartos-indicators")
      if (indicators) document.getElementById("repartos-indicators")?.replaceWith(indicators)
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
          })
        }
      }
      this.applyFilters(false)
    } catch (error) {
      if (error.name !== "AbortError") console.error("No se pudieron actualizar las visitas", error)
    }
  }
}
