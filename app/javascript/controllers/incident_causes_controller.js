import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["search", "group", "inactive", "list", "row", "formTemplate"]
  static values = { createUrl: String }

  connect() {
    this.dialog = document.querySelector("#modal")
    this.newButton = document.querySelector("[data-incident-causes-new-button]")
    this.openNew = () => this.new()
    this.newButton?.addEventListener("click", this.openNew)
    this.cancel = event => { event.preventDefault(); this.close() }
    this.dialog.addEventListener("cancel", this.cancel)
    this.filter()
  }

  disconnect() {
    this.newButton?.removeEventListener("click", this.openNew)
    this.dialog?.removeEventListener("cancel", this.cancel)
  }

  filter() {
    const text = this.fold(this.searchTarget.value)
    this.rowTargets.forEach(row => { row.hidden = (!this.inactiveTarget.checked && row.dataset.active !== "true") ||
      (this.groupTarget.value !== "all" && row.dataset.group !== this.groupTarget.value) || !this.fold(row.dataset.name).includes(text) })
    this.element.querySelectorAll(".ixCauseGroup").forEach(section => { section.hidden = this.groupTarget.value !== "all" && section.dataset.group !== this.groupTarget.value })
  }

  clear() { this.searchTarget.value = ""; this.groupTarget.value = "all"; this.inactiveTarget.checked = false; this.filter() }
  fold(value) { return value.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().trim().replace(/\s+/g, " ") }

  new() { this.open(null) }
  edit(event) { this.open(event.currentTarget.closest(".ixCauseLine")) }
  open(row) {
    this.returnFocus = document.activeElement
    this.editing = row
    this.dialog.className = "drawer ixSheet"
    this.dialog.replaceChildren(this.formTemplateTarget.content.cloneNode(true))
    this.form = this.dialog.querySelector("form")
    this.form.querySelector("#modtitle").textContent = row ? "Editar causa" : "Nueva causa"
    if (row) {
      for (const key of ["name", "group", "priority"]) this.form.elements[key].value = row.dataset[key]
      this.form.elements.group.disabled = true
      this.form.elements.comment_required.checked = row.dataset.commentRequired === "true"
      this.form.elements.active.checked = row.dataset.active === "true"
    } else if (this.groupTarget.value !== "all") this.form.elements.group.value = this.groupTarget.value
    this.initial = this.signature()
    this.form.addEventListener("submit", event => this.submit(event))
    this.dialog.showModal()
    this.form.elements.name.focus()
  }

  signature() { return JSON.stringify([...new FormData(this.form).entries()]) }
  close() {
    if (this.form && this.signature() !== this.initial && !window.confirm("¿Descartar los cambios de la causa?")) return
    this.dialog.close()
    this.dialog.replaceChildren()
    this.returnFocus?.focus({ preventScroll: true })
    this.form = null
  }

  async submit(event) {
    event.preventDefault()
    const fields = this.form.elements
    const data = { name: fields.name.value, group: this.editing?.dataset.group || fields.group.value,
      priority: fields.priority.value, comment_required: fields.comment_required.checked, active: fields.active.checked,
      lock_version: this.editing?.dataset.version }
    const button = this.form.querySelector("[type=submit]")
    button.disabled = true
    try {
      await this.request(this.editing?.dataset.url || this.createUrlValue, this.editing ? "PATCH" : "POST", { incident_cause: data })
      this.initial = this.signature()
      this.close()
      await this.refresh()
    } catch (error) { this.showError(error.message) }
    finally { button.disabled = false }
  }

  async toggle(event) {
    const row = event.currentTarget.closest(".ixCauseLine")
    try {
      await this.request(row.dataset.url, "PATCH", { incident_cause: { name: row.dataset.name, group: row.dataset.group,
        priority: row.dataset.priority, comment_required: row.dataset.commentRequired === "true", active: row.dataset.active !== "true", lock_version: row.dataset.version } })
      this.inactiveTarget.checked = true
      await this.refresh()
    } catch (error) { this.showError(error.message) }
  }

  async move(event) {
    const row = event.currentTarget.closest(".ixCauseLine")
    try {
      await this.request(row.dataset.moveUrl, "POST", { direction: event.currentTarget.dataset.direction, version: row.dataset.version })
      await this.refresh()
    } catch (error) { this.showError(error.message) }
  }

  preview() {
    this.returnFocus = document.activeElement
    this.dialog.className = ""
    const form = document.createElement("form")
    form.innerHTML = '<div class="modhead between"><h2 id="modtitle">Vista del conductor</h2><button type="button" class="icon" aria-label="Cerrar">×</button></div><div class="modbody"></div><div class="modfoot"><button type="button" class="primary">Listo</button></div>'
    const body = form.querySelector(".modbody")
    for (const [group, label] of [["visit", "Visita"], ["goods", "Mercadería"], ["route", "Ruta"]]) {
      const field = document.createElement("label"), title = document.createElement("span"), select = document.createElement("select")
      field.className = "field"; title.textContent = label
      select.add(new Option("Elegí el motivo", ""))
      this.rowTargets.filter(row => row.dataset.group === group && row.dataset.active === "true").forEach(row => select.add(new Option(row.dataset.name, row.dataset.id)))
      field.append(title, select); body.append(field)
    }
    this.dialog.replaceChildren(form)
    form.querySelectorAll("button").forEach(button => button.addEventListener("click", () => { this.dialog.close(); this.returnFocus?.focus() }))
    this.dialog.showModal()
  }

  async request(url, method, data) {
    const response = await fetch(url, { method, credentials: "same-origin", headers: { "Content-Type": "application/json", Accept: "application/json",
      "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content }, body: JSON.stringify(data) })
    const result = await response.json()
    if (!response.ok) throw new Error(result.error || "No se pudo guardar. Reintentá.")
    return result
  }

  async refresh() {
    const response = await fetch(location.pathname, { credentials: "same-origin", headers: { Accept: "text/html" }, cache: "no-store" })
    if (!response.ok) throw new Error("No se pudo actualizar la lista")
    const documentCopy = new DOMParser().parseFromString(await response.text(), "text/html")
    this.listTarget.innerHTML = documentCopy.querySelector("#causes-list").innerHTML
    this.filter()
  }

  showError(message) {
    const target = this.form?.querySelector("[role=alert]")
    if (target) { target.textContent = message; target.hidden = false }
    else alert(message)
  }
}
