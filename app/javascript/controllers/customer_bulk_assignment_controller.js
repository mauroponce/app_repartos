import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["checkbox", "selectAll", "button", "dialog", "count"]

  connect() { this.refresh() }

  checkboxTargetConnected() { this.scheduleRefresh() }
  checkboxTargetDisconnected() { this.scheduleRefresh() }
  selectAllTargetConnected() { this.scheduleRefresh() }

  scheduleRefresh() { queueMicrotask(() => { if (this.element.isConnected) this.refresh() }) }

  toggleAll() {
    this.checkboxTargets.forEach((checkbox) => { checkbox.checked = this.selectAllTarget.checked })
    this.refresh()
  }

  refresh() {
    const selected = this.checkboxTargets.filter((checkbox) => checkbox.checked).length
    this.buttonTarget.hidden = selected === 0
    this.countTarget.textContent = selected
    if (this.hasSelectAllTarget) {
      this.selectAllTarget.checked = selected > 0 && selected === this.checkboxTargets.length
      this.selectAllTarget.indeterminate = selected > 0 && selected < this.checkboxTargets.length
    }
  }

  open() { this.dialogTarget.showModal() }
  close() { this.dialogTarget.close() }
}
