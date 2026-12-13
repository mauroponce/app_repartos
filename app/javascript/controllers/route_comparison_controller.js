import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    const selected = this.element.querySelector('[data-route-choice][aria-pressed="true"]')
    if (selected) this.show(selected.dataset.routeChoice)
  }

  select(event) { this.show(event.currentTarget.dataset.routeChoice) }

  show(choice) {
    this.element.dataset.routeMode = choice
    this.element.querySelectorAll("[data-route-choice]").forEach(button => {
      button.setAttribute("aria-pressed", String(button.dataset.routeChoice === choice))
    })
    this.element.querySelectorAll("[data-route-panel]").forEach(panel => { panel.hidden = panel.dataset.routePanel !== choice })
    this.element.querySelectorAll("[data-route-publish]").forEach(button => { button.hidden = button.dataset.routePublish !== choice })
    requestAnimationFrame(() => {
      const map = this.element.querySelector(`[data-route-panel="${choice}"] .route-preview-map`)
      if (map) this.application.getControllerForElementAndIdentifier(map, "route-preview")?.routeMap?.map?.invalidateSize()
    })
  }
}
