import { test, expect } from "./playwright_test.js"
import { execFileSync } from "node:child_process"
import { available } from "./planning_test_helpers.js"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

async function loginManager(page, email, password) {
  await page.goto("/session/new")
  await page.locator('[name="email_address"]').fill(email)
  await page.locator('[name="password"]').fill(password)
  await page.getByRole("button", { name: "Ingresar" }).click()
  await page.waitForURL(url => url.pathname === "/admin")
}

async function holdMapResponse(page) {
  let arrived, release
  const received = new Promise(resolve => { arrived = resolve })
  const held = new Promise(resolve => { release = resolve })
  const handler = async route => {
    const headers = route.request().headers()
    delete headers["if-none-match"]
    const response = await route.fetch({ headers })
    arrived(response.status())
    await held
    await route.fulfill({ response })
  }
  await page.route("**/admin/operaciones/mapa?**", handler)
  return { received, release, stop: () => page.unroute("**/admin/operaciones/mapa?**", handler) }
}

test("two published 30-stop routes share one v2 map without invented GPS", async ({ page }) => {
  test.setTimeout(150000)
  const account = fixture("create"), manager = fixture("operations", account.company_id), map = fixture("operations_map", account.company_id)
  try {
    const tileRequests = []
    page.on("request", request => { if (request.url().startsWith("https://tile.openstreetmap.org/")) tileRequests.push(request.url()) })
    await page.setViewportSize({ width: 1440, height: 900 })
    await loginManager(page, manager.manager_email, account.password)
    await page.goto(`/admin/operaciones?date=${map.date}`)
    await expect(page.locator(".ops-cluster").first()).toBeVisible({ timeout: 30000 })
    await expect(page.locator(".operations-map-legend")).toContainText("RealizadaSin confirmarFallida")
    const mapData = await page.evaluate(() => fetch("/admin/operaciones/mapa").then(response => response.json()))
    expect(map.run_ids.map(id => mapData.runs.find(run => run.id === id).stops.length)).toEqual([30, 30])
    expect(mapData.locations).toHaveLength(0)
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    expect(tileRequests.length).toBeGreaterThan(0)
    await expect(page.locator(`.operations-run[data-run-id="${map.run_ids[0]}"]`)).toContainText("0 de 30 con resultado")
    const before = await page.locator(".operations-map-panel").boundingBox()
    await page.locator(`.operations-run-select[data-run-id="${map.run_ids[0]}"]`).click()
    const after = await page.locator(".operations-map-panel").boundingBox()
    expect(Math.abs(after.x - before.x)).toBeLessThan(1)
    expect(Math.abs(after.width - before.width)).toBeLessThan(1)
    await expect(page.locator(".ops-detail-stops li")).toHaveCount(30)
    await page.locator('.ops-stop-pin[title^="1. Parada 0-0"]').click()
    await expect(page.locator(".ops-detail-stops .cardStop.selected")).toHaveCount(1)
    await expect(page.locator(".ops-detail-stops .cardStop.selected")).toContainText("Parada 0-0")
    await expect(page.locator(".ops-stop-detail")).toContainText("Calle 0 100")
    await page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      window.Stimulus.getControllerForElementAndIdentifier(root, "operations").refresh()
    })
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    expect(await page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      return controller.stopsLayer.getLayers().length <= 60 && [...controller.runLayers.values()].reduce((sum, row) => sum + row.markers.length, 0) === 60
    })).toBe(true)
    await page.setViewportSize({ width: 390, height: 844 })
    await page.getByRole("button", { name: "Ver mapa" }).click()
    await expect(page.locator(".leaflet-container")).toBeVisible()
    await expect(page.locator(".leaflet-control-attribution")).toBeVisible()
    await page.getByRole("button", { name: "Volver a las rutas" }).click()
    await expect(page.locator(".operations-sidebar")).toBeVisible()
  } finally { fixture("cleanup", account.company_id) }
})

