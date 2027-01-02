// Mejora progresiva de <input type="date"> y <input type="time">:
// Reemplaza los selectores nativos del navegador (que dependen del idioma del SO, mostrando
// "December / Clear / Today" o formato 12h AM/PM) por selectores 100% en español rioplatense
// (formato 24 h y fecha actual calculada en zona horaria America/Argentina/Buenos_Aires),
// manteniendo el <input> original sincronizado para Rails, validaciones HTML5 y Stimulus.

const BUENOS_AIRES_TZ = "America/Argentina/Buenos_Aires"

const MONTH_NAMES = [
  "Enero", "Febrero", "Marzo", "Abril", "Mayo", "Junio",
  "Julio", "Agosto", "Septiembre", "Octubre", "Noviembre", "Diciembre"
]

const SHORT_MONTHS = [
  "ene", "feb", "mar", "abr", "may", "jun",
  "jul", "ago", "sep", "oct", "nov", "dic"
]

const SHORT_WEEKDAYS_UTC = ["Dom", "Lun", "Mar", "Mié", "Jue", "Vie", "Sáb"]

const CALENDAR_WEEKDAYS = [
  { short: "lu", full: "Lunes" },
  { short: "ma", full: "Martes" },
  { short: "mi", full: "Miércoles" },
  { short: "ju", full: "Jueves" },
  { short: "vi", full: "Viernes" },
  { short: "sá", full: "Sábado" },
  { short: "do", full: "Domingo" }
]

const NATIVE_VALUE_DESC = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")

const CALENDAR_SVG = `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect width="18" height="18" x="3" y="4" rx="2"/><path d="M16 2v4M8 2v4M3 10h18"/></svg>`
const CLOCK_SVG = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="10"/><polyline points="12 6 12 12 16 14"/></svg>`
const CHEVRON_LEFT_SVG = `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m15 18-6-6 6-6"/></svg>`
const CHEVRON_RIGHT_SVG = `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m9 18 6-6-6-6"/></svg>`

function getNativeValue(input) {
  return NATIVE_VALUE_DESC?.get ? NATIVE_VALUE_DESC.get.call(input) : input.value
}

function setNativeValue(input, val) {
  if (NATIVE_VALUE_DESC?.set) {
    NATIVE_VALUE_DESC.set.call(input, val)
  } else {
    input.value = val
  }
}

function hookValueProperty(input, onSet) {
  if (!NATIVE_VALUE_DESC?.get || !NATIVE_VALUE_DESC?.set || input.__rhValueHooked) return
  input.__rhValueHooked = true
  Object.defineProperty(input, "value", {
    configurable: true,
    enumerable: true,
    get() {
      return NATIVE_VALUE_DESC.get.call(this)
    },
    set(val) {
      NATIVE_VALUE_DESC.set.call(this, val)
      onSet()
    }
  })
}

export function todayInBuenosAiresISO() {
  try {
    const parts = new Intl.DateTimeFormat("en-CA", {
      timeZone: BUENOS_AIRES_TZ,
      year: "numeric",
      month: "2-digit",
      day: "2-digit"
    }).formatToParts(new Date())
    const y = parts.find((p) => p.type === "year")?.value
    const m = parts.find((p) => p.type === "month")?.value
    const d = parts.find((p) => p.type === "day")?.value
    if (y && m && d) return `${y}-${m}-${d}`
  } catch (_e) {
    // Fallback manual UTC-3 (Buenos Aires no usa horario de verano)
  }
  const ba = new Date(Date.now() - 3 * 3600 * 1000)
  return ba.toISOString().slice(0, 10)
}

function parseISODate(iso) {
  if (!iso || typeof iso !== "string") return null
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso.trim())
  if (!m) return null
  const year = Number(m[1])
  const month = Number(m[2])
  const day = Number(m[3])
  if (month < 1 || month > 12 || day < 1 || day > 31) return null
  const dt = new Date(Date.UTC(year, month - 1, day))
  if (dt.getUTCFullYear() !== year || dt.getUTCMonth() !== month - 1 || dt.getUTCDate() !== day) return null
  return { year, month, day, utcDay: dt.getUTCDay() }
}

function toISODate(year, month, day) {
  return `${String(year).padStart(4, "0")}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`
}

