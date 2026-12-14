import { test, expect } from "./playwright_test.js"
import { fixture, login } from "./planning_test_helpers.js"

test("la sidebar compartida conserva sus medidas, enlaces y variantes en los límites", async ({ page }) => {
  test.setTimeout(180000)
  const data = fixture("visual_weekly")
  try {
    await login(page, data.email, data.password)
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    const destinations = [
      ["/admin/planificar-rutas", "Planificar rutas"],
      ["/admin/operaciones", "Seguimiento"],
      ["/admin/clientes", "Clientes"],
      ["/admin/productos", "Productos"],
      ["/admin/repartidores", "Repartidores"],
      ["/admin/configuracion-empresa/edit", "Configuración"]
    ]
    await page.setViewportSize({ width: 1440, height: 900 })
    for (const [path, title] of destinations) {
      await page.goto(path)
      const measures = await page.locator("#sidebar").evaluate(side => {
        const links = [...side.querySelectorAll(".side-nav>.navitem")]
        return { width: side.getBoundingClientRect().width, y: links.map(link => link.getBoundingClientRect().y), iconWidths: links.map(link => link.querySelector("svg").getBoundingClientRect().width), brand: side.querySelector(".brand-logo-symbol").getBoundingClientRect().width }
      })
      expect(measures.width).toBe(194)
      expect(measures.y.slice(0, 2)).toEqual([76, 126])
      expect(measures.iconWidths).toEqual(Array(6).fill(19))
      expect(measures.brand).toBe(29)
      await expect(page.locator("#sidebar .side-nav [aria-current=page]")).toHaveText(title)
      await expect(page.locator("#sidebar .side-nav>.navitem")).toHaveCount(6)
    }
    await expect.poll(() => page.locator(".shell").evaluate(shell => !!window.Stimulus?.getControllerForElementAndIdentifier(shell, "shell"))).toBe(true)
    await page.locator("#sidebar .collapse").click()
    await expect.poll(() => page.locator("#sidebar").evaluate(side => side.getBoundingClientRect().width)).toBe(74)
    await expect(page.locator("#sidebar .side-nav .nav-text").first()).toBeHidden()
    await expect(page.locator("#sidebar .collapse use")).toHaveAttribute("href", "#ic-PanelLeftOpen")
    await page.goto("/admin/clientes")
    await expect(page.locator("#sidebar .collapse use")).toHaveAttribute("href", "#ic-PanelLeftOpen")
    await expect(page.getByRole("button", { name: "Expandir menú" })).toHaveAttribute("aria-expanded", "false")
    await page.locator("#sidebar .collapse").click()
    await expect.poll(() => page.locator("#sidebar").evaluate(side => side.getBoundingClientRect().width)).toBe(194)
    await expect(page.locator("#sidebar .collapse use")).toHaveAttribute("href", "#ic-PanelLeftClose")

    for (const [width, expected] of [[1200, 72], [1201, 194], [1210, 194], [1211, 194]]) {
      await page.setViewportSize({ width, height: 900 })
      await expect.poll(() => page.locator("#sidebar").evaluate(side => side.getBoundingClientRect().width)).toBe(expected)
      if (width > 1200) await expect(page.locator("#sidebar .side-nav .nav-text").first()).toBeVisible()
      else await expect(page.locator("#sidebar .side-nav .nav-text").first()).toBeHidden()
    }
    await page.setViewportSize({ width: 390, height: 844 })
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await expect(page.locator(".workspace-mobile-nav svg")).toHaveCount(2)
    await page.locator(".shell-mobile-menu").click()
    await expect(page.locator("#sidebar .side-nav [aria-current=page]")).toBeVisible()
    await page.getByRole("link", { name: "Seguimiento", exact: true }).first().click()
    await expect(page.locator("#sidebar .side-nav [aria-current=page]")).toHaveText("Seguimiento")
  } finally { fixture("cleanup", data.company_id) }
})

test("el mapa Leaflet real permite elegir una zona y conserva la lista al cancelar", async ({ page }) => {
  test.setTimeout(120000)
  const data = fixture("visual_weekly")
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, data.email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await expect(page.locator(".leaflet-tile-loaded").first()).toBeVisible({ timeout: 30000 })
    await expect(page.locator(".realPin")).toHaveCount(13)
    const map = page.locator(".planning-map")
    const mapId = await map.evaluate(element => element._leaflet_id)
    await page.locator(".planning-map-area").click()
    await expect(map).toHaveClass(/planning-map-cross/)
    await map.click({ position: { x: 55, y: 90 } })
    await page.keyboard.press("Escape")
    await expect(map).not.toHaveClass(/planning-map-cross/)
    await page.locator(".planning-map-area").click()
    const box = await map.boundingBox()
    await map.click({ position: { x: 55, y: 90 } })
    await map.click({ position: { x: box.width - 55, y: box.height - 90 } })
    await expect.poll(() => page.locator(".planning-available-order input:checked").count()).toBeGreaterThan(0)
    expect(await map.evaluate(element => element._leaflet_id)).toBe(mapId)
  } finally { fixture("cleanup", data.company_id) }
})
