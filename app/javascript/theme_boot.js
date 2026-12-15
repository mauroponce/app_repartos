/* Runs synchronously in <head> so every layout, including the offline shell, paints in the chosen mode. */
(() => {
  if (window.RutaHoyTheme) return

  const key = "rutahoy:theme:v1"
  const valid = value => value === "light" || value === "dark"
  let current = document.documentElement.dataset.defaultTheme === "light" ? "light" : "dark"
  try {
    const saved = localStorage.getItem(key)
    if (valid(saved)) current = saved
  } catch (_) { /* Storage may be unavailable; the in-memory choice still works. */ }

  const updateControls = () => {
    document.querySelectorAll("[data-theme-choice]").forEach(button => {
      button.setAttribute("aria-pressed", String(button.dataset.themeChoice === current))
    })
    document.querySelectorAll("[data-theme-toggle-label]").forEach(label => {
      label.textContent = current === "dark" ? "Modo claro" : "Modo oscuro"
    })
  }

  const apply = (value, persist = false) => {
    current = valid(value) ? value : "dark"
    document.documentElement.dataset.theme = current
    document.documentElement.style.colorScheme = current
    document.querySelectorAll('meta[name="theme-color"]').forEach(meta => {
      meta.content = current === "dark" ? "#12151C" : "#FFFFFF"
    })
    document.querySelectorAll('meta[name="color-scheme"]').forEach(meta => { meta.content = current })
    updateControls()
    if (persist) {
      try { localStorage.setItem(key, current) } catch (_) { /* Keep the in-memory preference. */ }
    }
    document.dispatchEvent(new CustomEvent("rutahoy:theme-changed", { detail: { theme: current } }))
  }

  window.RutaHoyTheme = { get value() { return current }, set: value => apply(value, true) }
  apply(current)

  document.addEventListener("click", event => {
    if (event.target.closest("[data-theme-toggle]")) {
      apply(current === "dark" ? "light" : "dark", true)
      return
    }
    const button = event.target.closest("[data-theme-choice]")
    if (button && valid(button.dataset.themeChoice)) apply(button.dataset.themeChoice, true)
  })
  window.addEventListener("storage", event => {
    if (event.key === key) apply(event.newValue)
  })
  document.addEventListener("turbo:load", updateControls)
  document.addEventListener("turbo:frame-load", updateControls)
  document.addEventListener("turbo:render", updateControls)
  document.addEventListener("turbo:before-stream-render", () => queueMicrotask(updateControls))
  window.addEventListener("pageshow", () => apply(current))
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", updateControls, { once: true })
  else updateControls()
})()
