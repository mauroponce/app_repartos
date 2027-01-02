import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { kind: String }

  confirm(event) {
    const form = event.currentTarget
    const linked = form.querySelector('[name="link_existing_stop_id"]')?.value
    const message = this.kindValue === "skipped"
      ? `¿Omitir definitivamente esta visita? Motivo: ${form.querySelector('[name="reason"]')?.value || "sin motivo"}.`
      : linked ? `¿Vincular esta visita con la visita existente del ${form.querySelector('[name="target_date"]')?.value}? Se conservarán el repartidor y los productos de destino.`
        : `¿Reprogramar para ${form.querySelector('[name="target_date"]')?.value || "la fecha elegida"} con ${form.querySelector('[name="target_driver_id"]')?.selectedOptions[0]?.textContent || "repartidor sin asignar"}?`
    if (!window.confirm(message)) event.preventDefault()
  }
}
