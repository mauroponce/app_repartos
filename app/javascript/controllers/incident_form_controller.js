import { Controller } from "@hotwired/stimulus"

const CATEGORY_LABELS = {
  visit: "Visita",
  goods: "Mercadería",
  route: "Ruta"
}

export default class extends Controller {
  static targets = [
    "routeSelect",
    "routeSnapshot",
    "stopSelect",
    "outcomeGroup",
    "outcomeSelect",
    "partialGroup",
    "collectionGroup", "collectedAmount", "paymentMethod", "collectionException", "collectionExceptionReason", "collectionExceptionConfirm",
    "deliveredPackages",
    "pendingPackages",
    "causeSelect",
    "urgentTip",
    "notesLabel",
    "notesInput",
    "vehicleBlockedGroup",
    "vehicleBlockedInput",
    "urgentInput",
    "effectHint",
    "photoInput",
    "photoPreview"
  ]

  static values = {
    routes: Array,
    causes: Array,
    initialStopId: String,
    initialOutcome: String,
    initialCauseId: String
  }

  connect() {
    this.userToggledUrgent = this.hasUrgentInputTarget && this.urgentInputTarget.checked
    this.populateStops(this.initialStopIdValue)
    if (this.initialOutcomeValue && this.hasOutcomeSelectTarget) {
      this.outcomeSelectTarget.value = this.initialOutcomeValue
    }
    this.refreshState(this.initialCauseIdValue)
  }

  routeChanged() {
    this.populateStops("")
    this.refreshState("")
  }

  stopChanged() {
    if (this.hasStopSelectTarget && this.hasOutcomeSelectTarget) {
      if (!this.stopSelectTarget.value) {
        this.outcomeSelectTarget.value = "route_issue"
      } else if (this.outcomeSelectTarget.value === "route_issue") {
        this.outcomeSelectTarget.value = "not_delivered"
      }
    }
    this.refreshState("")
  }

  outcomeChanged() {
    this.refreshState(this.hasCauseSelectTarget ? this.causeSelectTarget.value : "")
  }

  causeChanged() {
    this.userToggledUrgent = false
    this.updateRequirementsAndUrgency()
  }

  vehicleBlockedChanged() {
    this.updateRequirementsAndUrgency()
  }

  urgentToggled() {
    this.userToggledUrgent = this.urgentInputTarget.checked
  }

  photoChanged() {
    if (!this.hasPhotoInputTarget || !this.hasPhotoPreviewTarget) return
    const file = this.photoInputTarget.files?.[0]
    if (!file) {
      this.photoPreviewTarget.innerHTML = ""
      this.photoPreviewTarget.hidden = true
      return
    }
    const url = URL.createObjectURL(file)
    this.photoPreviewTarget.innerHTML = ""
    const img = document.createElement("img")
    img.src = url
    img.alt = "Vista previa de la foto"
    img.className = "ix-photo mt-2"
    img.onload = () => URL.revokeObjectURL(url)
    this.photoPreviewTarget.appendChild(img)
    this.photoPreviewTarget.hidden = false
  }

  populateStops(selectedStopId) {
    if (!this.hasRouteSelectTarget || !this.hasStopSelectTarget) return

    const routeId = Number(this.routeSelectTarget.value)
    const route = this.routesValue.find((r) => r.id === routeId)

    if (this.hasRouteSnapshotTarget) {
      if (route) {
        const vehiclePart = route.vehicle_label ? ` · ${route.vehicle_label}` : ""
        this.routeSnapshotTarget.textContent = `Repartidor en ruta: ${route.driver_name}${vehiclePart}`
      } else {
        this.routeSnapshotTarget.textContent = ""
      }
    }

    const select = this.stopSelectTarget
    select.innerHTML = ""

    const routeOpt = document.createElement("option")
    routeOpt.value = ""
    routeOpt.textContent = "En la ruta (general / vehículo)"
    select.appendChild(routeOpt)

    if (route?.stops?.length) {
      route.stops.forEach((stop) => {
        const opt = document.createElement("option")
        opt.value = String(stop.id)
        const statusHint = stop.closed ? ` (${stop.status_label})` : ""
        opt.textContent = `#${stop.position} · ${stop.customer_name}${statusHint}`
        select.appendChild(opt)
      })
    }

    if (selectedStopId && Array.from(select.options).some((o) => o.value === String(selectedStopId))) {
      select.value = String(selectedStopId)
    } else {
      select.value = ""
    }
    select.dispatchEvent(new Event("change", { bubbles: false }))
  }

  refreshState(preferredCauseId) {
    const hasStop = Boolean(this.hasStopSelectTarget && this.stopSelectTarget.value)
    if (this.hasOutcomeGroupTarget) {
      this.outcomeGroupTarget.hidden = !hasStop
    }

    let outcome = "route_issue"
    if (hasStop && this.hasOutcomeSelectTarget) {
      if (!["not_delivered", "partial", "pending_visit"].includes(this.outcomeSelectTarget.value)) {
        this.outcomeSelectTarget.value = "not_delivered"
      }
      outcome = this.outcomeSelectTarget.value
      this.outcomeSelectTarget.dispatchEvent(new Event("change", { bubbles: false }))
    }

    const isPartial = hasStop && outcome === "partial"
    if (this.hasPartialGroupTarget) {
      this.partialGroupTarget.hidden = !isPartial
    }
    if (this.hasCollectionGroupTarget) {
      this.collectionGroupTarget.hidden = !hasStop || !["not_delivered", "partial"].includes(outcome)
      this.updateCollectionWarning()
    }
    if (this.hasVehicleBlockedGroupTarget) {
      this.vehicleBlockedGroupTarget.hidden = hasStop
      if (hasStop && this.hasVehicleBlockedInputTarget) {
        this.vehicleBlockedInputTarget.checked = false
      }
    }

    if (isPartial) {
      this.prefillPartialPackages()
    }

    this.populateCauses(outcome, preferredCauseId)
    this.updateRequirementsAndUrgency()
    this.updateEffectHint(hasStop, outcome)
  }