function formatDateDDMMYYYY(iso) {
  const p = parseISODate(iso)
  if (!p) return ""
  return `${String(p.day).padStart(2, "0")}/${String(p.month).padStart(2, "0")}/${p.year}`
}

function formatShortEsDate(iso) {
  const p = parseISODate(iso)
  if (!p) return ""
  return `${SHORT_WEEKDAYS_UTC[p.utcDay]} ${String(p.day).padStart(2, "0")} ${SHORT_MONTHS[p.month - 1]}`
}

function normalizeTimeValue(raw) {
  if (!raw || typeof raw !== "string") return ""
  const m = /^([01]\d|2[0-3]):([0-5]\d)/.exec(raw.trim())
  return m ? `${m[1]}:${m[2]}` : ""
}

function normalizeToTimeBounds(input, value) {
  const normalized = normalizeTimeValue(value)
  if (!normalized) return ""
  const min = normalizeTimeValue(input.min) || "06:00"
  const max = normalizeTimeValue(input.max) || "22:00"
  if (normalized < min) return min
  if (normalized > max) return max
  return normalized
}

function copyLayoutClasses(input, wrapper) {
  input.classList.forEach((cls) => {
    if (
      cls === "w-auto" ||
      cls.startsWith("w-[") ||
      cls.startsWith("min-w-") ||
      cls.startsWith("max-w-") ||
      cls.startsWith("flex-") ||
      cls.includes(":col-span-") ||
      cls.startsWith("col-span-")
    ) {
      wrapper.classList.add(cls)
    }
  })
}

function buildTriggerClasses(input, extraClass) {
  const kept = []
  input.classList.forEach((cls) => {
    if (cls === "rh-input" || cls === "rh-datetime-native") return
    if (cls === "w-auto" || cls.startsWith("w-[") || cls.startsWith("min-w-") || cls.startsWith("max-w-")) return
    kept.push(cls)
  })
  return ["rh-cselect-trigger", extraClass, ...kept].join(" ")
}

let activePicker = null

function closeActivePicker() {
  if (activePicker) activePicker.close()
}

class StyledDateInput {
  static instances = new WeakMap()

  static mountAll(root = document) {
    if (!root?.querySelectorAll) return
    root.querySelectorAll('input[type="date"]').forEach((input) => {
      if (!StyledDateInput.instances.has(input)) {
        StyledDateInput.instances.set(input, new StyledDateInput(input))
      } else {
        StyledDateInput.instances.get(input).sync()
      }
    })
  }

  constructor(input) {
    this.input = input
    this.isOpen = false
    this.dayctrlEl = input.closest(".rh-dayctrl-date")
    this.isDayctrl = Boolean(this.dayctrlEl)
    this.viewYear = 2026
    this.viewMonth = 1

    this.build()
    this.observe()
    this.sync()
  }

