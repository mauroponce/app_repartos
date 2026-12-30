import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["select", "button", "return"]

  connect() {
    if (this.hasReturnTarget && window.location.pathname === this.element.dataset.planningPath) {
      this.returnTarget.value = window.location.pathname + window.location.search
    }
  }

  change() {
    this.buttonTarget.hidden = this.selectTarget.value === this.selectTarget.dataset.original
  }

  async submit(event) {
    if (window.location.pathname !== this.element.dataset.planningPath) return
    const stage = document.querySelector('[data-controller~="repartos"]')
    const repartos = stage && this.application.getControllerForElementAndIdentifier(stage, "repartos")
    if (!repartos) return
    if (await repartos.assign(event)) {
      this.application.getControllerForElementAndIdentifier(document.body, "drawer")?.close()
    }
  }
}
