import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["query"]

  disconnect() {
    clearTimeout(this.timer)
  }

  search() {
    clearTimeout(this.timer)

    const query = this.queryTarget.value.trim()
    if (query.length > 0 && query.length < 3) return

    if (query.length === 0) {
      this.element.requestSubmit()
      return
    }

    this.timer = setTimeout(() => this.element.requestSubmit(), 300)
  }
}
