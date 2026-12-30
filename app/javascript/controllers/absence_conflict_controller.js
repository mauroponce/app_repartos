import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "form",
    "replacement",
    "startsOn",
    "endsOn",
    "dialog",
    "summary",
    "list",
    "submitButton"
  ]

  static values = {
    checkUrl: String
  }

  connect() {
    this.confirmed = false
    this.checking = false
    if (this.hasDialogTarget && this.dialogTarget.open) this.dialogTarget.close()
    if (this.hasSubmitButtonTarget) this.submitButtonTarget.disabled = false
  }

  disconnect() {
    this.checkRequest?.abort()
    this.checkRequest = null
    this.checking = false
  }

  async checkBeforeSubmit(event) {
    if (this.confirmed) {
      this.confirmed = false
      return
    }

    const replacementId = this.hasReplacementTarget ? this.replacementTarget.value : ""
    const startsOn = this.hasStartsOnTarget ? this.startsOnTarget.value : ""
    const endsOn = this.hasEndsOnTarget ? this.endsOnTarget.value : ""

    if (!replacementId || !startsOn || !endsOn) return

    event.preventDefault()
    if (this.checking) return

    this.checking = true
    if (this.hasSubmitButtonTarget) this.submitButtonTarget.disabled = true

    const request = new AbortController()
    this.checkRequest = request
    try {
      const url = new URL(this.checkUrlValue, window.location.origin)
      url.searchParams.set("replacement_driver_id", replacementId)
      url.searchParams.set("starts_on", startsOn)
      url.searchParams.set("ends_on", endsOn)

      const response = await fetch(url.toString(), {
        headers: { Accept: "application/json" },
        credentials: "same-origin",
        signal: request.signal
      })

      if (this.checkRequest !== request || !this.element.isConnected) return
      if (!response.ok) {
        this.submitConfirmed()
        return
      }

      const data = await response.json()
      if (this.checkRequest !== request || !this.element.isConnected) return
      const conflicts = Array.isArray(data.conflicts) ? data.conflicts : []

      if (conflicts.length === 0) {
        this.submitConfirmed()
        return
      }

      this.renderConflicts(data.driver_name, conflicts)
      this.dialogTarget.showModal()
    } catch (error) {
      if (error.name !== "AbortError" && this.checkRequest === request && this.element.isConnected) {
        this.submitConfirmed()
      }
    } finally {
      if (this.checkRequest === request) {
        this.checkRequest = null
        this.checking = false
        if (this.hasSubmitButtonTarget) this.submitButtonTarget.disabled = false
      }
    }
  }

  renderConflicts(driverName, conflicts) {
    const countLabel = conflicts.length === 1 ? "1 hoja de ruta asignada" : `${conflicts.length} hojas de ruta asignadas`
    this.summaryTarget.textContent = `${driverName} ya tiene ${countLabel} dentro del rango seleccionado:`

    this.listTarget.replaceChildren()
    conflicts.forEach((route) => {
      const item = document.createElement("li")
      item.className = "px-3 py-2 rounded-lg border text-[12.5px] flex items-center justify-between gap-3"
      item.style.borderColor = "var(--stroke)"
      item.style.background = "var(--secondary)"

      const left = document.createElement("div")
      const title = document.createElement("div")
      title.className = "font-semibold"
      title.textContent = `${route.date} · ${route.name}`

      const stopsText = route.stops_count === 1 ? "1 parada" : `${route.stops_count} paradas`
      const meta = document.createElement("div")
      meta.className = "text-[11.5px]"
      meta.style.color = "var(--muted)"
      meta.textContent = `${stopsText} · ${route.status}`

      left.appendChild(title)
      left.appendChild(meta)
      item.appendChild(left)
      this.listTarget.appendChild(item)
    })
  }

  confirm() {
    this.closeModal()
    this.submitConfirmed()
  }

  closeModal() {
    if (this.hasDialogTarget && this.dialogTarget.open) {
      this.dialogTarget.close()
    }
  }

  submitConfirmed() {
    this.confirmed = true
    if (typeof this.formTarget.requestSubmit === "function") {
      this.formTarget.requestSubmit()
    } else {
      this.formTarget.submit()
    }
  }
}
