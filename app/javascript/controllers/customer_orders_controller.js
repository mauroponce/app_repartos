import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["success", "successDetail", "planningLink"]
  static values = { quickCustomer: Object }

  connect() {
    if (!this.quickCustomerValue?.id) return
    requestAnimationFrame(() => {
      this.openWithCustomer(this.quickCustomerValue)
      const url = new URL(window.location.href)
      url.searchParams.delete("quick_customer_id")
      window.history.replaceState(window.history.state, "", url)
    })
  }

  open(event) {
    event.preventDefault()
    const row = event.currentTarget.dataset
    this.openWithCustomer({ id: row.customerId, name: row.customerName, address: row.customerAddress,
      city: row.customerCity, located: row.customerLocated === "true", active: true,
      usual_preferred_time: row.customerPreferredTime, usual_window_start: row.customerWindowStart,
      usual_window_end: row.customerWindowEnd }, event)
  }

  openWithCustomer(customer, event = null) {
    const panel = document.querySelector('.quick-stop-panel[data-quick-stop-context-value="customers"]')
    const quick = panel && this.application.getControllerForElementAndIdentifier(panel, "quick-stop")
    if (!quick) return
    quick.open(event)
    quick.chooseCustomer(customer, { focusProduct: false, initial: true })
    quick.initialState = quick.formState()
    quick.formTarget.querySelector(".quick-stop-fields").scrollTop = 0
    panel.querySelector("#quick-stop-title").focus({ preventScroll: true })
  }

  created(event) {
    const order = event.detail.result
    const date = new Date(`${order.scheduled_date}T12:00:00Z`)
    this.successDetailTarget.textContent = `${order.updated ? "Se actualizó la parada" : "Se guardó una parada puntual"} para ${new Intl.DateTimeFormat("es-AR", { weekday: "long", day: "numeric", month: "long", timeZone: "UTC" }).format(date)}.`
    this.planningLinkTarget.href = `/admin/planificar-rutas?${new URLSearchParams({ date: order.scheduled_date })}`
    this.successTarget.showModal()
  }

  closeSuccess() { this.successTarget.close() }
}