test("a delayed map response keeps a manually selected stop and its focus", async ({ page }) => {
  test.setTimeout(150000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const map = fixture("operations_map", account.company_id)
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await loginManager(page, manager.manager_email, account.password)
    await page.goto(`/admin/operaciones?date=${map.date}`)
    await expect(page.locator(`.operations-run[data-run-id="${map.run_ids[0]}"]`)).toBeVisible()
    await expect(page.locator(".ops-cluster").first()).toBeVisible()
    const held = await holdMapResponse(page)
    const request = page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      clearInterval(controller.timer)
      return controller.fetchMapData()
    })
    expect(await held.received).toBe(200)
    await page.locator(`.operations-run-select[data-run-id="${map.run_ids[0]}"]`).click()
    const stop = page.locator(".ops-detail-stops li").first()
    const stopId = await stop.getAttribute("data-stop-id")
    await stop.locator("button").click()
    await expect(stop.locator(".cardStop")).toHaveClass(/selected/)
    const before = await page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      return { center: controller.map.getCenter(), zoom: controller.map.getZoom() }
    })
    held.release()
    await request
    await held.stop()
    await expect(page.locator(`.ops-detail-stops li[data-stop-id="${stopId}"]:has(.cardStop.selected)`)).toContainText("Parada 0-0")
    await expect(page.locator(`.ops-stop-detail[data-stop-id="${stopId}"]`)).toBeVisible()
    const after = await page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      return { id: controller.selectedStopId, center: controller.map.getCenter(), zoom: controller.map.getZoom() }
    })
    expect(after.id).toBe(Number(stopId))
    expect(after.zoom).toBe(before.zoom)
    expect(after.center.lat).toBeCloseTo(before.center.lat, 5)
    expect(after.center.lng).toBeCloseTo(before.center.lng, 5)
  } finally { fixture("cleanup", account.company_id) }
})

test("a delayed changed map snapshot waits for an open edit and is applied after cancel", async ({ page }) => {
  test.setTimeout(150000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const map = fixture("operations_map", account.company_id)
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await loginManager(page, manager.manager_email, account.password)
    await page.goto(`/admin/operaciones?date=${map.date}`)
    await expect(page.locator(`.operations-run[data-run-id="${map.run_ids[0]}"]`)).toBeVisible()
    await expect(page.locator(".ops-cluster").first()).toBeVisible()
    await page.locator(`.operations-run-select[data-run-id="${map.run_ids[0]}"]`).click()
    const oldEtag = await page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      return window.Stimulus.getControllerForElementAndIdentifier(root, "operations").mapEtag
    })
    fixture("operations_map_update", account.company_id)
    const held = await holdMapResponse(page)
    let dialogs = 0
    page.on("dialog", dialog => { dialogs++; dialog.dismiss() })
    const request = page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      clearInterval(controller.timer)
      return controller.fetchMapData()
    })
    expect(await held.received).toBe(200)
    await page.getByText("Cambiar repartidor o vehículo", { exact: true }).click()
    const form = page.locator('[data-operations-edit="vehicle"]')
    await form.locator("select").selectOption(String(manager.vehicle_id))
    await form.locator("textarea").fill("Motivo protegido")
    await form.locator("textarea").focus()
    held.release()
    await request
    await held.stop()
    await expect(form.locator("select")).toHaveValue(String(manager.vehicle_id))
    await expect(form.locator("textarea")).toHaveValue("Motivo protegido")
    expect(await form.locator("textarea").evaluate(element => document.activeElement === element)).toBe(true)
    expect(dialogs).toBe(0)
    expect(await page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      return window.Stimulus.getControllerForElementAndIdentifier(root, "operations").mapEtag
    })).toBe(oldEtag)
    await form.getByRole("button", { name: "Cancelar" }).click()
    await expect(page.locator(".ops-route-name")).toContainText("Mapa 1 actualizado")
    await expect(page.locator(`.operations-run[data-run-id="${map.run_ids[0]}"] .operations-run-subtitle`)).toContainText("Sin vehículo")
    await page.getByText("Cambiar repartidor o vehículo", { exact: true }).click()
    await page.locator('[data-operations-edit="vehicle"] textarea').fill("Conservar al volver")
    await page.getByRole("button", { name: /Todas las rutas/ }).click()
    await expect(page.locator('[data-operations-edit="vehicle"] textarea')).toHaveValue("Conservar al volver")
    page.removeAllListeners("dialog")
    page.once("dialog", dialog => dialog.accept())
    await page.getByRole("button", { name: /Todas las rutas/ }).click()
    await expect(page.locator(`.operations-run-select[data-run-id="${map.run_ids[0]}"]`)).toHaveAccessibleName(/Mapa 1 actualizado/)
  } finally { fixture("cleanup", account.company_id) }
})

