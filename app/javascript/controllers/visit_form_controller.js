import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["search", "customerId", "results", "address", "date", "target", "targetHint", "timeLabel", "mode", "duplicate", "duplicateLink", "additional", "productRows", "productDetails", "planned20", "planned12", "submit"]
  static values = { url: String, preferredTarget: String, manualTarget: Boolean }

  connect() {
    this.modeChanged()
    this.productDetailsChanged()
    this.manualTarget = this.manualTargetValue
    this.currentCustomerId = ""
    if (this.hasSearchTarget && !this.customerIdTarget.value) this.searchTarget.focus()
    if (this.hasSearchTarget && this.customerIdTarget.value) this.refresh()
    if (this.hasProductRowsTarget) this.refreshProductPrices()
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
    this.refreshProductPrices()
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
    this.refreshProductPrices()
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
      const previous = this.targetTarget.value
      const manuallyChosen = this.manualTarget
      this.targetTarget.replaceChildren(new Option("Dejar sin asignar", ""), ...data.targets.map(([name, value]) => new Option(name, value)))
      if (manuallyChosen && data.targets.some(([, value]) => value === previous)) this.targetTarget.value = previous
      else if (manuallyChosen && previous === "") this.targetTarget.value = ""
      else { this.targetTarget.value = data.target || ""; this.manualTarget = false }
      this.targetHintTarget.textContent = manuallyChosen && previous && previous !== this.targetTarget.value ? "La elección anterior ya no está disponible." : (data.usual_target === this.targetTarget.value && data.usual_target ? "Habitual" : "")
      this.timeLabelTarget.textContent = data.time_label
      if (this.currentCustomerId !== String(data.customer.id)) {
        if (this.hasPlanned20Target && (this.resetPlan || !this.productDetailsTarget.open || !this.planned20Target.value)) this.planned20Target.value = data.customer.usual_20l
        if (this.hasPlanned12Target && (this.resetPlan || !this.productDetailsTarget.open || !this.planned12Target.value)) this.planned12Target.value = data.customer.usual_12l
        this.currentCustomerId = String(data.customer.id)
        this.resetPlan = false
      }
      this.duplicateTarget.classList.toggle("hidden", !data.existing_url)
      this.duplicateLinkTarget.href = data.existing_url || "#"
      if (!data.existing_url) this.additionalTarget.checked = false
      this.refreshProductPrices()
    } catch (error) {
      if (error.name !== "AbortError") this.targetHintTarget.textContent = "No se pudieron actualizar las sugerencias."
    }
  }

  modeChanged() {
    if (!this.hasModeTarget) return
    this.element.querySelectorAll("[data-time-mode]").forEach((section) => {
      const enabled = section.dataset.timeMode === this.modeTarget.value
      section.hidden = !enabled
      section.querySelectorAll("input").forEach((input) => { input.disabled = !enabled })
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
    this.loadProductPrice(event.target)
  }

  refreshProductPrices() {
    if (!this.hasProductRowsTarget) return
    this.productRowsTarget.querySelectorAll("[data-product-row] select").forEach((select) => this.loadProductPrice(select))
  }

  async loadProductPrice(select) {
    const priceLabel = select.closest("[data-product-row]").querySelector("[data-product-price]")
    priceLabel.classList.add("hidden")
    priceLabel.textContent = ""
    const customerId = this.customerIdTarget.value
    const productId = select.value
    if (!customerId || !productId) return

    try {
      const url = new URL(this.urlValue, location.origin)
      url.searchParams.set("customer_id", customerId)
      url.searchParams.set("product_id", productId)
      const response = await fetch(url, { headers: { Accept: "application/json" } })
      if (!response.ok) return
      const data = await response.json()
      if (this.customerIdTarget.value !== customerId || select.value !== productId || !select.isConnected) return
      priceLabel.textContent = data.price ? `Precio: ${data.price}` : "Sin precio configurado"
      priceLabel.classList.remove("hidden")
    } catch (_) {
      // La consulta de precio no impide cargar la visita.
    }
  }

  addProduct() {
    const rows = this.productRowsTarget.querySelectorAll("[data-product-row]")
    if (rows.length >= 10) return
    const row = rows[0].cloneNode(true)
    row.querySelector("select").value = ""
    const quantity = row.querySelector("input[type=number]")
    quantity.value = ""
    quantity.disabled = true
    const priceLabel = row.querySelector("[data-product-price]")
    priceLabel.textContent = ""
    priceLabel.classList.add("hidden")
    this.productRowsTarget.append(row)
    row.querySelector("select").focus()
  }

  removeProduct(event) {
    const row = event.target.closest("[data-product-row]")
    if (this.productRowsTarget.querySelectorAll("[data-product-row]").length > 1) row.remove()
    else {
      row.querySelector("select").value = ""
      const quantity = row.querySelector("input[type=number]")
      quantity.value = ""
      quantity.disabled = true
      const priceLabel = row.querySelector("[data-product-price]")
      priceLabel.textContent = ""
      priceLabel.classList.add("hidden")
    }
  }
}