  build() {
    this.input.classList.add("rh-datetime-native")
    this.input.tabIndex = -1
    hookValueProperty(this.input, () => this.sync())

    if (this.isDayctrl) {
      this.wrapper = this.dayctrlEl
      this.trigger = this.dayctrlEl
      this.labelEl = this.dayctrlEl.querySelector("span")
      this.trigger.tabIndex = 0
      this.trigger.setAttribute("role", "button")
      this.trigger.setAttribute("aria-haspopup", "dialog")
      this.trigger.setAttribute("aria-expanded", "false")
    } else {
      this.wrapper = document.createElement("div")
      this.wrapper.className = "rh-cselect rh-cdate"
      copyLayoutClasses(this.input, this.wrapper)

      this.input.parentNode.insertBefore(this.wrapper, this.input)
      this.wrapper.appendChild(this.input)

      this.trigger = document.createElement("button")
      this.trigger.type = "button"
      this.trigger.className = buildTriggerClasses(this.input, "rh-cdate-trigger")
      this.trigger.setAttribute("aria-haspopup", "dialog")
      this.trigger.setAttribute("aria-expanded", "false")
      const ariaLabel = this.input.getAttribute("aria-label")
      if (ariaLabel) this.trigger.setAttribute("aria-label", ariaLabel)

      this.labelEl = document.createElement("span")
      this.labelEl.className = "rh-cselect-label"

      const iconEl = document.createElement("span")
      iconEl.className = "rh-cselect-chevron rh-cdatetime-icon"
      iconEl.innerHTML = CALENDAR_SVG

      this.trigger.append(this.labelEl, iconEl)
      this.wrapper.appendChild(this.trigger)

      const enclosingLabel = this.input.closest("label")
      if (enclosingLabel && !enclosingLabel.dataset.rhCdateBound) {
        enclosingLabel.dataset.rhCdateBound = "1"
        enclosingLabel.addEventListener("click", (e) => {
          if (this.wrapper.contains(e.target)) return
          e.preventDefault()
          if (!this.input.disabled) this.trigger.focus()
        })
      }
    }

    this.popover = document.createElement("div")
    this.popover.className = "rh-datepicker-popover"
    this.popover.setAttribute("role", "dialog")
    this.popover.setAttribute("aria-label", "Selector de fecha")
    this.popover.hidden = true

    this.trigger.addEventListener("click", (e) => {
      e.preventDefault()
      e.stopPropagation()
      if (this.input.disabled) return
      this.isOpen ? this.close() : this.open()
    })

    this.trigger.addEventListener("keydown", (e) => {
      if (this.input.disabled) return
      if (e.key === "Enter" || e.key === " " || e.key === "ArrowDown") {
        e.preventDefault()
        if (!this.isOpen) this.open()
      } else if (e.key === "Escape" && this.isOpen) {
        e.preventDefault()
        e.stopPropagation()
        this.close({ restoreFocus: true })
      }
    })

    this.input.addEventListener("change", () => this.sync())
    this.input.addEventListener("focus", () => this.trigger.focus())
    this.input.addEventListener("invalid", () => this.wrapper.classList.add("is-invalid"))
  }

  observe() {
    this.observer = new MutationObserver(() => {
      this.sync()
      if (this.isOpen) {
        this.renderCalendar()
        this.positionPopover()
      }
    })
    this.observer.observe(this.input, {
      attributes: true,
      attributeFilter: ["disabled", "required", "min", "max", "value"]
    })
  }

  sync() {
    if (!this.input.isConnected) {
      this.destroy()
      return
    }

    const val = getNativeValue(this.input)
    if (this.isDayctrl) {
      if (this.labelEl && val) {
        const formatted = formatShortEsDate(val)
        if (formatted) this.labelEl.textContent = formatted
      }
    } else {
      const formatted = formatDateDDMMYYYY(val)
      this.labelEl.textContent = formatted || "dd/mm/aaaa"
      this.trigger.classList.toggle("is-placeholder", !formatted)
      this.trigger.disabled = this.input.disabled
      this.wrapper.classList.toggle("is-disabled", this.input.disabled)
      if (formatted) this.wrapper.classList.remove("is-invalid")
    }
  }

  portalContainer() {
    return this.input.closest("dialog[open]") || document.body
  }

  open() {
    if (activePicker && activePicker !== this) activePicker.close()

    const current = parseISODate(getNativeValue(this.input)) || parseISODate(todayInBuenosAiresISO())
    this.viewYear = current.year
    this.viewMonth = current.month

    this.renderCalendar()
    const container = this.portalContainer()
    if (this.popover.parentNode !== container) container.appendChild(this.popover)

    this.popover.hidden = false
    this.isOpen = true
    this.wrapper.classList.add("is-open")
    this.trigger.setAttribute("aria-expanded", "true")
    activePicker = this

    this.positionPopover()
    this.bindGlobalListeners()
  }

  close({ restoreFocus = false } = {}) {
    if (!this.isOpen) return
    this.isOpen = false
    this.popover.hidden = true
    this.wrapper.classList.remove("is-open")
    this.trigger.setAttribute("aria-expanded", "false")
    this.unbindGlobalListeners()
    if (activePicker === this) activePicker = null
    if (restoreFocus) this.trigger.focus()
  }

  destroy() {
    this.close()
    this.observer?.disconnect()
    this.popover?.remove()
  }

  isOutOfBounds(iso) {
    const min = this.input.min
    const max = this.input.max
    if (min && iso < min) return true
    if (max && iso > max) return true
    return false
  }

  shiftMonth(delta) {
    let m = this.viewMonth + delta
    let y = this.viewYear
    while (m < 1) {
      m += 12
      y -= 1
    }
    while (m > 12) {
      m -= 12
      y += 1
    }
    this.viewMonth = m
    this.viewYear = y
    this.renderCalendar()
  }