test("incidents open the requested stop from either published route", async ({ page }) => {
  test.setTimeout(150000)
  const account = fixture("create"), manager = fixture("operations", account.company_id)
  const first = fixture("follow_up_incident", account.company_id)
  const second = fixture("follow_up_incident", account.company_id)
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await loginManager(page, manager.manager_email, account.password)
    await page.goto(`/admin/operaciones?date=${first.date}`)
    const incidents = page.locator("#operations-incidents")
    await expect(incidents.locator("summary")).toContainText("2 incidencias")
    await incidents.locator("summary").click()
    await incidents.locator(`[data-stop-id="${first.visit_id}"]`).click()
    await expect(page.locator(`.ops-stop-detail[data-stop-id="${first.visit_id}"]`)).toBeVisible()
    await expect(page.locator(`.ops-detail-stops li[data-stop-id="${first.visit_id}"] .cardStop`)).toHaveClass(/selected/)
    await page.getByRole("button", { name: /Todas las rutas/ }).click()
    if (!await incidents.evaluate(element => element.open)) await incidents.locator("summary").click()
    await incidents.locator(`[data-stop-id="${second.visit_id}"]`).click()
    await expect(page.locator(`.ops-stop-detail[data-stop-id="${second.visit_id}"]`)).toBeVisible()
    const selected = await page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      return { run: controller.selectedRunId, stop: controller.selectedStopId }
    })
    expect(selected).toEqual({ run: second.run_id, stop: second.visit_id })
  } finally { fixture("cleanup", account.company_id) }
})

test("a failed order detail retries from the already open stop", async ({ page }) => {
  test.setTimeout(150000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  let requests = 0
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await loginManager(page, manager.manager_email, account.password)
    await page.goto(`/admin/operaciones?date=${manager.date}`)
    await expect(page.locator(`.operations-run[data-run-id="${account.run_id}"]`)).toBeVisible()
    await page.route(`**/admin/operaciones/entregas/${manager.order_ids[0]}/detalle`, route => {
      requests++
      if (requests === 1) route.fulfill({ status: 503, contentType: "application/json", body: "{}" })
      else route.continue()
    })
    await page.locator(`.operations-run-select[data-run-id="${account.run_id}"]`).click()
    const stop = page.locator(".ops-detail-stops li").first()
    await stop.locator("button").click()
    await expect(page.locator('[data-operations-target="status"]')).toContainText("Elegí la parada nuevamente")
    await expect(stop.locator(".cardStop")).toHaveClass(/selected/)
    await stop.locator("button").click()
    await expect(page.locator(".ops-stop-detail")).toContainText("Pan 0")
    await expect(page.locator('[data-operations-target="status"]')).not.toContainText("Elegí la parada nuevamente")
    expect(requests).toBe(2)
  } finally { fixture("cleanup", account.company_id) }
})

test("centering follows the selected published route", async ({ page }) => {
  test.setTimeout(150000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const map = fixture("operations_map", account.company_id)
  const far = fixture("operations_map_far", account.company_id)
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await loginManager(page, manager.manager_email, account.password)
    await page.goto(`/admin/operaciones?date=${map.date}`)
    await expect(page.locator(".ops-cluster").first()).toBeVisible()
    await page.locator(`.operations-run-select[data-run-id="${map.run_ids[0]}"]`).click()
    await page.getByRole("button", { name: "Centrar mapa" }).click()
    await expect.poll(() => page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      return { a: controller.map.getBounds().contains([-34.78, -58.34]), b: controller.map.getBounds().contains([-35.5, -57.9]) }
    })).toEqual({ a: true, b: false })
    await page.getByRole("button", { name: /Todas las rutas/ }).click()
    await page.locator(`.operations-run-select[data-run-id="${far.run_id}"]`).click()
    await page.getByRole("button", { name: "Centrar mapa" }).click()
    await expect.poll(() => page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      return { a: controller.map.getBounds().contains([-34.78, -58.34]), b: controller.map.getBounds().contains([-35.5, -57.9]) }
    })).toEqual({ a: false, b: true })
  } finally { fixture("cleanup", account.company_id) }
})

