// Mejora progresiva de <select class="rh-select">:
// Reemplaza el menú nativo del SO por un desplegable estilizado con el diseño de RutaHoy
// y exactamente el mismo ancho que el control colapsado, manteniendo el <select> real
// sincronizado para formularios Rails, validaciones HTML5 y otros controladores Stimulus.

class StyledSelect {
  static instances = new WeakMap()
  static openInstance = null

  static mountAll(root = document) {
    if (!root?.querySelectorAll) return
    root.querySelectorAll("select.rh-select").forEach((select) => {
      if (select.multiple || Number(select.size) > 1) return
      if (!StyledSelect.instances.has(select)) {
        StyledSelect.instances.set(select, new StyledSelect(select))
      } else {
        StyledSelect.instances.get(select).sync()
      }
    })
  }

  static closeActive() {
    if (StyledSelect.openInstance) {
      StyledSelect.openInstance.close()
    }
  }

  static prepareForCache() {
    document.querySelectorAll("select.rh-select-native").forEach((select) => {
      StyledSelect.instances.get(select)?.restore()
    })
  }

  constructor(select) {
    this.select = select
    this.originalTabIndex = select.getAttribute("tabindex")
    this.isOpen = false
    this.activeIndex = -1
    this.typeahead = ""
    this.typeaheadTimer = null
    this.optionButtons = []

    this.build()
    this.observe()
    this.sync()
  }

  build() {
    this.wrapper = document.createElement("div")
    this.wrapper.className = "rh-cselect"
    this.copyLayoutClasses()

    this.select.parentNode.insertBefore(this.wrapper, this.select)
    this.wrapper.appendChild(this.select)
    this.select.classList.add("rh-select-native")
    this.select.tabIndex = -1

    this.trigger = document.createElement("button")
    this.trigger.type = "button"
    this.trigger.className = this.buildTriggerClass()
    this.trigger.setAttribute("aria-haspopup", "listbox")
    this.trigger.setAttribute("aria-expanded", "false")
    const ariaLabel = this.select.getAttribute("aria-label")
    if (ariaLabel) this.trigger.setAttribute("aria-label", ariaLabel)

    this.labelEl = document.createElement("span")
    this.labelEl.className = "rh-cselect-label"

    this.chevronEl = document.createElement("span")
    this.chevronEl.className = "rh-cselect-chevron"
    this.chevronEl.innerHTML = `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m6 9 6 6 6-6"/></svg>`

    this.trigger.append(this.labelEl, this.chevronEl)
    this.wrapper.appendChild(this.trigger)

    this.menu = document.createElement("div")
    this.menu.className = "rh-cselect-menu"
    this.menu.setAttribute("role", "listbox")
    this.menu.hidden = true

    this.onTriggerClick = (e) => {
      e.preventDefault()
      e.stopPropagation()
      if (this.select.disabled) return
      this.isOpen ? this.close() : this.open()
    }

    this.onTriggerKeyDown = (e) => this.handleKeyDown(e)
    this.onSelectChange = () => this.sync()
    this.onSelectFocus = () => this.trigger.focus()
    this.onSelectInvalid = () => this.wrapper.classList.add("is-invalid")

    this.trigger.addEventListener("click", this.onTriggerClick)
    this.trigger.addEventListener("keydown", this.onTriggerKeyDown)
    this.select.addEventListener("change", this.onSelectChange)
    this.select.addEventListener("focus", this.onSelectFocus)
    this.select.addEventListener("invalid", this.onSelectInvalid)

    const enclosingLabel = this.select.closest("label")
    if (enclosingLabel && !enclosingLabel.dataset.rhCselectBound) {
      enclosingLabel.dataset.rhCselectBound = "1"
      this.enclosingLabel = enclosingLabel
      this.onLabelClick = (e) => {
        if (this.wrapper.contains(e.target)) return
        e.preventDefault()
        if (!this.select.disabled) this.trigger.focus()
      }
      enclosingLabel.addEventListener("click", this.onLabelClick)
    }
  }

  copyLayoutClasses() {
    this.select.classList.forEach((cls) => {
      if (
        cls === "w-auto" ||
        cls.startsWith("w-[") ||
        cls.startsWith("min-w-") ||
        cls.startsWith("max-w-") ||
        cls.startsWith("flex-") ||
        cls.includes(":col-span-") ||
        cls.startsWith("col-span-")
      ) {
        this.wrapper.classList.add(cls)
      }
    })
  }