  selectDate(iso) {
    if (iso && this.isOutOfBounds(iso)) return
    const prev = getNativeValue(this.input)
    setNativeValue(this.input, iso)
    this.sync()
    this.close({ restoreFocus: true })
    if (prev !== iso) {
      this.input.dispatchEvent(new Event("input", { bubbles: true }))
      this.input.dispatchEvent(new Event("change", { bubbles: true }))
    }
  }

  renderCalendar() {
    const selectedISO = getNativeValue(this.input)
    const todayISO = todayInBuenosAiresISO()

    this.popover.innerHTML = ""

    // Encabezado: Mes Año + navegación en español
    const header = document.createElement("div")
    header.className = "rh-dp-header"

    const title = document.createElement("div")
    title.className = "rh-dp-title"
    title.textContent = `${MONTH_NAMES[this.viewMonth - 1]} ${this.viewYear}`

    const nav = document.createElement("div")
    nav.className = "rh-dp-nav"

    const prevBtn = document.createElement("button")
    prevBtn.type = "button"
    prevBtn.className = "rh-dp-nav-btn"
    prevBtn.title = "Mes anterior"
    prevBtn.setAttribute("aria-label", "Mes anterior")
    prevBtn.innerHTML = CHEVRON_LEFT_SVG
    prevBtn.addEventListener("click", (e) => {
      e.preventDefault()
      e.stopPropagation()
      this.shiftMonth(-1)
    })

    const nextBtn = document.createElement("button")
    nextBtn.type = "button"
    nextBtn.className = "rh-dp-nav-btn"
    nextBtn.title = "Mes siguiente"
    nextBtn.setAttribute("aria-label", "Mes siguiente")
    nextBtn.innerHTML = CHEVRON_RIGHT_SVG
    nextBtn.addEventListener("click", (e) => {
      e.preventDefault()
      e.stopPropagation()
      this.shiftMonth(1)
    })

    nav.append(prevBtn, nextBtn)
    header.append(title, nav)
    this.popover.appendChild(header)

    // Días de la semana (Lunes a Domingo)
    const weekdaysRow = document.createElement("div")
    weekdaysRow.className = "rh-dp-weekdays"
    CALENDAR_WEEKDAYS.forEach((wd) => {
      const cell = document.createElement("span")
      cell.className = "rh-dp-weekday"
      cell.title = wd.full
      cell.textContent = wd.short
      weekdaysRow.appendChild(cell)
    })
    this.popover.appendChild(weekdaysRow)

    // Grilla de días (6 semanas empezando en lunes)
    const grid = document.createElement("div")
    grid.className = "rh-dp-grid"

    const firstOfMonth = new Date(Date.UTC(this.viewYear, this.viewMonth - 1, 1))
    const mondayOffset = (firstOfMonth.getUTCDay() + 6) % 7
    const startUTC = new Date(Date.UTC(this.viewYear, this.viewMonth - 1, 1 - mondayOffset))

    for (let i = 0; i < 42; i++) {
      const d = new Date(startUTC.getTime() + i * 86400000)
      const y = d.getUTCFullYear()
      const m = d.getUTCMonth() + 1
      const dayNum = d.getUTCDate()
      const iso = toISODate(y, m, dayNum)
      const isOutside = m !== this.viewMonth || y !== this.viewYear
      const disabled = this.isOutOfBounds(iso)

      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = "rh-dp-day"
      if (isOutside) btn.classList.add("is-outside")
      if (iso === todayISO) btn.classList.add("is-today")
      if (iso === selectedISO) btn.classList.add("is-selected")
      btn.disabled = disabled
      btn.textContent = String(dayNum)
      btn.setAttribute("aria-label", formatDateDDMMYYYY(iso))
      if (iso === selectedISO) btn.setAttribute("aria-current", "date")

      btn.addEventListener("mousedown", (e) => e.preventDefault())
      btn.addEventListener("click", (e) => {
        e.preventDefault()
        e.stopPropagation()
        if (!disabled) this.selectDate(iso)
      })

      grid.appendChild(btn)
    }
    this.popover.appendChild(grid)

    // Pie en español: Borrar / Cerrar + Hoy (en zona horaria Buenos Aires)
    const footer = document.createElement("div")
    footer.className = "rh-dp-footer"

    const leftBtn = document.createElement("button")
    leftBtn.type = "button"
    leftBtn.className = "rh-dp-action"
    if (this.input.required || this.isDayctrl) {
      leftBtn.textContent = "Cerrar"
      leftBtn.addEventListener("click", (e) => {
        e.preventDefault()
        e.stopPropagation()
        this.close({ restoreFocus: true })
      })
    } else {
      leftBtn.textContent = "Borrar"
      leftBtn.disabled = !selectedISO
      leftBtn.addEventListener("click", (e) => {
        e.preventDefault()
        e.stopPropagation()
        this.selectDate("")
      })
    }

    const todayBtn = document.createElement("button")
    todayBtn.type = "button"
    todayBtn.className = "rh-dp-action rh-dp-action-primary"
    todayBtn.textContent = "Hoy"
    todayBtn.disabled = this.isOutOfBounds(todayISO)
    todayBtn.addEventListener("click", (e) => {
      e.preventDefault()
      e.stopPropagation()
      if (!todayBtn.disabled) this.selectDate(todayISO)
    })

    footer.append(leftBtn, todayBtn)
    this.popover.appendChild(footer)
  }