test("a route without located stops centers its shared GPS position", async ({ page }) => {
  test.setTimeout(150000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const routes = fixture("operations_unlocated_route", account.company_id)
  const gps = fixture("operations_unlocated_gps", account.company_id)
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await loginManager(page, manager.manager_email, account.password)
    await page.goto(`/admin/operaciones?date=${routes.date}`)
    await expect(page.locator(`.operations-run[data-run-id="${routes.run_ids[0]}"]`)).toBeVisible()
    await page.locator(`.operations-run-select[data-run-id="${routes.run_ids[0]}"]`).click()
    await expect(page.locator(".ops-route-coverage")).toContainText("0 de 2 paradas ubicadas")
    await page.getByRole("button", { name: "Centrar mapa" }).click()
    await expect.poll(() => page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      return controller.map.getCenter().lat
    })).toBeCloseTo(gps.latitude, 2)
    expect(await page.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "operations")
      return controller.map.getBounds().contains([-34.9, -58.5])
    })).toBe(true)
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
    await available(page)
    await expect(page.locator(".planning-available-order")).toHaveCount(2)
    await expect(page.locator(".planning-map")).toBeVisible()
    await expect(page.locator(".planning-editor")).toBeVisible()
    await expect(page.locator(`[data-order-id="${extra.order_ids[1]}"]`)).toContainText("Sin punto")
    await page.locator(".realPin:has(.markerBall.available)").click()
    await expect(page.locator('[data-daily-planning-target="selectionCount"]')).toContainText("1 cliente seleccionado")
    await page.locator(`[data-order-id="${extra.order_ids[1]}"] input`).check()
    await expect(page.locator('.planning-available-order input:checked')).toHaveCount(2)
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await page.getByRole("button", { name: "Guardar borrador", exact: true }).click()
    await expect(page.locator('[data-daily-planning-target="notice"]')).toContainText("Borrador guardado")
    await expect(page.locator(".planning-stop")).toHaveCount(2)

  } finally { fixture("cleanup", account.company_id) }
})

