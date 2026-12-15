import { test, expect } from "./playwright_test.js"
import { fixture, login, chooseOrders } from "./planning_test_helpers.js"
import { mkdirSync } from "node:fs"

const captures = "tmp/revision-7404b8f"
mkdirSync(captures, { recursive: true })

test.use({ locale: "es-AR", timezoneId: "America/Argentina/Buenos_Aires", deviceScaleFactor: 1 })

test("omitir y recuperar una obligación semanal desde Planificar", async ({ page }) => {
  test.setTimeout(150000)
  const data = fixture("visual_weekly")
  try {
    await login(page, data.email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await page.locator(".planning-available-order input").first().check()
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await page.locator("#planning-driver").selectOption({ label: "Camila Acosta · Franco" })
    await page.getByRole("button", { name: "Guardar borrador", exact: true }).click()
    await expect(page.locator(".planning-notice")).toContainText("Borrador guardado", { timeout: 30000 })
    await page.locator('[data-action="daily-planning#openStopMenu"]').first().click()
    await page.getByRole("button", { name: /Omitir visita este día/ }).click()
    await expect(page.locator(".planning-notice")).toContainText("Obligación omitida", { timeout: 30000 })
    await page.getByRole("button", { name: /Rutas del día/ }).first().click()
    await expect(page.getByRole("button", { name: "Recuperar" })).toBeVisible()
    await page.getByRole("button", { name: "Recuperar" }).click()
    await expect(page.locator(".planning-notice")).toContainText("Obligación recuperada", { timeout: 30000 })
    await expect(page.getByRole("button", { name: "Recuperar" })).toHaveCount(0)
  } finally { fixture("cleanup", data.company_id) }
})

test("omitir la última parada guardada conserva la preparación puntual sin mostrar un conflicto falso", async ({ page }) => {
  test.setTimeout(150000)
  const data = fixture("weekly_omit_choice")
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, data.email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&run_id=${data.run_id}`)
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await chooseOrders(page, [String(data.second_id)])
    await expect(page.locator(".planning-stop")).toHaveCount(2)
    await page.locator('[name="planning-frequency"][value="weekly"]').check()
    await page.locator('[name="planning-frequency"][value="once"]').check()
    await page.locator(".planning-stop").filter({ hasText: "Visita A guardada" }).locator('[data-action="daily-planning#openStopMenu"]').click()
    await page.getByRole("button", { name: /Omitir visita este día/ }).click()
    await expect(page.locator(".planning-notice")).toContainText("se cerró", { timeout: 30000 })
    await expect(page.locator(".planning-conflict")).toBeHidden()
    await expect(page.locator('[name="planning-frequency"][value="once"]')).toBeChecked()
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await expect(page.locator(".planning-stop")).toContainText("Visita B libre")
    await expect(page).not.toHaveURL(/run_id=/)
    await expect(page.locator("#planning-driver")).toHaveValue(String(data.driver_id))
    await page.screenshot({ path: `${captures}/omision-escritorio.png` })
    await page.setViewportSize({ width: 390, height: 844 })
    await expect(page.locator(".side")).not.toBeInViewport()
    await page.screenshot({ path: `${captures}/omision-movil.png`, animations: "disabled" })
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
    await page.setViewportSize({ width: 1440, height: 900 })
    await page.reload()
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await expect(page.locator(".planning-stop")).toContainText("Visita B libre")
    await expect(page.locator('[name="planning-frequency"][value="once"]')).toBeChecked()
    await expect(page.locator("#planning-driver")).toHaveValue(String(data.driver_id))
    await expect(page.locator(".planning-conflict")).toBeHidden()
    const request = page.waitForRequest(row => row.url().includes("/preparacion") && row.method() === "POST")
    await page.getByRole("button", { name: "Guardar borrador", exact: true }).click()
    const saved = await request
    expect(saved.postDataJSON().repeat_weekly).toBe(false)
    await expect(page.locator(".planning-notice")).toContainText("Borrador guardado", { timeout: 30000 })
    const persisted = fixture("weekly_omit_choice_inspect", data.company_id)
    expect(persisted.templates).toBe(0)
    expect(persisted.exceptions).toBe(1)
    expect(persisted.runs.find(row => row.id === data.run_id).status).toBe("cancelled")
    const next = persisted.runs.find(row => row.status === "draft")
    expect(next.weekly).toBe(false)
    expect(next.order_ids).toEqual([data.second_id])
    expect(next.departure).toBe("08:30")
    expect(next.origin).toBe("open")
  } finally { fixture("cleanup", data.company_id) }
})

test("omitir una visita libre no guarda una ruta", async ({ page }) => {
  const data = fixture("weekly_omit_free")
  try {
    await login(page, data.email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    let preparations = 0
    page.on("request", request => { if (request.url().includes("/preparacion") && request.method() === "POST") preparations++ })
    await page.locator('[data-action="daily-planning#openStopMenu"]').click()
    await page.getByRole("button", { name: /Omitir visita este día/ }).click()
    await expect(page.locator(".planning-notice")).toContainText("Obligación omitida")
    await expect(page.locator(".planning-stop")).toHaveCount(0)
    expect(preparations).toBe(0)
    expect(fixture("weekly_omit_free_inspect", data.company_id).run_id).toBeNull()
  } finally { fixture("cleanup", data.company_id) }
})

test("Primeros pasos abre desde Clientes y vuelve a una preparación en curso", async ({ page }) => {
  test.setTimeout(100000)
  const data = fixture("visual_weekly")
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, data.email, data.password)
    await page.goto("/admin/clientes")
    await page.goto("/admin/planificar-rutas#first-steps")
    await expect(page.locator("#first-steps")).toBeVisible()
    await page.getByRole("button", { name: "Volver a la preparación" }).last().click()
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await page.locator(".planning-available-order input").first().check()
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await page.evaluate(() => { location.hash = "first-steps" })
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
    await page.goto("/admin/planificar-rutas#first-steps")
    await expect(page.locator("#first-steps")).toBeVisible()
    await expect(page.locator("#first-steps")).toContainText("Cargá un repartidor y los clientes")
    await page.getByRole("button", { name: "Volver a la preparación" }).last().click()
    await expect(page.locator("#first-steps")).toBeHidden()
  } finally { fixture("cleanup", data.company_id) }
})
