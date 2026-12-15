import { test, expect } from "./playwright_test.js"
import { fixture, login } from "./planning_test_helpers.js"

test("60 entregas y cinco camionetas mantienen lista, acciones y mapa accesibles", async ({ page }) => {
  test.setTimeout(180000)
  const data = fixture("visual_scale")
  const errors = []
  page.on("pageerror", error => errors.push(error.message))
  try {
    await page.setViewportSize({ width: 1280, height: 650 })
    await login(page, data.email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await expect(page.locator(".planning-available-order")).toHaveCount(60, { timeout: 30000 })
    await expect(page.locator("#planning-driver option").filter({ hasText: /^Repartidor [1-5] · Franco$/ })).toHaveCount(5)
    await page.locator('[data-action="daily-planning#openSettings"]').click()
    await expect(page.locator('[data-daily-planning-target="settingsDialog"] select[name="vehicleId"] option')).toHaveCount(6)
    await page.locator('[data-daily-planning-target="settingsDialog"] [data-action="daily-planning#closeDialog"]').click()
    await expect(page.locator(".realPin")).toHaveCount(61)
    await page.locator('[data-action="daily-planning#selectVisible"]').click()
    await expect(page.locator(".planning-available-order input:checked")).toHaveCount(60)
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await expect(page.locator(".planning-stop")).toHaveCount(60)
    await expect(page.getByRole("button", { name: "Guardar borrador", exact: true })).toBeInViewport()
    await page.setViewportSize({ width: 390, height: 844 })
    await expect(page.getByRole("button", { name: "Guardar borrador", exact: true })).toBeInViewport()
    await page.locator(".v2-planning .listTab button").click()
    await expect(page.locator(".leaflet-container")).toBeVisible()
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
    expect(errors).toEqual([])
  } finally { fixture("cleanup", data.company_id) }
})