test("la ruta sin puntos explica la cobertura y abre el detalle dentro de la parada", async ({ page }) => {
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const setup = fixture("operations_unlocated_route", account.company_id)
  try {
    await page.setViewportSize({ width: 1366, height: 768 })
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(manager.manager_email)
    await page.locator('[name="password"]').fill(account.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL(url => url.pathname === "/admin")
    await page.goto(`/admin/operaciones?date=${setup.date}`)
    await page.locator(`.operations-run-select[data-run-id="${setup.run_ids[0]}"]`).click()
    await expect(page.locator(".ops-route-coverage")).toContainText("0 de 2 paradas ubicadas")
    await expect(page.locator(".ops-route-coverage")).toContainText("El mapa solo muestra el depósito")
    await page.getByRole("button", { name: "Revisar direcciones" }).click()
    const selected = page.locator(".ops-detail-stops > li:has(.cardStop.selected)")
    await expect(selected).toContainText("Sin puntos 1")
    await expect(page.locator(".ops-stop-detail")).toContainText("Mitre 500")
    await expect(page.locator(".ops-stop-detail")).toContainText("Revisar dirección del cliente")
    await expect(page.locator(".ops-stop-detail")).not.toContainText("Sin puntos 1")
    await expect(selected.locator(".stopLine")).toHaveAttribute("aria-expanded", "true")
    await expect(page.locator(".leaflet-bottom.leaflet-left .leaflet-control-zoom")).toBeVisible()
    await page.screenshot({ path: "tmp/ux-unlocated-desktop-dark.png" })
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await page.screenshot({ path: "tmp/ux-unlocated-desktop-light.png" })
    await page.setViewportSize({ width: 390, height: 844 })
    await expect(page.locator("#side")).toBeHidden()
    await expect(page.locator("#head")).toBeVisible()
    await expect(page.locator(".operations-sidebar")).toBeVisible()
    await expect(page.locator(".operations-map-panel")).toBeHidden()
    await page.evaluate(() => window.scrollTo(0, 0))
    await expect.poll(() => page.evaluate(() => window.scrollX)).toBe(0)
    await page.screenshot({ path: "tmp/ux-unlocated-mobile-light.png" })
    await page.evaluate(() => window.RutaHoyTheme.set("dark"))
    await page.screenshot({ path: "tmp/ux-unlocated-mobile-dark.png" })
    await page.getByRole("button", { name: "Ver mapa" }).click()
    await expect(page.locator(".operations-map-panel")).toBeVisible()
    await page.getByRole("button", { name: "Volver a las rutas" }).click()
    await page.getByRole("button", { name: /Todas las rutas/ }).click()
    await page.locator(`.operations-run-select[data-run-id="${setup.run_ids[1]}"]`).click()
    await expect(page.locator(".ops-route-coverage")).toContainText("1 de 2 paradas ubicadas")
    await expect(page.locator(".ops-route-coverage")).toContainText("1 sin ubicación")
    await page.evaluate(() => window.scrollTo(0, 0))
    await page.screenshot({ path: "tmp/ux-partial-mobile-dark.png" })
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await page.screenshot({ path: "tmp/ux-partial-mobile-light.png" })
    await page.setViewportSize({ width: 1366, height: 768 })
    await expect(page.locator(".side")).toBeVisible()
    await page.evaluate(() => window.scrollTo(0, 0))
    await page.screenshot({ path: "tmp/ux-partial-desktop-light.png" })
    await page.evaluate(() => window.RutaHoyTheme.set("dark"))
    await page.screenshot({ path: "tmp/ux-partial-desktop-dark.png" })
  } finally { fixture("cleanup", account.company_id) }
})

test("el detalle de cuarenta paradas conserva foco y vecinas al expandir", async ({ page }) => {
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const route = fixture("operations_long_route", account.company_id)
  try {
    await page.setViewportSize({ width: 1366, height: 768 })
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(manager.manager_email)
    await page.locator('[name="password"]').fill(account.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL(url => url.pathname === "/admin")
    await page.goto(`/admin/operaciones?date=${route.date}`)
    await page.locator(`.operations-run-select[data-run-id="${route.run_id}"]`).click()
    const stops = page.locator(".ops-detail-stops > li")
    await expect(stops).toHaveCount(40)
    const second = stops.nth(1).locator(":scope > .cardStop > button")
    await second.focus()
    await page.keyboard.press("Enter")
    await expect(second).toHaveAttribute("aria-expanded", "true")
    await expect(second).toBeFocused()
    const nearby = await page.evaluate(() => {
      const rail = document.querySelector(".operations-sidebar").getBoundingClientRect()
      const rows = [...document.querySelectorAll(".ops-detail-stops > li")].slice(0, 3).map(row => row.querySelector(":scope > .cardStop > button").getBoundingClientRect())
      return rows.every(row => row.bottom > rail.top && row.top < rail.bottom)
    })
    expect(nearby).toBe(true)
    await page.screenshot({ path: "tmp/ux-long-route-desktop-dark.png" })
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await page.screenshot({ path: "tmp/ux-long-route-desktop-light.png" })
    await page.evaluate(() => window.RutaHoyTheme.set("dark"))
    await stops.last().locator(":scope > .cardStop > button").click()
    await expect(stops.last().locator(":scope > .cardStop")).toHaveClass(/selected/)
    await expect(stops.last().locator(".ops-stop-detail")).toBeVisible()
    await page.setViewportSize({ width: 390, height: 844 })
    await expect(page.locator(".side")).toBeHidden()
    await expect(stops.last().locator(":scope > .cardStop")).toHaveClass(/selected/)
    await stops.last().locator(".ops-stop-detail").scrollIntoViewIfNeeded()
    await page.screenshot({ path: "tmp/ux-long-route-mobile-dark.png" })
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await page.screenshot({ path: "tmp/ux-long-route-mobile-light.png" })
    await page.getByRole("button", { name: /Todas las rutas/ }).click()
    await expect(page.locator(`.operations-run[data-run-id="${route.run_id}"]`)).toBeVisible()
  } finally { fixture("cleanup", account.company_id) }
})