  updateCollectionWarning() {
    if (!this.hasCollectionExceptionTarget) return
    const route = this.currentRoute()
    const stop = route?.stops?.find((item) => String(item.id) === String(this.stopSelectTarget.value))
    const amount = this.collectedAmountTarget.value
    if (this.hasPaymentMethodTarget) {
      const positive = !this.collectionGroupTarget.hidden && Number(amount) > 0
      this.paymentMethodTarget.required = positive
      if (!positive) this.paymentMethodTarget.value = ""
    }
    const unusual = !this.collectionGroupTarget.hidden && amount !== "" && Number(amount) > 0 &&
      (stop?.amount_to_collect == null || Number(amount) > Number(stop.amount_to_collect))
    this.collectionExceptionTarget.hidden = !unusual
    this.collectionExceptionReasonTarget.required = unusual
    this.collectionExceptionConfirmTarget.required = unusual
  }

  prefillPartialPackages() {
    const route = this.currentRoute()
    const stop = route?.stops?.find((s) => String(s.id) === String(this.stopSelectTarget.value))
    if (!stop || !stop.packages_count) return
    if (this.hasDeliveredPackagesTarget && !this.deliveredPackagesTarget.value && !this.pendingPackagesTarget.value) {
      this.deliveredPackagesTarget.placeholder = `De ${stop.packages_count} bultos planificados`
    }
  }

  populateCauses(outcome, preferredCauseId) {
    if (!this.hasCauseSelectTarget) return

    const allowedCategories =
      outcome === "route_issue"
        ? ["route"]
        : outcome === "partial"
          ? ["goods"]
          : ["visit", "goods"]

    const currentVal = String(preferredCauseId || this.causeSelectTarget.value || "")
    const select = this.causeSelectTarget
    select.innerHTML = ""

    const placeholder = document.createElement("option")
    placeholder.value = ""
    placeholder.textContent = "Elegí el motivo"
    select.appendChild(placeholder)

    allowedCategories.forEach((cat) => {
      const list = this.causesValue.filter((c) => c.category === cat)
      if (!list.length) return

      const group = allowedCategories.length > 1 ? document.createElement("optgroup") : select
      if (group !== select) {
        group.label = CATEGORY_LABELS[cat] || cat
      }

      list.forEach((cause) => {
        const opt = document.createElement("option")
        opt.value = String(cause.id)
        opt.textContent = cause.name
        group.appendChild(opt)
      })

      if (group !== select) {
        select.appendChild(group)
      }
    })

    const validValues = this.causesValue
      .filter((c) => allowedCategories.includes(c.category))
      .map((c) => String(c.id))

    select.value = validValues.includes(currentVal) ? currentVal : ""
    select.dispatchEvent(new Event("change", { bubbles: false }))
  }

  updateRequirementsAndUrgency() {
    const causeId = Number(this.hasCauseSelectTarget ? this.causeSelectTarget.value : 0)
    const cause = this.causesValue.find((c) => c.id === causeId)
    const requiresNotes = Boolean(cause?.requires_notes)

    if (this.hasNotesInputTarget) {
      this.notesInputTarget.required = requiresNotes
    }
    if (this.hasNotesLabelTarget) {
      this.notesLabelTarget.textContent = requiresNotes ? "Comentario obligatorio" : "Comentario (opcional)"
    }

    const blocked = Boolean(this.hasVehicleBlockedInputTarget && !this.vehicleBlockedGroupTarget?.hidden && this.vehicleBlockedInputTarget.checked)
    const forcedUrgent = Boolean(cause?.default_urgent || blocked)

    if (this.hasUrgentInputTarget) {
      if (forcedUrgent) {
        this.urgentInputTarget.checked = true
        this.urgentInputTarget.disabled = true
      } else {
        this.urgentInputTarget.disabled = false
        if (!this.userToggledUrgent) {
          this.urgentInputTarget.checked = false
        }
      }
    }

    if (this.hasUrgentTipTarget) {
      this.urgentTipTarget.hidden = !forcedUrgent
    }
  }

  updateEffectHint(hasStop, outcome) {
    if (!this.hasEffectHintTarget) return
    if (!hasStop) {
      this.effectHintTarget.textContent = "El reporte queda vinculado a la ruta sin cambiar el estado de sus paradas."
    } else if (outcome === "pending_visit") {
      this.effectHintTarget.textContent = "Se registra el aviso y la parada se mantiene pendiente para completarse más tarde."
    } else if (outcome === "partial") {
      this.effectHintTarget.textContent = "La parada pasará a «Entrega parcial» y podrás reprogramar el saldo pendiente."
    } else {
      this.effectHintTarget.textContent = "La parada quedará como «No entregada» y podrás reprogramarla desde el detalle del caso."
    }
  }

  currentRoute() {
    if (!this.hasRouteSelectTarget) return null
    const routeId = Number(this.routeSelectTarget.value)
    return this.routesValue.find((r) => r.id === routeId) || null
  }
}