  positionPopover() {
    if (!this.isOpen) return
    if (!this.trigger.isConnected) {
      this.close()
      return
    }

    const anchor = this.isDayctrl ? (this.trigger.closest(".rh-dayctrl") || this.trigger) : this.trigger
    const rect = anchor.getBoundingClientRect()
    const viewportW = window.innerWidth
    const viewportH = window.innerHeight
    const margin = 8
    const gap = 5
    const popW = 268

    let left = rect.left
    if (left + popW > viewportW - margin) {
      left = Math.max(margin, viewportW - popW - margin)
    }

    this.popover.style.width = `${popW}px`
    this.popover.style.left = `${left}px`

    const popH = this.popover.offsetHeight || 302
    const spaceBelow = viewportH - rect.bottom - margin
    const spaceAbove = rect.top - margin
    const openUpward = spaceBelow < popH && spaceAbove > spaceBelow

    if (openUpward) {
      this.popover.style.top = "auto"
      this.popover.style.bottom = `${viewportH - rect.top + gap}px`
    } else {
      this.popover.style.bottom = "auto"
      this.popover.style.top = `${rect.bottom + gap}px`
    }
  }

  bindGlobalListeners() {
    this.onDocPointerDown = (e) => {
      if (this.wrapper.contains(e.target) || this.popover.contains(e.target)) return
      this.close()
    }
    this.onDocKeyDown = (e) => {
      if (e.key === "Escape") {
        e.preventDefault()
        e.stopPropagation()
        this.close({ restoreFocus: true })
      }
    }
    this.onViewportChange = (e) => {
      if (e?.type === "scroll" && this.popover.contains(e.target)) return
      this.positionPopover()
    }

    document.addEventListener("pointerdown", this.onDocPointerDown, true)
    document.addEventListener("keydown", this.onDocKeyDown, true)
    window.addEventListener("resize", this.onViewportChange)
    window.addEventListener("scroll", this.onViewportChange, true)
  }

  unbindGlobalListeners() {
    if (this.onDocPointerDown) document.removeEventListener("pointerdown", this.onDocPointerDown, true)
    if (this.onDocKeyDown) document.removeEventListener("keydown", this.onDocKeyDown, true)
    if (this.onViewportChange) {
      window.removeEventListener("resize", this.onViewportChange)
      window.removeEventListener("scroll", this.onViewportChange, true)
    }
  }
}

class StyledTimeInput {
  static instances = new WeakMap()

  static mountAll(root = document) {
    if (!root?.querySelectorAll) return
    root.querySelectorAll('input[type="time"]').forEach((input) => {
      if (!StyledTimeInput.instances.has(input)) {
        StyledTimeInput.instances.set(input, new StyledTimeInput(input))
      } else {
        StyledTimeInput.instances.get(input).sync()
      }
    })
  }

  constructor(input) {
    this.input = input
    this.input.min = "06:00"
    this.input.max = "22:00"
    this.isOpen = false
    this.valueOnOpen = ""
    this.digitBuffer = ""
    this.digitTimer = null

    this.build()
    this.observe()
    this.sync()
  }

