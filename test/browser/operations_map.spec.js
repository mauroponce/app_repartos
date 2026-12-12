import { test, expect } from "@playwright/test"
import { execFileSync } from "node:child_process"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

test("operations map shows two 30-stop routes without GPS and keeps one Leaflet map through updates", async ({ page }) => {
  test.setTimeout(150000)
  const account = fixture("create")
  const operations = fixture("operations", account.company_id)
  const map = fixture("operations_map", account.company_id)
  try {
    const tileRequests = []
    page.on("request", request => {
      if (request.url().startsWith("https://tile.openstreetmap.org/")) tileRequests.push({ url: request.url(), referer: request.headers().referer })
    })
    await page.setViewportSize({ width: 1440, height: 900 })
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(operations.manager_email)
    await page.locator('[name="password"]').fill(account.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL(url => url.pathname === "/admin")
    await page.goto("/admin/operaciones")
    await expect(page.locator(".ops-cluster").first()).toBeVisible({ timeout: 30000 })
    const mapData = await page.evaluate(() => fetch("/admin/operaciones/mapa").then(response => response.json()))
    expect(map.run_ids.map(id => mapData.runs.find(run => run.id === id).stops.length)).toEqual([30, 30])
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    expect(tileRequests.length).toBeGreaterThan(0)
    expect(tileRequests.every(request => request.referer?.startsWith("http://127.0.0.1:3006/"))).toBe(true)
    await expect(page.locator('[data-operations-target="mapStatus"]')).toContainText("0 repartidores")
    await expect(page.locator(`.operations-run[data-run-id="${map.run_ids[0]}"]`)).toContainText("0 de 30 paradas con resultado")
    await page.locator(".operations-filter-tools > summary").click()
    await page.locator('[data-operations-target="zoneFilter"]').selectOption("Claypole")
    await expect(page.locator(`.operations-run[data-run-id="${map.run_ids[0]}"]`)).toBeHidden()
    await expect(page.locator(`.operations-run[data-run-id="${map.run_ids[1]}"]`)).toBeVisible()
    await page.locator('[data-operations-target="zoneFilter"]').selectOption("")
    await page.locator(`.operations-run-select[data-run-id="${map.run_ids[0]}"]`).click()
    await expect(page.locator('[data-operations-target="detail"]')).toContainText("Mapa 1")
    await expect(page.locator(".ops-detail-stops li")).toHaveCount(30)
    await page.getByText("Cambiar repartidor o vehículo", { exact: true }).click()
    await page.locator('[data-operations-edit="vehicle"] select').selectOption(String(operations.vehicle_id))
    await page.locator('[data-operations-edit="vehicle"] textarea').fill("Asignación desde el mapa")
    await page.locator('[data-operations-edit="vehicle"]').getByRole("button", { name: "Confirmar vehículo" }).click()
    await expect(page.locator('[data-operations-target="detail"]')).toContainText("Unidad de prueba")
    await page.evaluate(id => {
      const element = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(element, "operations")
      controller.map.setView(controller.runLayers.get(id).markers[0].getLatLng(), 19)
    }, map.run_ids[0])
    await expect(page.locator('.ops-stop-pin[title^="1. Parada 0-0"]')).toBeVisible()
    await page.locator('.ops-stop-pin[title^="1. Parada 0-0"]').click()
    await expect(page.locator(".ops-detail-stops li.selected")).toHaveCount(1)
    await page.locator(".operations-top-tools > summary").click()
    await page.getByRole("button", { name: "Actualizar" }).click()
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    const layerCount = await page.evaluate(() => {
      const element = document.querySelector('[data-controller="operations"]')
      return window.Stimulus.getControllerForElementAndIdentifier(element, "operations").stopsLayer.getLayers().length
    })
    expect(layerCount).toBeGreaterThan(0)
    expect(layerCount).toBeLessThanOrEqual(60)
    await page.getByRole("button", { name: "Actualizar" }).click()
    expect(await page.evaluate(() => {
      const element = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(element, "operations")
      return controller.stopsLayer.getLayers().length <= 60 && [...controller.runLayers.values()].reduce((sum, row) => sum + row.markers.length, 0) === 60
    })).toBe(true)
    await page.getByRole("button", { name: "Centrar visibles" }).click()
    for (const width of [1440, 1024, 768, 390]) {
      await page.setViewportSize({ width, height: 900 })
      if (width <= 760) await page.getByRole("button", { name: "Mapa", exact: true }).click()
      await expect(page.locator(".leaflet-container")).toBeVisible()
      await expect(page.locator(".leaflet-control-attribution")).toBeVisible()
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
    }
    await page.getByRole("button", { name: "Ver pendientes" }).click()
    await expect(page.locator("#operations-pending")).toBeVisible()
    await page.getByRole("button", { name: "Revisar cierre" }).click()
    await expect(page.locator(".operations-close").first()).toHaveAttribute("open", "")
    await page.getByRole("button", { name: "Detalle", exact: true }).click()
    await page.getByRole("button", { name: "Cerrar detalle" }).click()
    await page.getByRole("button", { name: "Centrar visibles" }).click()
    await page.evaluate(() => window.scrollTo(0, 0))
    await page.screenshot({ path: "tmp/operations-map-mobile.png", fullPage: true })
    await page.setViewportSize({ width: 1440, height: 900 })
    await page.evaluate(() => { window.scrollTo(0, 0); document.querySelector(".operations-sidebar").scrollTop = 0 })
    await page.screenshot({ path: "tmp/operations-map-desktop.png", fullPage: true })
    const nextDate = new Date(`${mapData.date}T12:00:00Z`)
    nextDate.setUTCDate(nextDate.getUTCDate() + 1)
    await page.locator('.operations-top-actions input[type="date"]').fill(nextDate.toISOString().slice(0, 10))
    await expect(page.locator('[data-operations-target="mapStatus"]')).toContainText("0 hojas")
    await expect(page.locator(".ops-detail-stops li")).toHaveCount(0)
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    await page.locator('.operations-top-actions input[type="date"]').fill(mapData.date)
    await expect(page.locator('[data-operations-target="mapStatus"]')).toContainText("4 hojas")
  } finally { fixture("cleanup", account.company_id) }
})

test("unassigned orders stay in Planificar rutas and retain selection across Lista and Mapa", async ({ page }) => {
  const account = fixture("create")
  const operations = fixture("operations", account.company_id)
  const extra = fixture("operations_unassigned", account.company_id)
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(operations.manager_email)
    await page.locator('[name="password"]').fill(account.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL(url => url.pathname === "/admin")
    await page.goto("/admin/operaciones")
    const followUp = await page.evaluate(() => fetch("/admin/operaciones/mapa").then(response => response.json()))
    expect(followUp.unassigned).toHaveLength(0)
    const planning = await page.evaluate(() => fetch("/admin/operaciones/mapa?screen=planning").then(response => response.json()))
    expect(planning.unassigned.map(row => row.id).sort()).toEqual([...extra.order_ids].sort())
    expect(planning.unassigned.find(row => row.id === extra.order_ids[0]).items).toBeUndefined()
    await page.goto("/admin/planificar-rutas")
    await expect(page.locator(".daily-planning-order")).toHaveCount(2)
    await expect(page.locator(`[data-order-id="${extra.order_ids[1]}"]`)).toContainText("Ubicación pendiente")
    await page.getByRole("button", { name: "Mapa", exact: true }).click()
    await page.locator(".daily-unassigned-pin").click()
    await expect(page.locator("[data-map-selection-count]")).toContainText("1 pedido seleccionado")
    await page.getByRole("button", { name: "Lista", exact: true }).click()
    await page.locator(`[data-order-id="${extra.order_ids[1]}"] input`).check()
    await expect(page.locator('.daily-planning-order input:checked')).toHaveCount(2)
    await page.getByRole("button", { name: "Agregar a borrador" }).click()
    await expect(page.locator(".daily-planning-run")).toHaveCount(1)
    await expect(page.locator(".daily-planning-run")).toContainText("2 paradas · 2 entregas")
  } finally { fixture("cleanup", account.company_id) }
})
