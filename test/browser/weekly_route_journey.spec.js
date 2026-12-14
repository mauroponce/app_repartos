import { test, expect } from "./playwright_test.js"
import { fixture, login } from "./planning_test_helpers.js"

test.use({ locale: "es-AR", timezoneId: "America/Argentina/Buenos_Aires", deviceScaleFactor: 1 })

test("una ruta semanal genera el lunes siguiente y exige confirmar la publicación de la hoja revisada", async ({ page, browser }) => {
  test.setTimeout(180000)
  const data = fixture("visual_weekly")
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, data.email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await expect(page.locator(".planning-available-order")).toHaveCount(12)
    await page.locator('[data-action="daily-planning#selectVisible"]').click()
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await page.locator("#planning-driver").selectOption({ label: "Camila Acosta" })
    await expect(page.locator('[name="planning-frequency"]:checked')).toHaveValue("weekly")
    await page.getByRole("button", { name: "Guardar borrador", exact: true }).click()
    await expect(page.locator(".planning-notice")).toContainText("Borrador guardado", { timeout: 30000 })
    const monday = fixture("visual_weekly_inspect", data.company_id).runs.find(run => run.date === "2026-12-14")
    expect(monday.status).toBe("draft")
    expect(monday.order_ids).toHaveLength(12)

    const otherContext = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: "es-AR", timezoneId: "America/Argentina/Buenos_Aires" })
    try {
      const other = await otherContext.newPage()
      await login(other, data.email, data.password)
      await other.goto("/admin/planificar-rutas?date=2026-12-21")
      await expect(other.locator(".planning-stop")).toHaveCount(12, { timeout: 30000 })
      await expect(other.locator(".planning-day-summary")).toContainText("1 borrador")
    } finally { await otherContext.close() }
    const following = fixture("visual_weekly_inspect", data.company_id).runs.find(run => run.date === "2026-12-21")
    expect(following.id).not.toBe(monday.id)
    expect(following.status).toBe("draft")
    expect(following.order_ids).toHaveLength(12)
    expect(following.order_ids).not.toEqual(monday.order_ids)

    await page.goto(`/admin/planificar-rutas?date=2026-12-14&run_id=${monday.id}`)
    await page.getByRole("button", { name: "Revisar orden manual" }).click()
    await expect(page.locator(".planning-review")).toBeVisible({ timeout: 30000 })
    await page.getByRole("button", { name: "Publicar ruta", exact: true }).click()
    await expect(page.locator(".planning-publish-dialog")).toBeVisible()
    await expect(page.locator(".planning-publish-dialog")).toContainText("Camila Acosta")
    expect(fixture("visual_weekly_inspect", data.company_id).runs.find(run => run.id === monday.id).status).toBe("draft")
    await page.getByRole("button", { name: "Volver", exact: true }).click()
    expect(fixture("visual_weekly_inspect", data.company_id).runs.find(run => run.id === monday.id).status).toBe("draft")
    await page.getByRole("button", { name: "Publicar ruta", exact: true }).click()
    await page.getByRole("button", { name: "Confirmar publicación" }).click()
    await expect(page.locator(".planning-published")).toBeVisible({ timeout: 30000 })
    expect(fixture("visual_weekly_inspect", data.company_id).runs.find(run => run.id === monday.id).status).toBe("assigned")
    expect(fixture("visual_weekly_inspect", data.company_id).runs.find(run => run.id === following.id).status).toBe("draft")

    await page.locator(".planning-published a", { hasText: "Ver seguimiento" }).click()
    await expect(page.locator(`.operations-run[data-run-id="${monday.id}"]`)).toHaveCount(1)
    await expect(page.locator(".ops-detail-stops li[data-stop-id]")).toHaveCount(12)
    await expect(page.locator(`a.ops-print-link[href="/admin/repartos/${monday.id}/imprimir"]`)).toBeVisible()
    await page.goto(`/admin/repartos/${monday.id}/imprimir`)
    await expect(page.locator(".sheet-stop[data-stop-id]")).toHaveCount(12)
    expect(await page.locator(".sheet-stop[data-stop-id]").evaluateAll(rows => rows.map(row => Number(row.dataset.stopId)))).toEqual(monday.visit_ids)
  } finally { fixture("cleanup", data.company_id) }
})
