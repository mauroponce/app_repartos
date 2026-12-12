import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  capture() {
    this.scrollY = window.scrollY
  }

  restore() {
    if (this.scrollY === undefined) return

    const scrollBehavior = document.documentElement.style.scrollBehavior
    document.documentElement.style.scrollBehavior = "auto"
    window.scrollTo(0, this.scrollY)
    document.documentElement.style.scrollBehavior = scrollBehavior
    this.scrollY = undefined
  }
}
