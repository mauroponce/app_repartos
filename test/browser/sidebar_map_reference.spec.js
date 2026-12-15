import { test, expect } from "./playwright_test.js"
import { fixture, login } from "./planning_test_helpers.js"

test("la sidebar compartida conserva sus medidas, enlaces y variantes en los límites", async ({ page }) => {
  test.setTimeout(180000)
  const data = fixture("visual_weekly")
  try {
    await login(page, data.email, data.password)
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await page.setViewportSize({ width: 1440, height: 900 })
    for (const [path, title] of [["/admin/planificar-rutas", "Planificar rutas"], ["/admin/operaciones", "Seguimiento"], ["/admin/clientes", "Clientes"], ["/admin/productos", "Productos"], ["/admin/repartidores", "Conductores"], ["/admin/configuracion-empresa/edit", "Configuración"]]) {
      await page.goto(path)
      await expect.poll(() => page.locator("#side").evaluate(side => side.getBoundingClientRect().width)).toBe(194)
      await expect(page.locator("#side").getByRole("link", { name: title, exact: true })).toHaveAttribute("aria-current", "page")
      await expect(page.locator("#side .brand-logo-symbol")).toBeVisible()
    }
    await page.locator("#side .collapse").click()
    await expect.poll(() => page.locator("#side").evaluate(side => side.getBoundingClientRect().width)).toBe(74)
    await expect(page.getByRole("button", { name: "Expandir menú" })).toBeVisible()
    await page.locator("#side .collapse").click()
    for (const [width, expected] of [[1200, 72], [1201, 194], [1210, 194]]) {
      await page.setViewportSize({ width, height: 900 })
      await expect.poll(() => page.locator("#side").evaluate(side => side.getBoundingClientRect().width)).toBe(expected)
    }
    await page.setViewportSize({ width: 390, height: 844 })
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await expect(page.locator("#side")).toBeHidden()
    await page.getByRole("button", { name: "Menú" }).click()
    await expect(page.locator("#modal")).toBeVisible()
    await expect(page.locator("#modal").getByRole("link", { name: "Seguimiento" })).toBeVisible()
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
