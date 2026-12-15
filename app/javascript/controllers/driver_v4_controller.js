import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["screen", "nav", "sync"]

  connect() {
    this.tabName = "route"
    this.renderSync()
    this.syncTimer = setInterval(() => this.renderSync(), 1500)
    this.online = () => this.renderSync()
    window.addEventListener("online", this.online)
    window.addEventListener("offline", this.online)
  }

  disconnect() {
    clearInterval(this.syncTimer)
    window.removeEventListener("online", this.online)
    window.removeEventListener("offline", this.online)
  }

  renderSync() {
    const source = this.element.querySelector("[data-repartidor-target=syncStatus]")
    const pending = Number(source?.dataset.pendingCount || 0) > 0 || Number(source?.dataset.attentionCount || 0) > 0 ||
      ["syncing", "error"].includes(source?.dataset.syncState)
    this.syncTarget.querySelector("[data-v4-sync-label]").textContent = !navigator.onLine ? "Sin conexión" : pending ? "Pendiente" : "Al día"
    this.syncTarget.classList.toggle("warn", !navigator.onLine || pending)
  }

  showSync() {
    const dialog = this.element.querySelector("#v4-sync-dialog")
    if (!dialog) return
    dialog.querySelector("[data-v4-sync-status]").textContent =
      this.element.querySelector("[data-repartidor-target=syncStatus]")?.textContent || "Preparando datos del dispositivo…"
    dialog.showModal()
  }

  syncNow(event) {
    this.element.querySelector("#v4-sync-dialog")?.close()
    return this.application.getControllerForElementAndIdentifier(this.element, "repartidor")?.syncNow(event)
  }

  tab(event) {
    this.tabName = event.currentTarget.dataset.v4Tab || event.currentTarget.dataset.tab
    this.screenTargets.forEach(screen => { screen.hidden = screen.id !== `screen-v4-${this.tabName}` })
    const inbox = this.element.querySelector("#screen-inbox")
    inbox.hidden = this.tabName !== "inbox"
    this.navTargets.forEach(button => {
      const active = (button.dataset.v4Tab || button.dataset.tab) === this.tabName
      button.classList.toggle("active", active)
      button.setAttribute("aria-current", active ? "page" : "false")
    })
    this.element.querySelector(".content").scrollTop = 0
  }

  success(event) { this.openVisit(event.currentTarget.dataset.visitId, false) }
  stop(event) { this.openVisit(event.currentTarget.dataset.visitId, false) }

  report(event) {
    const dialog = this.openVisit(event.currentTarget.dataset.visitId, true)
    const form = dialog?.querySelector(".v4-report-form")
    const select = form?.querySelector("[name=outcome]")
    if (select) {
      select.value = event.currentTarget.dataset.outcome
      select.dispatchEvent(new Event("change", { bubbles: true }))
    }
    form?.querySelector("[name=cause_id]")?.focus()
  }

  openVisit(id, report) {
    const dialog = this.element.querySelector(`#visit-${CSS.escape(String(id))}`)
    if (!dialog) return null
    dialog.classList.toggle("v4-report-open", report)
    if (!dialog.open) dialog.showModal()
    return dialog
  }

  routeProblem() {
    const dialog = this.element.querySelector("#v4-route-dialog")
    if (dialog && !dialog.open) dialog.showModal()
    dialog?.querySelector("[name=cause_id]")?.focus()
  }

  map() {
    const dialog = this.element.querySelector("#v4-map-dialog")
    const card = this.element.querySelector(".map-card")
    if (!dialog || !card) return
    dialog.appendChild(card)
    dialog.showModal()
    this.application.getControllerForElementAndIdentifier(this.element, "repartidor")?.routeMap?.shared?.map?.invalidateSize()
  }

  profile() {
    const driver = this.application.getControllerForElementAndIdentifier(this.element, "repartidor")
    driver?.tab({ currentTarget: { dataset: { tab: "profile" } } })
    this.screenTargets.forEach(screen => { screen.hidden = true })
    this.element.querySelector("#screen-inbox").hidden = true
    this.element.querySelector("#screen-profile").hidden = false
  }

  close(event) {
    const dialog = event.currentTarget.closest("dialog")
    dialog.close()
  }
}
