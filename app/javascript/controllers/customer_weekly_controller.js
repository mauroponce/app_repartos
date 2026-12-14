import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["kind", "daysBlock", "fixedBlock", "orderHelp", "rule", "items", "template", "changed"]

  markChanged() { this.changedTarget.value = "1" }

  connect() {
    this.nextItem = this.itemsTarget.querySelectorAll(".customer-weekly-item").length
    this.changeKind()
  }

  toggleDay(event) {
    this.markChanged()
    const button = event.currentTarget
    const selected = button.getAttribute("aria-pressed") !== "true"
    button.setAttribute("aria-pressed", String(selected))
    this.element.querySelector(`[data-weekday-selected="${button.dataset.weekday}"]`).value = selected ? "1" : "0"
    this.syncRule(button.dataset.weekday)
  }

  changeKind() {
    const kind = this.kindTarget.value
    this.daysBlockTarget.hidden = kind === "order"
    this.fixedBlockTarget.hidden = kind !== "fixed"
    this.orderHelpTarget.hidden = kind !== "order"
    this.ruleTargets.forEach(rule => this.syncRule(rule.dataset.weekday))
    this.fixedBlockTarget.querySelectorAll("input, select").forEach(field => { field.disabled = kind !== "fixed" })
  }

  changeMode(event) {
    this.syncRule(event.currentTarget.closest(".customer-day-rule").dataset.weekday)
  }

  syncRule(weekday) {
    const rule = this.ruleTargets.find(row => row.dataset.weekday === weekday)
    const selected = this.element.querySelector(`[data-weekday-selected="${weekday}"]`).value === "1" && this.kindTarget.value !== "order"
    rule.hidden = !selected
    const mode = rule.querySelector("select").value
    rule.querySelectorAll("input, select").forEach(field => { field.disabled = !selected })
    rule.querySelectorAll("[data-time-mode]").forEach(group => {
      const active = selected && group.dataset.timeMode === mode
      group.hidden = !active
      group.querySelectorAll("input").forEach(field => {
        field.disabled = !active
        field.required = active
        if (!active) field.setCustomValidity("")
      })
    })
    if (mode === "window") this.validateWindow({ currentTarget: rule.querySelector('[data-time-mode="window"] input') })
  }

  validateWindow(event) {
    const group = event.currentTarget.closest('[data-time-mode="window"]')
    const [from, to] = group.querySelectorAll("input")
    to.setCustomValidity(from.value && to.value && from.value >= to.value ? "La hora de cierre debe ser posterior al inicio." : "")
  }

  addItem() {
    this.markChanged()
    const index = this.nextItem++
    this.itemsTarget.insertAdjacentHTML("beforeend", this.templateTarget.innerHTML.replaceAll("__INDEX__", String(index)))
  }

  removeItem(event) {
    this.markChanged()
    event.currentTarget.closest(".customer-weekly-item").remove()
  }

  chooseProduct(event) {
    const row = event.currentTarget.closest(".customer-weekly-item")
    const option = event.currentTarget.selectedOptions[0]
    if (!option.dataset.name) return
    row.querySelector('[name$="[description]"]').value = option.dataset.name
    row.querySelector('[name$="[unit]"]').value = option.dataset.unit
  }
}
