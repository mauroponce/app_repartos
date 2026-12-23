import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["form", "clear"]

  disconnect() {
    clearTimeout(this.timer)
    this.request?.abort()
  }

  search() {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.refresh(true), 300)
  }

  change() {
    clearTimeout(this.timer)
    this.refresh(true)
  }

  submit(event) {
    event.preventDefault()
    clearTimeout(this.timer)
    this.refresh(true)
  }

  stream(event) {
    if (event.target.getAttribute("target") !== "tracking-refresh-signal") return
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.refresh(false), 100)
  }

  async refresh(updateUrl) {
    const url = new URL(this.formTarget.action, window.location.origin)
    for (const [key, value] of new FormData(this.formTarget)) {
      if (value.toString().trim()) url.searchParams.set(key, value.toString())
    }
    window.history.replaceState(window.history.state, "", url)
    this.clearTarget.hidden = !url.searchParams.get("search") && !url.searchParams.get("visit_status")
    this.request?.abort()
    this.request = new AbortController()
    try {
      const response = await fetch(url, { signal: this.request.signal, headers: { Accept: "text/html" } })
      if (!response.ok) return
      const doc = new DOMParser().parseFromString(await response.text(), "text/html")
      if (!doc.getElementById("tracking-stops")) {
        window.Turbo.visit(url.toString(), { action: "replace" })
        return
      }
      if (url.searchParams.has("driver_id") && !doc.querySelector('form[data-tracking-filters-target="form"] input[name="driver_id"]')) {
        url.searchParams.delete("driver_id")
        window.Turbo.visit(url.toString(), { action: "replace" })
        return
      }
      const tabs = document.getElementById("tracking-driver-tabs")
      const newTabs = doc.getElementById("tracking-driver-tabs")
      if (tabs && newTabs) tabs.replaceWith(newTabs)
      const totals = document.querySelector(".rh-tracking-totals")
      const newTotals = doc.querySelector(".rh-tracking-totals")
      if (totals && newTotals) totals.replaceWith(newTotals)
      const openRows = new Set([...this.element.querySelectorAll("#tracking-stops tr:has(details[open])")].map(row => row.id))
      for (const id of ["tracking-stops", "tracking-count"]) {
        const current = document.getElementById(id)
        const replacement = doc.getElementById(id)
        if (current && replacement) current.replaceWith(replacement)
      }
      for (const id of openRows) document.getElementById(id)?.querySelector("details")?.setAttribute("open", "")
      const current = document.getElementById("tracking-reconciliations")
      const replacement = doc.getElementById("tracking-reconciliations")
      if (current && replacement) {
        replacement.open = current.open
        current.replaceWith(replacement)
      }

    } catch (error) {
      if (error.name !== "AbortError") console.error("No se pudo actualizar la tabla de visitas", error)
    }
  }
}
