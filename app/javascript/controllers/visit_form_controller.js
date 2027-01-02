import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["search", "customerId", "results", "address", "date", "target", "targetHint", "mode", "duplicate", "duplicateLink", "additional", "productRows", "productTemplate", "productDetails", "planned20", "planned12", "submit"]
  static values = { url: String, preferredTarget: String, manualTarget: Boolean }

  connect() {
    this.modeChanged()
    this.productDetailsChanged()
    this.manualTarget = this.manualTargetValue
    this.currentCustomerId = ""
    this.currentTimeDefaultsKey = this.hasCustomerIdTarget && this.hasDateTarget && this.customerIdTarget.value && this.dateTarget.value
      ? `${this.customerIdTarget.value}:${this.dateTarget.value}` : ""
    if (this.hasProductRowsTarget) this.updateProductOptions()
    if (this.hasSearchTarget && !this.customerIdTarget.value) {
      requestAnimationFrame(() => {
        if (this.searchTarget.isConnected) this.searchTarget.focus()
      })
    }
    if (this.hasSearchTarget && this.customerIdTarget.value) this.refresh()
    this.outsideClick = (event) => { if (this.hasSearchTarget && !this.searchTarget.contains(event.target) && !this.resultsTarget.contains(event.target)) this.closeResults() }
    if (this.hasSearchTarget) document.addEventListener("click", this.outsideClick)
    this.submitHandler = (event) => {
      if (!this.hasSearchTarget) return
      if (!this.customerIdTarget.value) {
        event.preventDefault()
        this.searchTarget.setCustomValidity("Elegí un cliente de la lista.")
        this.searchTarget.reportValidity()
        this.searchTarget.focus()
      } else if (this.hasDuplicateTarget && !this.duplicateTarget.classList.contains("hidden") && !this.additionalTarget.checked) {
        event.preventDefault()
        this.duplicateTarget.scrollIntoView({ block: "nearest" })
      } else if (this.hasSubmitTarget) {
        this.submitTarget.disabled = true
      }
    }
    this.element.addEventListener("submit", this.submitHandler)
  }

  disconnect() {
    clearTimeout(this.timer)
    this.request?.abort()
    this.detailRequest?.abort()
    if (this.hasSearchTarget) document.removeEventListener("click", this.outsideClick)
    this.element.removeEventListener("submit", this.submitHandler)
  }

  search() {
    this.customerIdTarget.value = ""
    this.searchTarget.setCustomValidity("")
    this.addressTarget.textContent = ""
    this.closeResults()
    clearTimeout(this.timer)
    this.request?.abort()
    const query = this.searchTarget.value.trim()
    if (query.length >= 2) this.timer = setTimeout(() => this.loadResults(query), 220)
  }

  async loadResults(query) {
    this.request = new AbortController()
    try {
      const url = new URL(this.urlValue, location.origin)
      url.searchParams.set("q", query)
      const response = await fetch(url, { signal: this.request.signal, headers: { Accept: "application/json" } })
      if (!response.ok || this.searchTarget.value.trim() !== query) return
      const customers = await response.json()
      this.resultsTarget.replaceChildren()
      customers.forEach((customer) => {
        const option = document.createElement("button")
        option.type = "button"
        option.className = "block w-full px-3 py-2 text-left hover:bg-black/5 dark:hover:bg-white/5"
        option.setAttribute("role", "option")
        const name = document.createElement("strong")
        name.className = "block text-[13px]"
        name.textContent = customer.name
        const address = document.createElement("span")
        address.className = "block text-[12px]"
        address.style.color = "var(--muted)"
        address.textContent = customer.address
        option.append(name, address)
        option.addEventListener("click", () => this.selectCustomer(customer))
        option.addEventListener("keydown", (event) => {
          if (event.key === "Escape") { this.closeResults(); this.searchTarget.focus() }
          if (event.key === "ArrowDown" || event.key === "ArrowUp") {
            event.preventDefault()
            const options = [...this.resultsTarget.querySelectorAll("button")]
            const next = options.indexOf(option) + (event.key === "ArrowDown" ? 1 : -1)
            if (options[next]) options[next].focus()
            else this.searchTarget.focus()
          }
        })
        this.resultsTarget.append(option)
      })
      if (!customers.length) this.resultsTarget.textContent = "Sin coincidencias"
      this.resultsTarget.classList.remove("hidden")
      this.searchTarget.setAttribute("aria-expanded", "true")
    } catch (error) {
      if (error.name !== "AbortError") this.closeResults()
    }
  }

  searchKeydown(event) {
    if (event.key === "Escape") this.closeResults()
    if (event.key === "ArrowDown" && !this.resultsTarget.classList.contains("hidden")) {
      event.preventDefault()
      this.resultsTarget.querySelector("button")?.focus()
    }
  }

  closeResults() {
    if (!this.hasResultsTarget) return
    this.resultsTarget.classList.add("hidden")
    this.searchTarget.setAttribute("aria-expanded", "false")
  }

  selectCustomer(customer) {
    this.customerIdTarget.value = customer.id
    this.searchTarget.value = customer.name
    this.searchTarget.setCustomValidity("")
    this.addressTarget.textContent = customer.address
    this.closeResults()
    this.manualTarget = false
    this.resetPlan = true
    this.refresh()
  }

  targetChanged() { this.manualTarget = true }

  async refresh() {
    if (!this.hasCustomerIdTarget || !this.customerIdTarget.value || !this.dateTarget.value) return
    this.detailRequest?.abort()
    this.detailRequest = new AbortController()
    try {
      const url = new URL(this.urlValue, location.origin)
      url.searchParams.set("customer_id", this.customerIdTarget.value)
      url.searchParams.set("date", this.dateTarget.value)
      if (this.hasPreferredTargetValue) url.searchParams.set("preferred_target", this.preferredTargetValue)
      const response = await fetch(url, { signal: this.detailRequest.signal, headers: { Accept: "application/json" } })
      if (!response.ok) return
      const data = await response.json()
      const timeDefaultsKey = `${data.customer.id}:${this.dateTarget.value}`
      if (this.currentTimeDefaultsKey !== timeDefaultsKey) {
        const legacyWindow = this.modeTarget.querySelector('option[value="window"]')
        if (data.time_mode === "window" && !legacyWindow) this.modeTarget.add(new Option("Entre dos horarios (existente)", "window"))
        if (data.time_mode !== "window" && legacyWindow) legacyWindow.remove()
        this.modeTarget.value = data.time_mode
        this.modeTarget.dispatchEvent(new Event("change", { bubbles: true }))
        const preferredSelect = this.element.querySelector('[data-time-mode="preferred"] select')
        const preferredTime = data.time_values.preferred_time || "10:30"
        if (preferredTime && ![...preferredSelect.options].some((option) => option.value === preferredTime)) preferredSelect.add(new Option(preferredTime, preferredTime))
        preferredSelect.value = preferredTime
        preferredSelect.dispatchEvent(new Event("change", { bubbles: true }))
        const windowInputs = this.element.querySelectorAll('[data-time-mode="window"] input')
        windowInputs[0].value = data.time_values.window_start || ""
        windowInputs[1].value = data.time_values.window_end || ""
        this.currentTimeDefaultsKey = timeDefaultsKey
        this.modeChanged()
      }
      const previous = this.targetTarget.value
      const manuallyChosen = this.manualTarget
      this.targetTarget.replaceChildren(new Option("Dejar sin asignar", ""), ...data.targets.map(([name, value]) => new Option(name, value)))
      if (manuallyChosen && data.targets.some(([, value]) => value === previous)) this.targetTarget.value = previous
      else if (manuallyChosen && previous === "") this.targetTarget.value = ""
      else { this.targetTarget.value = data.target || ""; this.manualTarget = false }
      this.targetHintTarget.textContent = manuallyChosen && previous && previous !== this.targetTarget.value ? "La elección anterior ya no está disponible." : ""
      if (this.currentCustomerId !== String(data.customer.id)) {
        if (this.hasPlanned20Target && (this.resetPlan || !this.productDetailsTarget.open || !this.planned20Target.value)) this.planned20Target.value = data.customer.usual_20l
        if (this.hasPlanned12Target && (this.resetPlan || !this.productDetailsTarget.open || !this.planned12Target.value)) this.planned12Target.value = data.customer.usual_12l
        this.currentCustomerId = String(data.customer.id)
        this.resetPlan = false
      }
      this.duplicateTarget.classList.toggle("hidden", !data.existing_url)
      this.duplicateLinkTarget.href = data.existing_url || "#"
      if (!data.existing_url) this.additionalTarget.checked = false
    } catch (error) {
      if (error.name !== "AbortError") this.targetHintTarget.textContent = "No se pudieron actualizar las sugerencias."
    }
  }

  modeChanged() {
    if (!this.hasModeTarget) return
    this.element.querySelectorAll("[data-time-mode]").forEach((section) => {
      const enabled = section.dataset.timeMode === this.modeTarget.value
      section.hidden = !enabled
      section.querySelectorAll("input, select").forEach((input) => { input.disabled = !enabled })
    })
  }

  productDetailsChanged() {
    if (!this.hasSearchTarget || !this.hasProductDetailsTarget) return
    for (const input of [this.hasPlanned20Target && this.planned20Target, this.hasPlanned12Target && this.planned12Target]) {
      if (input) input.disabled = !this.productDetailsTarget.open
    }
    const confirmed = this.productDetailsTarget.querySelector("input[type=checkbox]")
    if (confirmed) confirmed.disabled = !this.productDetailsTarget.open
  }

  productChanged(event) {
    const quantity = event.target.closest("[data-product-row]")?.querySelector("input[type=number]")
    if (!quantity) return
    quantity.disabled = !event.target.value
    quantity.value = event.target.value ? (quantity.value || "1") : ""
    this.updateProductOptions()
  }

  updateProductOptions() {
    if (!this.hasProductRowsTarget) return
    const selects = [...this.productRowsTarget.querySelectorAll("[data-product-row] select")]
    selects.forEach((select) => {
      const selectedElsewhere = new Set(selects.filter((other) => other !== select).map((other) => other.value))
      Array.from(select.options).forEach((option) => {
        if (option.value) option.hidden = selectedElsewhere.has(option.value)
      })
    })
  }

  addProduct() {
    const rows = this.productRowsTarget.querySelectorAll("[data-product-row]")
    if (rows.length >= 10) return
    const row = this.productTemplateTarget.content.firstElementChild.cloneNode(true)
    this.productRowsTarget.append(row)
    this.updateProductOptions()
    requestAnimationFrame(() => row.querySelector(".rh-cselect-trigger")?.focus())
  }

  removeProduct(event) {
    const row = event.target.closest("[data-product-row]")
    if (this.productRowsTarget.querySelectorAll("[data-product-row]").length > 1) row.remove()
    else {
      row.querySelector("select").value = ""
      const quantity = row.querySelector("input[type=number]")
      quantity.value = ""
      quantity.disabled = true
    }
    this.updateProductOptions()
  }
}
