import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "suggestions"]
  static values = { url: String }

  connect() {
    this.closeOnOutsideClick = (event) => {
      if (!this.element.contains(event.target)) this.hideSuggestions()
    }
    document.addEventListener("click", this.closeOnOutsideClick)
  }

  disconnect() {
    clearTimeout(this.timer)
    this.request?.abort()
    document.removeEventListener("click", this.closeOnOutsideClick)
  }

  search() {
    clearTimeout(this.timer)
    this.request?.abort()
    this.hideSuggestions()

    const query = this.inputTarget.value.trim()
    if (query.length < 3) {
      this.element.requestSubmit()
      return
    }

    this.timer = setTimeout(() => this.load(query), 300)
  }

  updateCount(event) {
    if (event.target.id !== "customers-results") return
    const count = Number(event.target.querySelector("[data-customer-count]")?.dataset.customerCount)
    const label = document.getElementById("customer-results-count")
    if (label && Number.isFinite(count)) label.textContent = `${count} ${count === 1 ? "cliente" : "clientes"}`
  }

  async load(query) {
    this.element.requestSubmit()
    this.request = new AbortController()
    try {
      const url = new URL(this.urlValue, window.location.origin)
      url.searchParams.set("q", query)
      const response = await fetch(url, { signal: this.request.signal, headers: { Accept: "application/json" } })
      if (!response.ok) return
      const customers = await response.json()
      if (this.inputTarget.value.trim() !== query) return
      this.showSuggestions(customers)
    } catch (error) {
      if (error.name !== "AbortError") this.hideSuggestions()
    }
  }

  showSuggestions(customers) {
    this.suggestionsTarget.replaceChildren()
    if (customers.length === 0) return

    customers.forEach((customer) => {
      const option = document.createElement("button")
      option.type = "button"
      option.setAttribute("role", "option")
      option.className = "block w-full px-3 py-2 text-left text-[13px] hover:bg-black/5 dark:hover:bg-white/5"
      const name = document.createElement("strong")
      name.className = "block"
      name.textContent = customer.name
      const address = document.createElement("span")
      address.className = "block text-[12px]"
      address.style.color = "var(--muted)"
      address.textContent = customer.address
      option.append(name, address)
      option.addEventListener("click", () => {
        this.inputTarget.value = customer.name
        this.hideSuggestions()
        this.element.requestSubmit()
      })
      option.addEventListener("keydown", (event) => {
        if (event.key === "Escape") {
          this.hideSuggestions()
          this.inputTarget.focus()
        } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
          event.preventDefault()
          const options = [...this.suggestionsTarget.querySelectorAll("button")]
          const next = options.indexOf(option) + (event.key === "ArrowDown" ? 1 : -1)
          if (options[next]) options[next].focus()
          else this.inputTarget.focus()
        }
      })
      this.suggestionsTarget.append(option)
    })
    this.suggestionsTarget.classList.remove("hidden")
    this.inputTarget.setAttribute("aria-expanded", "true")
  }

  keydown(event) {
    if (event.key === "Escape") this.hideSuggestions()
    if (event.key === "ArrowDown" && !this.suggestionsTarget.classList.contains("hidden")) {
      event.preventDefault()
      this.suggestionsTarget.querySelector("button")?.focus()
    }
  }

  hideSuggestions() {
    this.suggestionsTarget.classList.add("hidden")
    this.inputTarget.setAttribute("aria-expanded", "false")
  }
}