  build() {
    this.wrapper = document.createElement("div")
    this.wrapper.className = "rh-cselect rh-ctime"
    copyLayoutClasses(this.input, this.wrapper)

    this.input.parentNode.insertBefore(this.wrapper, this.input)
    this.wrapper.appendChild(this.input)
    this.input.classList.add("rh-datetime-native")
    this.input.tabIndex = -1
    hookValueProperty(this.input, () => this.sync())

    this.trigger = document.createElement("button")
    this.trigger.type = "button"
    this.trigger.className = buildTriggerClasses(this.input, "rh-ctime-trigger")
    this.trigger.setAttribute("aria-haspopup", "dialog")
    this.trigger.setAttribute("aria-expanded", "false")
    const ariaLabel = this.input.getAttribute("aria-label")
    if (ariaLabel) this.trigger.setAttribute("aria-label", ariaLabel)

    this.labelEl = document.createElement("span")
    this.labelEl.className = "rh-cselect-label font-mono"

    const iconEl = document.createElement("span")
    iconEl.className = "rh-cselect-chevron rh-cdatetime-icon"
    iconEl.innerHTML = CLOCK_SVG

    this.trigger.append(this.labelEl, iconEl)
    this.wrapper.appendChild(this.trigger)

    this.popover = document.createElement("div")
    this.popover.className = "rh-timepicker-popover"
    this.popover.setAttribute("role", "dialog")
    this.popover.setAttribute("aria-label", "Selector de hora (24 horas)")
    this.popover.hidden = true

    this.trigger.addEventListener("click", (e) => {
      e.preventDefault()
      e.stopPropagation()
      if (this.input.disabled) return
      this.isOpen ? this.close() : this.open()
    })

    this.trigger.addEventListener("keydown", (e) => this.handleKeyDown(e))
    this.input.addEventListener("change", () => this.sync())
    this.input.addEventListener("focus", () => this.trigger.focus())
    this.input.addEventListener("invalid", () => this.wrapper.classList.add("is-invalid"))

    const enclosingLabel = this.input.closest("label")
    if (enclosingLabel && !enclosingLabel.dataset.rhCtimeBound) {
      enclosingLabel.dataset.rhCtimeBound = "1"
      enclosingLabel.addEventListener("click", (e) => {
        if (this.wrapper.contains(e.target)) return
        e.preventDefault()
        if (!this.input.disabled) this.trigger.focus()
      })
    }
  }

  observe() {
    this.observer = new MutationObserver(() => {
      this.sync()
      if (this.isOpen) {
        this.renderTimeColumns(false)
        this.positionPopover()
      }
    })
    this.observer.observe(this.input, {
      attributes: true,
      attributeFilter: ["disabled", "required", "value"]
    })
  }

  sync() {
    if (!this.input.isConnected) {
      this.destroy()
      return
    }

    const raw = getNativeValue(this.input)
    const normalized = normalizeToTimeBounds(this.input, raw)
    if (raw && normalized && raw !== normalized) {
      setNativeValue(this.input, normalized)
    }

    this.labelEl.textContent = normalized || "--:--"
    this.trigger.classList.toggle("is-placeholder", !normalized)
    this.trigger.disabled = this.input.disabled
    this.wrapper.classList.toggle("is-disabled", this.input.disabled)
    if (normalized) this.wrapper.classList.remove("is-invalid")
  }

  portalContainer() {
    return this.input.closest("dialog[open]") || document.body
  }

  open() {
    if (activePicker && activePicker !== this) activePicker.close()

    this.valueOnOpen = normalizeTimeValue(getNativeValue(this.input))
    this.renderTimeColumns(true)

    const container = this.portalContainer()
    if (this.popover.parentNode !== container) container.appendChild(this.popover)

    this.popover.hidden = false
    this.isOpen = true
    this.wrapper.classList.add("is-open")
    this.trigger.setAttribute("aria-expanded", "true")
    activePicker = this

    this.positionPopover()
    this.scrollSelectedIntoView()
    this.bindGlobalListeners()
  }

  close({ restoreFocus = false, emitIfChanged = true } = {}) {
    if (!this.isOpen) return
    this.isOpen = false
    this.popover.hidden = true
    this.wrapper.classList.remove("is-open")
    this.trigger.setAttribute("aria-expanded", "false")
    this.unbindGlobalListeners()
    if (activePicker === this) activePicker = null

    const current = normalizeTimeValue(getNativeValue(this.input))
    if (emitIfChanged && current !== this.valueOnOpen) {
      this.valueOnOpen = current
      this.input.dispatchEvent(new Event("input", { bubbles: true }))
      this.input.dispatchEvent(new Event("change", { bubbles: true }))
    }

    if (restoreFocus) this.trigger.focus()
  }