  buildTriggerClass() {
    const kept = []
    this.select.classList.forEach((cls) => {
      if (cls === "rh-select" || cls === "rh-select-native") return
      if (cls === "w-auto" || cls.startsWith("w-[") || cls.startsWith("min-w-") || cls.startsWith("max-w-")) return
      kept.push(cls)
    })
    return ["rh-cselect-trigger", ...kept].join(" ")
  }

  observe() {
    this.observer = new MutationObserver(() => {
      this.sync()
      if (this.isOpen) {
        this.renderOptions()
        this.positionMenu()
      }
    })
    this.observer.observe(this.select, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ["disabled"]
    })
  }

  sync() {
    if (!this.select.isConnected) {
      this.destroy()
      return
    }

    const selected = this.select.selectedOptions[0] || this.select.options[0]
    const text = selected ? selected.textContent : ""
    const isPlaceholder = selected && selected.value === "" && this.select.required

    this.labelEl.textContent = text
    this.appendTag(this.labelEl, selected)
    this.trigger.classList.toggle("is-placeholder", Boolean(isPlaceholder))
    this.trigger.disabled = this.select.disabled
    this.wrapper.classList.toggle("is-disabled", this.select.disabled)
    if (this.select.value !== "") this.wrapper.classList.remove("is-invalid")

    if (this.isOpen) this.updateSelectedState()
  }

  portalContainer() {
    return this.select.closest("dialog[open]") || document.body
  }

  open() {
    if (StyledSelect.openInstance && StyledSelect.openInstance !== this) {
      StyledSelect.openInstance.close()
    }

    this.renderOptions()
    const container = this.portalContainer()
    if (this.menu.parentNode !== container) container.appendChild(this.menu)

    this.menu.hidden = false
    this.isOpen = true
    this.wrapper.classList.add("is-open")
    this.trigger.setAttribute("aria-expanded", "true")
    StyledSelect.openInstance = this

    this.positionMenu()

    const currentIdx = this.optionButtons.findIndex((b) => b.dataset.index === String(this.select.selectedIndex))
    this.setActive(currentIdx >= 0 ? currentIdx : 0, true)

    this.bindGlobalListeners()
  }

  close({ restoreFocus = false } = {}) {
    if (!this.isOpen) return
    this.isOpen = false
    this.menu.hidden = true
    this.wrapper.classList.remove("is-open")
    this.trigger.setAttribute("aria-expanded", "false")
    this.unbindGlobalListeners()
    if (StyledSelect.openInstance === this) StyledSelect.openInstance = null
    if (restoreFocus) this.trigger.focus()
  }

  destroy() {
    this.close()
    this.observer?.disconnect()
    this.menu?.remove()
    this.trigger.removeEventListener("click", this.onTriggerClick)
    this.trigger.removeEventListener("keydown", this.onTriggerKeyDown)
    this.select.removeEventListener("change", this.onSelectChange)
    this.select.removeEventListener("focus", this.onSelectFocus)
    this.select.removeEventListener("invalid", this.onSelectInvalid)
    if (this.enclosingLabel) {
      this.enclosingLabel.removeEventListener("click", this.onLabelClick)
      delete this.enclosingLabel.dataset.rhCselectBound
    }
  }

  restore() {
    this.destroy()
    this.wrapper.before(this.select)
    this.wrapper.remove()
    this.select.classList.remove("rh-select-native")
    if (this.originalTabIndex === null) {
      this.select.removeAttribute("tabindex")
    } else {
      this.select.setAttribute("tabindex", this.originalTabIndex)
    }
    StyledSelect.instances.delete(this.select)
  }

  // Etiqueta opcional (ej. "Inactivo") vía data-tag en el <option>
  appendTag(el, opt) {
    const tag = opt?.dataset?.tag
    if (!tag) return
    const span = document.createElement("span")
    span.className = "rh-cselect-tag"
    span.textContent = ` (${tag})`
    el.appendChild(span)
  }

  renderOptions() {
    this.menu.innerHTML = ""
    this.optionButtons = []

    const appendOption = (opt, container) => {
      if (opt.hidden) return
      const idx = opt.index
      const btn = document.createElement("button")
      btn.type = "button"
      btn.className = "rh-cselect-option"
      btn.setAttribute("role", "option")
      btn.dataset.index = String(idx)
      btn.disabled = opt.disabled

      const isSelected = idx === this.select.selectedIndex
      btn.classList.toggle("is-selected", isSelected)
      btn.classList.toggle("is-muted", opt.value === "")
      btn.setAttribute("aria-selected", isSelected ? "true" : "false")

      const textSpan = document.createElement("span")
      textSpan.className = "rh-cselect-option-text"
      textSpan.textContent = opt.textContent
      this.appendTag(textSpan, opt)

      const checkSpan = document.createElement("span")
      checkSpan.className = "rh-cselect-check"
      checkSpan.innerHTML = `<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 6 9 17l-5-5"/></svg>`

      btn.append(textSpan, checkSpan)

      const buttonPos = this.optionButtons.length
      btn.addEventListener("mouseenter", () => {
        if (!opt.disabled) this.setActive(buttonPos, false)
      })
      btn.addEventListener("mousedown", (e) => e.preventDefault())
      btn.addEventListener("click", (e) => {
        e.preventDefault()
        e.stopPropagation()
        if (opt.disabled) return
        this.choose(idx)
      })

      container.appendChild(btn)
      this.optionButtons.push(btn)
    }

    Array.from(this.select.children).forEach((child) => {
      if (child.tagName === "OPTGROUP") {
        const groupLabel = document.createElement("div")
        groupLabel.className = "rh-cselect-group"
        groupLabel.textContent = child.label
        this.menu.appendChild(groupLabel)
        Array.from(child.children).forEach((opt) => {
          if (opt.tagName === "OPTION") appendOption(opt, this.menu)
        })
      } else if (child.tagName === "OPTION") {
        appendOption(child, this.menu)
      }
    })
  }

  updateSelectedState() {
    this.optionButtons.forEach((btn) => {
      const selected = Number(btn.dataset.index) === this.select.selectedIndex
      btn.classList.toggle("is-selected", selected)
      btn.setAttribute("aria-selected", selected ? "true" : "false")
    })
  }

  setActive(pos, scrollIntoView = true) {
    if (!this.optionButtons.length) return
    const clamped = Math.max(0, Math.min(pos, this.optionButtons.length - 1))
    this.activeIndex = clamped
    this.optionButtons.forEach((btn, i) => btn.classList.toggle("is-active", i === clamped))
    if (scrollIntoView) {
      this.optionButtons[clamped]?.scrollIntoView({ block: "nearest" })
    }
  }

  choose(optionIndex) {
    const changed = this.select.selectedIndex !== optionIndex
    this.select.selectedIndex = optionIndex
    this.sync()
    this.close({ restoreFocus: true })
    if (changed) {
      this.select.dispatchEvent(new Event("change", { bubbles: true }))
    }
  }

  positionMenu() {
    if (!this.isOpen) return
    if (!this.trigger.isConnected) {
      this.close()
      return
    }

    const rect = this.trigger.getBoundingClientRect()
    const dialog = this.menu.parentElement?.closest("dialog[open]")
    const bounds = dialog?.getBoundingClientRect()
    const top = bounds?.top || 0
    const left = bounds?.left || 0
    const bottom = bounds?.bottom ?? window.innerHeight
    const margin = 8
    const gap = 4
    const spaceBelow = bottom - rect.bottom - margin
    const spaceAbove = rect.top - top - margin
    const openUpward = spaceBelow < 180 && spaceAbove > spaceBelow
    const maxHeight = Math.max(120, Math.min(280, (openUpward ? spaceAbove : spaceBelow) - gap))

    // Exactamente el mismo ancho que el select colapsado
    this.menu.style.width = `${rect.width}px`
    this.menu.style.minWidth = `${rect.width}px`
    this.menu.style.maxWidth = `${rect.width}px`
    this.menu.style.left = `${rect.left - left}px`
    this.menu.style.maxHeight = `${maxHeight}px`

    if (openUpward) {
      this.menu.style.top = "auto"
      this.menu.style.bottom = `${bottom - rect.top + gap}px`
    } else {
      this.menu.style.bottom = "auto"
      this.menu.style.top = `${rect.bottom - top + gap}px`
    }
  }

  handleKeyDown(e) {
    if (this.select.disabled) return

    switch (e.key) {
      case "Enter":
      case " ":
        e.preventDefault()
        if (!this.isOpen) {
          this.open()
        } else if (this.activeIndex >= 0 && this.optionButtons[this.activeIndex]) {
          const btn = this.optionButtons[this.activeIndex]
          if (!btn.disabled) this.choose(Number(btn.dataset.index))
        }
        break
      case "ArrowDown":
        e.preventDefault()
        if (!this.isOpen) {
          this.open()
        } else {
          this.moveActive(1)
        }
        break
      case "ArrowUp":
        e.preventDefault()
        if (!this.isOpen) {
          this.open()
        } else {
          this.moveActive(-1)
        }
        break
      case "Home":
        if (this.isOpen) {
          e.preventDefault()
          this.setActive(0, true)
        }
        break
      case "End":
        if (this.isOpen) {
          e.preventDefault()
          this.setActive(this.optionButtons.length - 1, true)
        }
        break
      case "Escape":
        if (this.isOpen) {
          e.preventDefault()
          e.stopPropagation()
          this.close({ restoreFocus: true })
        }
        break
      case "Tab":
        if (this.isOpen) this.close()
        break
      default:
        if (e.key.length === 1 && !e.ctrlKey && !e.metaKey && !e.altKey) {
          this.searchByPrefix(e.key)
        }
    }
  }

  moveActive(delta) {
    if (!this.optionButtons.length) return
    let idx = this.activeIndex
    for (let step = 0; step < this.optionButtons.length; step++) {
      idx = (idx + delta + this.optionButtons.length) % this.optionButtons.length
      if (!this.optionButtons[idx].disabled) {
        this.setActive(idx, true)
        return
      }
    }
  }

  searchByPrefix(char) {
    clearTimeout(this.typeaheadTimer)
    this.typeahead += char.toLowerCase()
    this.typeaheadTimer = setTimeout(() => {
      this.typeahead = ""
    }, 550)

    const normalize = (str) =>
      str
        .trim()
        .toLowerCase()
        .normalize("NFD")
        .replace(/[\u0300-\u036f]/g, "")

    const needle = normalize(this.typeahead)

    if (this.isOpen) {
      const matchPos = this.optionButtons.findIndex(
        (btn) => !btn.disabled && normalize(btn.textContent).startsWith(needle)
      )
      if (matchPos >= 0) this.setActive(matchPos, true)
    } else {
      const opts = Array.from(this.select.options)
      const match = opts.find((opt) => !opt.disabled && normalize(opt.textContent).startsWith(needle))
      if (match && this.select.selectedIndex !== match.index) {
        this.select.selectedIndex = match.index
        this.sync()
        this.select.dispatchEvent(new Event("change", { bubbles: true }))
      }
    }
  }

  bindGlobalListeners() {
    this.onDocPointerDown = (e) => {
      if (this.wrapper.contains(e.target) || this.menu.contains(e.target)) return
      this.close()
    }
    this.onViewportChange = (e) => {
      if (e?.type === "scroll" && this.menu.contains(e.target)) return
      this.positionMenu()
    }

    document.addEventListener("pointerdown", this.onDocPointerDown, true)
    window.addEventListener("resize", this.onViewportChange)
    window.addEventListener("scroll", this.onViewportChange, true)
  }

  unbindGlobalListeners() {
    if (this.onDocPointerDown) {
      document.removeEventListener("pointerdown", this.onDocPointerDown, true)
    }
    if (this.onViewportChange) {
      window.removeEventListener("resize", this.onViewportChange)
      window.removeEventListener("scroll", this.onViewportChange, true)
    }
  }
}

export function syncStyledSelect(select) {
  StyledSelect.instances.get(select)?.sync()
}

export function installStyledSelects() {
  if (window.__rhStyledSelectsInstalled) return
  window.__rhStyledSelectsInstalled = true

  const mount = () => StyledSelect.mountAll(document)

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", mount)
  } else {
    mount()
  }

  document.addEventListener("turbo:load", mount)
  document.addEventListener("turbo:frame-load", (e) => StyledSelect.mountAll(e.target))
  document.addEventListener("turbo:render", mount)
  document.addEventListener("turbo:before-cache", () => StyledSelect.prepareForCache())

  const docObserver = new MutationObserver((mutations) => {
    for (const m of mutations) {
      m.addedNodes.forEach((node) => {
        if (node.nodeType !== Node.ELEMENT_NODE) return
        if (node.matches?.("select.rh-select:not(.rh-select-native)")) {
          StyledSelect.mountAll(node.parentNode || document)
        } else if (node.querySelector?.("select.rh-select:not(.rh-select-native)")) {
          StyledSelect.mountAll(node)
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
