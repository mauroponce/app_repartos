import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["counted", "difference", "reason"]
  static values = { expected: Number }

  connect() { this.update() }

  match() {
    this.countedTarget.value = this.expectedValue.toFixed(2)
    this.update()
    this.countedTarget.focus()
  }

  update() {
    if (!this.hasCountedTarget) return
    const raw = this.countedTarget.value
    const received = Number(raw)
    const valid = raw !== "" && Number.isFinite(received) && received >= 0
    const difference = received - this.expectedValue
    const needsReason = valid && Math.abs(difference) >= 0.005
    this.reasonTarget.hidden = !needsReason
    this.reasonTarget.querySelector("textarea").required = needsReason
    if (!valid) this.differenceTarget.textContent = "Ingresá el efectivo efectivamente recibido."
    else if (!needsReason) this.differenceTarget.textContent = "El efectivo coincide."
    else {
      const amount = new Intl.NumberFormat("es-AR", { style: "currency", currency: "ARS" }).format(Math.abs(difference))
      this.differenceTarget.textContent = `${difference < 0 ? "Faltante" : "Sobrante"}: ${amount}`
    }
  }
}
