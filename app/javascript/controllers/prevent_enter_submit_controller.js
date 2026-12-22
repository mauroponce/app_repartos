import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  markEnter(event) {
    if (event.target instanceof HTMLTextAreaElement) return
    this.enterPressed = true
  }

  resetEnter() {
    this.enterPressed = false
  }

  preventEnter(event) {
    if (!this.enterPressed) return
    this.enterPressed = false
    event.preventDefault()
  }
}
