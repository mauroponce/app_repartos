import { syncNow } from "./driver_test_helpers.js"
import { test, expect } from "./playwright_test.js"
import { execFileSync } from "node:child_process"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

test("driver map shows planned stops without GPS and keeps local partial result separate from server progress", async ({ page, context, browser, baseURL }) => {
  test.setTimeout(120000)
  const data = fixture("create")
  fixture("start", data.company_id)
  fixture("pwa_map", data.company_id)
  const manager = fixture("operations", data.company_id)
  let adminContext
  try {
    await page.addInitScript(() => {
      window.__geoCalls = 0
      for (const name of ["getCurrentPosition", "watchPosition"]) {
        const original = navigator.geolocation[name].bind(navigator.geolocation)
        navigator.geolocation[name] = (...args) => { window.__geoCalls++; return original(...args) }
      }
    })
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(data.email)
    await page.locator('[name="password"]').fill(data.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL("**/repartidor")
    await expect(page.locator('[data-repartidor-target="syncStatus"]')).toContainText("Datos descargados", { timeout: 30000 })
    await page.waitForFunction(() => navigator.serviceWorker.controller)
    await expect(page.locator(".leaflet-marker-icon.stop-icon-anchor")).toHaveCount(1)
    await expect(page.locator(".stop-pin.cluster")).toContainText("3 paradas")
    await expect(page.locator(".leaflet-overlay-pane path")).toHaveCount(0)
    expect(await page.evaluate(() => window.__geoCalls)).toBe(0)
    adminContext = await browser.newContext({ baseURL, viewport: { width: 1440, height: 900 } })
    const admin = await adminContext.newPage()
    await admin.goto("/session/new")
    await admin.locator('[name="email_address"]').fill(manager.manager_email)
    await admin.locator('[name="password"]').fill(data.password)
    await admin.getByRole("button", { name: "Ingresar" }).click()
    await admin.waitForURL("**/admin")
    await admin.goto("/admin/operaciones")
    await expect(admin.locator('[data-count="pending"]')).toHaveText("3")
    await expect(admin.locator('[data-count="partial"]')).toHaveText("0")
    expect(await admin.evaluate(() => fetch("/admin/operaciones/mapa").then(response => response.json()).then(data => data.locations.length))).toBe(0)
    await page.evaluate(() => { document.querySelector(".content").scrollTop = 290 })
    await page.screenshot({ path: "tmp/driver-route-mobile.png", fullPage: true })
    await page.setViewportSize({ width: 1024, height: 768 })
    await page.screenshot({ path: "tmp/driver-route-desktop.png", fullPage: true })
    await page.setViewportSize({ width: 390, height: 844 })
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
    await page.getByRole("button", { name: "Ver mapa" }).click()
    await expect(page.locator(".leaflet-control-attribution")).toBeVisible()
    await page.evaluate(id => {
      const root = document.querySelector('[data-controller~="repartidor"]')
      window.Stimulus.getControllerForElementAndIdentifier(root, "repartidor").routeMap.markerFor(id).fire("click")
    }, data.visit_ids[0])
    await expect(page.locator(`.delivery-item[data-visit-id="${data.visit_ids[0]}"]`)).toHaveClass(/selected/)
    await expect(page.locator(".leaflet-popup-content")).toContainText("3 paradas en esta ubicación")
    await expect(page.locator(".leaflet-popup-content details")).toHaveCount(3)
    await page.locator(".leaflet-popup-content details summary").first().click()
    await page.locator(".leaflet-popup-content details").first().getByRole("button", { name: "Ver detalle de la visita" }).click()
    await expect(page.locator(`#visit-${data.visit_ids[0]}`)).toBeVisible()
    await page.locator(`#visit-${data.visit_ids[0]}`).getByRole("button", { name: "Cerrar" }).click()
    await page.locator("#v4-map-dialog").getByRole("button", { name: "Cerrar" }).click()
    await page.locator('.bottom-nav [data-tab="deliveries"]').click()
    const originalRevision = await page.locator('[data-controller~="repartidor"]').getAttribute("data-repartidor-work-revision-value")
    await context.setOffline(true)
    const card = page.locator(`.delivery-item[data-visit-id="${data.visit_ids[0]}"]`)
    await card.click()
    const dialog = page.locator(`#visit-${data.visit_ids[0]}`)
    await dialog.locator(`#quantity-${data.item_ids[0]}`).fill("18")
    await dialog.locator('[data-delivery-proof-target="reason"]').selectOption("shortage")
    await dialog.getByLabel("Confirmo que los datos de esta visita son correctos.").check()
    await dialog.getByRole("button", { name: "Guardar visita" }).click()
    await expect(card).toHaveAttribute("data-local-state", "pending")
    await expect(page.locator('[data-count="completed"]')).toHaveText("0")
    await expect(page.locator('[data-count="local"]')).toHaveText("1")
    await expect(page.locator(".stop-pin.cluster.local")).toHaveCount(1)
    await expect(admin.locator('[data-count="pending"]')).toHaveText("3")
    await expect(admin.locator('[data-count="partial"]')).toHaveText("0")
    await expect.poll(() => page.evaluate(() => {
      const root = document.querySelector('[data-controller~="repartidor"]')
      const map = window.Stimulus.getControllerForElementAndIdentifier(root, "repartidor").routeMap.shared.map
      map.closePopup()
      map.stop().setView([-34.81, -58.36], 14, { animate: false })
      return map.getZoom()
    }), { timeout: 15000 }).toBe(14)
    await context.setOffline(false)
    await syncNow(page)
    await expect(page.locator('[data-count="completed"]')).toHaveText("1", { timeout: 45000 })
    await expect(page.locator('[data-count="partial-orders"]')).toHaveText("1")
    await expect(page.locator('[data-count="full-orders"]')).toHaveText("0")
    await expect(page.locator(".stop-pin.cluster:not(.local)")).toHaveCount(1)
    await expect(admin.locator('[data-count="partial"]')).toHaveText("1", { timeout: 15000 })
    await expect(admin.locator('[data-count="visits"]')).toHaveText("1")
    await expect(page.locator('[data-controller~="repartidor"]')).not.toHaveAttribute("data-repartidor-work-revision-value", originalRevision, { timeout: 30000 })
    await expect.poll(() => page.evaluate(() => {
      const root = document.querySelector('[data-controller~="repartidor"]')
      return window.Stimulus.getControllerForElementAndIdentifier(root, "repartidor")?.routeMap?.shared?.map?.getZoom()
    }), { timeout: 15000 }).toBe(14)
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    expect(await page.evaluate(() => window.__geoCalls)).toBe(0)
  } finally { await adminContext?.close(); fixture("cleanup", data.company_id) }
})

test("one hundred stops remain in the list and share a readable marker at one address", async ({ page }) => {
  test.setTimeout(90000)
  const data = fixture("create")
  fixture("pwa_map", data.company_id)
  fixture("pwa_many_stops", data.company_id)
  try {
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(data.email)
    await page.locator('[name="password"]').fill(data.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL("**/repartidor")
    await expect(page.locator('[data-count="total"]')).toHaveText("100")
    await expect(page.locator(".delivery-item")).toHaveCount(100)
    await expect(page.locator(".stop-pin.cluster")).toContainText("100 paradas")
    await page.locator('.bottom-nav [data-tab="deliveries"]').click()
    await page.getByRole("button", { name: "Todas", exact: true }).first().click()
    await expect(page.locator(".delivery-item:visible")).toHaveCount(100)
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
  } finally { fixture("cleanup", data.company_id) }
})

test("weekly visit without merchandise is a completed visit and no delivered order", async ({ page }) => {
  test.setTimeout(90000)
  const data = fixture("create")
  fixture("start", data.company_id)
  const weekly = fixture("pwa_weekly_visit", data.company_id)
  try {
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(data.email)
    await page.locator('[name="password"]').fill(data.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL("**/repartidor")
    await expect(page.locator('[data-repartidor-target="syncStatus"]')).toContainText("Datos descargados", { timeout: 30000 })
    const card = page.locator(`.delivery-item[data-visit-id="${weekly.visit_id}"]`)
    await page.locator('.bottom-nav [data-tab="deliveries"]').click()
    await card.click()
    const dialog = page.locator(`#visit-${weekly.visit_id}`)
    await dialog.getByLabel("Confirmo que los datos de esta visita son correctos.").check()
    await dialog.getByRole("button", { name: "Guardar visita" }).click()
    await expect(card).toHaveAttribute("data-outcome", "no_merchandise")
    await expect(card).toContainText("Visita realizada · sin mercadería")
    await syncNow(page)
    await expect(page.locator('[data-count="completed"]')).toHaveText("1", { timeout: 45000 })
    await expect(page.locator('[data-count="full-orders"]')).toHaveText("0")
    await expect(card).toHaveAttribute("data-server-outcome", "no_merchandise")
    const state = fixture("inspect", data.company_id)
    expect(state.visits.at(-1)[0]).toBe("completed")
  } finally { fixture("cleanup", data.company_id) }
})

test("new driver receives reassigned route while the former driver's PWA loses it", async ({ page, browser, baseURL }) => {
  test.setTimeout(90000)
  const data = fixture("create")
  const operations = fixture("operations", data.company_id)
  let adminContext, replacementContext
  try {
    const loginAddress = (page, prefix) => page.route("**/session", route => route.continue({
      headers: { ...route.request().headers(), "X-Forwarded-For": `${prefix}.${data.company_id % 200 + 1}` }
    }))
    await loginAddress(page, "192.0.2")
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(data.email)
    await page.locator('[name="password"]').fill(data.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL("**/repartidor")
    await expect(page.locator(".delivery-item")).toHaveCount(3)

    adminContext = await browser.newContext({ baseURL, viewport: { width: 1440, height: 900 } })
    const admin = await adminContext.newPage()
    await loginAddress(admin, "198.51.100")
    await admin.goto("/session/new")
    await admin.locator('[name="email_address"]').fill(operations.manager_email)
    await admin.locator('[name="password"]').fill(data.password)
    await admin.getByRole("button", { name: "Ingresar" }).click()
    await admin.waitForURL("**/admin")
    await admin.goto("/admin/operaciones")
    await admin.locator(`.operations-run-select[data-run-id="${data.run_id}"]`).click()
    await admin.getByText("Cambiar repartidor o vehículo", { exact: true }).click()
    const change = admin.locator('[data-operations-edit="driver"]')
    await change.locator("select").selectOption(String(operations.replacement_id))
    await change.locator("textarea").fill("Reemplazo de turno")
    await change.getByRole("button", { name: "Confirmar repartidor" }).click()
    await expect(admin.locator(`.operations-run[data-run-id="${data.run_id}"]`)).toContainText("Second Driver")

    await page.reload()
    await expect(page.locator(".delivery-item")).toHaveCount(0, { timeout: 30000 })
    replacementContext = await browser.newContext({ baseURL })
    const replacement = await replacementContext.newPage()
    await loginAddress(replacement, "203.0.113")
    await replacement.goto("/session/new")
    await replacement.locator('[name="email_address"]').fill(operations.replacement_email)
    await replacement.locator('[name="password"]').fill(data.password)
    await replacement.getByRole("button", { name: "Ingresar" }).click()
    await replacement.waitForURL("**/repartidor")
    await expect(replacement.locator(".delivery-item")).toHaveCount(3, { timeout: 30000 })
  } finally { await replacementContext?.close(); await adminContext?.close(); fixture("cleanup", data.company_id) }
})