  destroy() {
    this.close({ emitIfChanged: false })
    this.observer?.disconnect()
    this.popover?.remove()
  }

  handleKeyDown(e) {
    if (this.input.disabled) return

    if (e.key === "Enter" || e.key === " " || e.key === "ArrowDown") {
      e.preventDefault()
      if (!this.isOpen) this.open()
      return
    }

    if (e.key === "Escape" && this.isOpen) {
      e.preventDefault()
      e.stopPropagation()
      this.close({ restoreFocus: true })
      return
    }

    if ((e.key === "Backspace" || e.key === "Delete") && !this.input.required) {
      e.preventDefault()
      this.commitImmediate("")
      return
    }

    if (/^\d$/.test(e.key) && !e.ctrlKey && !e.metaKey && !e.altKey) {
      e.preventDefault()
      clearTimeout(this.digitTimer)
      this.digitBuffer += e.key
      this.digitTimer = setTimeout(() => {
        this.digitBuffer = ""
      }, 1100)

      if (this.digitBuffer.length === 4) {
        const hh = Number(this.digitBuffer.slice(0, 2))
        const mm = Number(this.digitBuffer.slice(2, 4))
        this.digitBuffer = ""
        if (hh >= 6 && hh <= 22 && mm >= 0 && mm <= 59) {
          const val = `${String(hh).padStart(2, "0")}:${String(mm).padStart(2, "0")}`
          this.commitImmediate(normalizeToTimeBounds(this.input, val))
        }
      }
    }
  }

  commitImmediate(nextVal) {
    const prev = normalizeTimeValue(getNativeValue(this.input))
    setNativeValue(this.input, nextVal)
    this.valueOnOpen = nextVal
    this.sync()
    if (this.isOpen) this.renderTimeColumns(false)
    if (prev !== nextVal) {
      this.input.dispatchEvent(new Event("input", { bubbles: true }))
      this.input.dispatchEvent(new Event("change", { bubbles: true }))
    }
  }

  renderTimeColumns() {
    const current = normalizeTimeValue(getNativeValue(this.input))
    const [curH, curM] = current ? current.split(":") : ["", ""]

    this.popover.innerHTML = ""

    const head = document.createElement("div")
    head.className = "rh-tp-head"
    head.innerHTML = `<span>Hora (24 h)</span><span>Min</span>`
    this.popover.appendChild(head)

    const cols = document.createElement("div")
    cols.className = "rh-tp-cols"

    const hoursCol = document.createElement("div")
    hoursCol.className = "rh-tp-col"
    for (let h = 6; h <= 22; h++) {
      const hh = String(h).padStart(2, "0")
      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = "rh-tp-opt"
      if (hh === curH) btn.classList.add("is-selected")
      btn.textContent = hh
      btn.addEventListener("mousedown", (e) => e.preventDefault())
      btn.addEventListener("click", (e) => {
        e.preventDefault()
        e.stopPropagation()
        const mm = curM || "00"
        setNativeValue(this.input, `${hh}:${mm}`)
        this.sync()
        this.renderTimeColumns()
        this.scrollSelectedIntoView()
      })
      hoursCol.appendChild(btn)
    }

    const minsSet = curH === "22"
      ? new Set(["00"])
      : new Set(["00", "05", "10", "15", "20", "25", "30", "35", "40", "45", "50", "55"])
    if (curM) minsSet.add(curM)
    const mins = Array.from(minsSet).sort()

    const minsCol = document.createElement("div")
    minsCol.className = "rh-tp-col"
    mins.forEach((mm) => {
      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = "rh-tp-opt"
      if (mm === curM) btn.classList.add("is-selected")
      btn.textContent = mm
      btn.addEventListener("mousedown", (e) => e.preventDefault())
      btn.addEventListener("click", (e) => {
        e.preventDefault()
        e.stopPropagation()
        const hh = curH || "08"
        setNativeValue(this.input, `${hh}:${mm}`)
        this.sync()
        this.close({ restoreFocus: true, emitIfChanged: true })
      })
      minsCol.appendChild(btn)
    })

    cols.append(hoursCol, minsCol)
    this.popover.appendChild(cols)

    if (!this.input.required) {
      const footer = document.createElement("div")
      footer.className = "rh-tp-footer"
      const clearBtn = document.createElement("button")
      clearBtn.type = "button"
      clearBtn.className = "rh-dp-action"
      clearBtn.textContent = "Borrar"
      clearBtn.disabled = !current
      clearBtn.addEventListener("click", (e) => {
        e.preventDefault()
        e.stopPropagation()
        setNativeValue(this.input, "")
        this.sync()
        this.close({ restoreFocus: true, emitIfChanged: true })
      })
      footer.appendChild(clearBtn)
      this.popover.appendChild(footer)
    }
  }

