import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  connect() {
    if (localStorage.getItem("rutahoy:slim") === "1") {
      document.body.classList.add("slim")
    }
  }

  toggle() {
    document.body.classList.toggle("slim")
    localStorage.setItem("rutahoy:slim", document.body.classList.contains("slim") ? "1" : "0")
    window.dispatchEvent(new Event("resize"))
  }
}
