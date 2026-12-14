import { test, expect } from "./playwright_test.js"
import { fixture, login } from "./planning_test_helpers.js"

test.use({ locale: "es-AR", timezoneId: "America/Argentina/Buenos_Aires", deviceScaleFactor: 1 })

test("omitir y recuperar una obligación semanal desde Planificar", async ({ page }) => {
  test.setTimeout(150000)
  const data = fixture("visual_weekly")
  try {
    await login(page, data.email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await page.locator(".planning-available-order input").first().check()
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await page.locator("#planning-driver").selectOption({ label: "Camila Acosta" })
    await page.getByRole("button", { name: "Guardar borrador", exact: true }).click()
    await expect(page.locator(".planning-notice")).toContainText("Borrador guardado", { timeout: 30000 })
    await page.locator(".planning-stop-menu summary").first().click()
    await page.getByRole("button", { name: /Omitir solo este/ }).click()
    await expect(page.locator(".planning-notice")).toContainText("Obligación omitida", { timeout: 30000 })
    await page.getByRole("button", { name: /Rutas del día/ }).first().click()
    await expect(page.getByRole("button", { name: "Recuperar" })).toBeVisible()
    await page.getByRole("button", { name: "Recuperar" }).click()
    await expect(page.locator(".planning-notice")).toContainText("Obligación recuperada", { timeout: 30000 })
    await expect(page.getByRole("button", { name: "Recuperar" })).toHaveCount(0)
  } finally { fixture("cleanup", data.company_id) }
})

test("Primeros pasos abre desde Clientes y vuelve a una preparación en curso", async ({ page }) => {
  test.setTimeout(100000)
  const data = fixture("visual_weekly")
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, data.email, data.password)
    await page.goto("/admin/clientes")
    await page.locator('.sidebar a[title="Primeros pasos"]').click()
    await expect(page.locator("#first-steps")).toBeVisible()
    await page.getByRole("button", { name: "Volver a la preparación" }).last().click()
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await page.locator(".planning-available-order input").first().check()
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await page.locator('.sidebar a[title="Primeros pasos"]').click()
    await expect(page.locator("#first-steps")).toBeVisible()
    await page.getByRole("button", { name: "Volver a la preparación" }).last().click()
    await expect(page.locator(".planning-stop")).toHaveCount(1)
  } finally { fixture("cleanup", data.company_id) }
})

test("Primeros pasos funciona en una cuenta vacía", async ({ page }) => {
  const data = fixture("visual_empty")
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, data.email, data.password)
    await page.goto("/admin/clientes")
    await page.locator('.sidebar a[title="Primeros pasos"]').click()
    await expect(page.locator("#first-steps")).toBeVisible()
    await expect(page.locator("#first-steps")).toContainText("Cargá un repartidor y los clientes")
    await page.getByRole("button", { name: "Volver a la preparación" }).last().click()
    await expect(page.locator("#first-steps")).toBeHidden()
  } finally { fixture("cleanup", data.company_id) }
})