  scrollSelectedIntoView() {
    this.popover.querySelectorAll(".rh-tp-opt.is-selected").forEach((el) => {
      el.scrollIntoView({ block: "center" })
    })
  }

  positionPopover() {
    if (!this.isOpen) return
    if (!this.trigger.isConnected) {
      this.close({ emitIfChanged: false })
      return
    }

    const rect = this.trigger.getBoundingClientRect()
    const viewportW = window.innerWidth
    const viewportH = window.innerHeight
    const margin = 8
    const gap = 4
    const popW = Math.max(176, Math.min(210, rect.width))

    let left = rect.left
    if (left + popW > viewportW - margin) {
      left = Math.max(margin, viewportW - popW - margin)
    }

    this.popover.style.width = `${popW}px`
    this.popover.style.left = `${left}px`

    const popH = this.popover.offsetHeight || 236
    const spaceBelow = viewportH - rect.bottom - margin
    const spaceAbove = rect.top - margin
    const openUpward = spaceBelow < popH && spaceAbove > spaceBelow

    if (openUpward) {
      this.popover.style.top = "auto"
      this.popover.style.bottom = `${viewportH - rect.top + gap}px`
    } else {
      this.popover.style.bottom = "auto"
      this.popover.style.top = `${rect.bottom + gap}px`
    }
  }

  bindGlobalListeners() {
    this.onDocPointerDown = (e) => {
      if (this.wrapper.contains(e.target) || this.popover.contains(e.target)) return
      this.close({ emitIfChanged: true })
    }
    this.onViewportChange = (e) => {
      if (e?.type === "scroll" && this.popover.contains(e.target)) return
      this.positionPopover()
    }

    document.addEventListener("pointerdown", this.onDocPointerDown, true)
    window.addEventListener("resize", this.onViewportChange)
    window.addEventListener("scroll", this.onViewportChange, true)
  }

  unbindGlobalListeners() {
    if (this.onDocPointerDown) document.removeEventListener("pointerdown", this.onDocPointerDown, true)
    if (this.onViewportChange) {
      window.removeEventListener("resize", this.onViewportChange)
      window.removeEventListener("scroll", this.onViewportChange, true)
    }
  }
}

export function installStyledDateTimes() {
  if (window.__rhStyledDateTimesInstalled) return
  window.__rhStyledDateTimesInstalled = true

  const mount = (root = document) => {
    StyledDateInput.mountAll(root)
    StyledTimeInput.mountAll(root)
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => mount(document))
  } else {
    mount(document)
  }

  document.addEventListener("turbo:load", () => mount(document))
  document.addEventListener("turbo:frame-load", (e) => mount(e.target))
  document.addEventListener("turbo:render", () => mount(document))
  document.addEventListener("turbo:before-cache", () => closeActivePicker())

  const selector = 'input[type="date"]:not(.rh-datetime-native), input[type="time"]:not(.rh-datetime-native)'
  const docObserver = new MutationObserver((mutations) => {
    for (const m of mutations) {
      m.addedNodes.forEach((node) => {
        if (node.nodeType !== Node.ELEMENT_NODE) return
        if (node.matches?.(selector)) {
          mount(node.parentNode || document)
        } else if (node.querySelector?.(selector)) {
          mount(node)
        }
      })
    }
  })

  const startObserver = () => {
    if (document.body) {
      docObserver.observe(document.body, { childList: true, subtree: true })
    }
  }

  if (document.body) {
    startObserver()
  } else {
    document.addEventListener("DOMContentLoaded", startObserver, { once: true })
  }
}
