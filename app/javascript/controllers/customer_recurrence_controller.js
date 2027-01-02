import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "workMode",
    "daysBlock",
    "oneOffBlock",
    "dayButton",
    "dayCard",
    "emptyDaysHint"
  ]

  connect() {
    this.syncWorkMode()
    this.syncDayCards()
  }

  toggleWorkMode() {
    this.syncWorkMode()
  }

  toggleDay(event) {
    const btn = event.currentTarget
    const isPressed = btn.getAttribute("aria-pressed") === "true"
    btn.setAttribute("aria-pressed", String(!isPressed))
    this.syncDayCards()
  }

  toggleTimeFields(event) {
    const select = event.currentTarget
    const card = select.closest("[data-time-card]")
    if (card) this.syncTimeCard(card, !card.hidden && !this.isCardInHiddenBlock(card))
  }

  syncWorkMode() {
    const isOneOff = this.hasWorkModeTarget && this.workModeTarget.value === "one_off"

    if (this.hasDaysBlockTarget) {
      this.daysBlockTarget.hidden = isOneOff
    }
    if (this.hasOneOffBlockTarget) {
      this.oneOffBlockTarget.hidden = !isOneOff
      const oneOffCard = this.oneOffBlockTarget.querySelector("[data-time-card]")
      if (oneOffCard) this.syncTimeCard(oneOffCard, isOneOff)
    }

    this.syncDayCards()
  }

  syncDayCards() {
    const isRecurring = !this.hasWorkModeTarget || this.workModeTarget.value !== "one_off"
    const pressedDays = new Set()

    this.dayButtonTargets.forEach((btn) => {
      if (btn.getAttribute("aria-pressed") === "true") {
        pressedDays.add(btn.dataset.day)
      }
    })

    this.dayCardTargets.forEach((card) => {
      const day = card.dataset.day
      const isSelected = pressedDays.has(day)
      card.hidden = !isSelected

      const weekdayInput = card.querySelector("input[data-weekday-input]")
      if (weekdayInput) {
        weekdayInput.disabled = !(isRecurring && isSelected)
      }

      this.syncTimeCard(card, isRecurring && isSelected)
    })

    if (this.hasEmptyDaysHintTarget) {
      this.emptyDaysHintTarget.hidden = pressedDays.size > 0
    }
  }

  syncTimeCard(card, cardEnabled) {
    card.querySelectorAll("[data-schedule-field]").forEach((field) => { field.disabled = !cardEnabled })
    const modeSelect = card.querySelector("select[data-time-mode]")
    const mode = modeSelect ? modeSelect.value : "any"

    if (modeSelect) {
      modeSelect.disabled = !cardEnabled
    }

    const prefBox = card.querySelector("[data-time-section='preferred']")
    if (prefBox) {
      const active = cardEnabled && mode === "preferred"
      prefBox.hidden = mode !== "preferred"
      prefBox.querySelectorAll("select").forEach((inp) => {
        inp.disabled = !active
        inp.required = active
        if (active && !inp.value) inp.value = "10:30"
      })
    }

    const windowBox = card.querySelector("[data-time-section='window']")
    if (windowBox) {
      const active = cardEnabled && mode === "window"
      windowBox.hidden = mode !== "window"
      const inputs = windowBox.querySelectorAll("input")
      inputs.forEach((inp, idx) => {
        inp.disabled = !active
        inp.required = active
        if (active && !inp.value) inp.value = idx === 0 ? "09:00" : "12:00"
      })
    }
  }

  isCardInHiddenBlock(card) {
    return Boolean(card.closest("[hidden]"))
  }
}
