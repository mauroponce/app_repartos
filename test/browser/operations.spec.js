import { test, expect } from "./playwright_test.js"
import { execFileSync } from "node:child_process"
import { createHash } from "node:crypto"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

async function login(page, email, password) {
  const digest = createHash("sha256").update(email).digest()
  await page.route("**/session", route => route.continue({ headers: {
    ...route.request().headers(), "X-Forwarded-For": `198.18.${digest[0]}.${digest[1]}`
  } }))
  await page.goto("/session/new")
  await page.locator('[name="email_address"]').fill(email)
  await page.locator('[name="password"]').fill(password)
  await page.getByRole("button", { name: "Ingresar" }).click()
  await page.waitForURL(url => ["/admin", "/repartidor"].includes(url.pathname))
}

async function ready(page) {
  await expect(page.locator('[data-repartidor-target="syncStatus"]')).toContainText("Datos descargados", { timeout: 30000 })
}

async function forceSync(page) {
  await page.evaluate(async () => {
    const root = document.querySelector('[data-controller~="repartidor"]')
    const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "repartidor")
    await controller.syncNow({ type: "click" })
  })
}

test("the v2 date dialog opens another day and browser back restores its routes", async ({ page }) => {
  await page.setViewportSize({ width: 1365, height: 900 })
  const data = fixture("create")
  const setup = fixture("operations", data.company_id)
  try {
    await login(page, setup.manager_email, data.password)
    await page.goto(`/admin/operaciones?date=${setup.date}`)
    await expect(page.locator(".operations-run").first()).toBeVisible()
    const previousDate = await page.locator("#operations-board").getAttribute("data-snapshot-date")
    const nextDate = new Date(`${previousDate}T12:00:00Z`)
    nextDate.setUTCDate(nextDate.getUTCDate() + 1)
    await page.locator('[data-v2-action="calendar"]').click()
    await page.locator("#modal[open] input[type=date]").fill(nextDate.toISOString().slice(0, 10))
    await page.getByRole("button", { name: "Ir a la fecha" }).click()
    await expect(page.locator("#operations-board")).toHaveAttribute("data-snapshot-date", nextDate.toISOString().slice(0, 10))
    await expect(page.locator(".operations-run")).toHaveCount(0)
    await page.goBack()
    await expect.poll(() => new URL(page.url()).searchParams.get("date"), { timeout: 10000 }).toBe(previousDate)
    await expect(page.locator("#operations-board")).toHaveAttribute("data-snapshot-date", previousDate)
    await expect(page.locator(".operations-run").first()).toBeVisible()
  } finally {
    fixture("cleanup", data.company_id)
  }
})

test("a late Turbo stream from another day cannot replace the v2 date", async ({ page }) => {
  await page.setViewportSize({ width: 1365, height: 900 })
  const data = fixture("create")
  const setup = fixture("operations", data.company_id)
  try {
    await login(page, setup.manager_email, data.password)
    await page.goto("/admin/operaciones")
    const confirmed = await page.locator("#operations-board").getAttribute("data-snapshot-date")
    const next = new Date(`${confirmed}T12:00:00Z`)
    next.setUTCDate(next.getUTCDate() + 1)
    const response = await page.request.get(`/admin/operaciones/estado?date=${confirmed}`)
    expect(response.ok()).toBe(true)
    const lateBoard = (await response.text()).match(/<turbo-stream[^>]*target="operations-board"[^>]*>[\s\S]*?<\/turbo-stream>/)?.[0]
    expect(lateBoard).toBeTruthy()
    await page.getByRole("link", { name: "Día siguiente" }).click()
    await expect(page.locator("#operations-board")).toHaveAttribute("data-snapshot-date", next.toISOString().slice(0, 10))
    await page.evaluate(async html => {
      const imports = JSON.parse(document.querySelector('script[type="importmap"]').textContent).imports
      const { Turbo } = await import(imports["@hotwired/turbo-rails"])
      Turbo.renderStreamMessage(html)
    }, lateBoard)
    await expect(page.locator("#operations-board")).toHaveAttribute("data-snapshot-date", next.toISOString().slice(0, 10))
  } finally { fixture("cleanup", data.company_id) }
})

test("route list and detail work when Leaflet cannot start", async ({ page }) => {
  await page.setViewportSize({ width: 1365, height: 900 })
  const data = fixture("create")
  const setup = fixture("operations", data.company_id)
  try {
    await page.route("**/assets/leaflet-*.js", route => route.fulfill({ status: 503, body: "Map unavailable" }))
    await login(page, setup.manager_email, data.password)
    await page.goto("/admin/operaciones")
    await expect(page.locator('[data-operations-target="mapStatus"]')).toContainText("Mapa no disponible")
    await expect(page.locator(".operations-run-select").first()).toBeVisible()
    await page.locator(".operations-run-select").first().click()
    await expect(page.locator(".ops-route-name")).toBeVisible()
    await expect(page.locator(".ops-detail-stops li").first()).toBeVisible()
  } finally {
    fixture("cleanup", data.company_id)
  }
})

test("JSON failure has a different state from unavailable map tiles", async ({ page }) => {
  await page.setViewportSize({ width: 1365, height: 900 })
  const data = fixture("create")
  const setup = fixture("operations", data.company_id)
  try {
    await page.route("**/admin/operaciones/mapa?*", route => route.fulfill({ status: 503, body: "Unavailable" }))
    await login(page, setup.manager_email, data.password)
    await page.goto("/admin/operaciones")
    await expect(page.locator('[data-operations-target="mapStatus"]')).toContainText("No se pudieron obtener las paradas")
    await expect(page.locator(".operations-run-select").first()).toBeVisible()
  } finally { fixture("cleanup", data.company_id) }
})

test("tile failure leaves the route list usable", async ({ page }) => {
  await page.setViewportSize({ width: 1365, height: 900 })
  const data = fixture("create")
  const setup = fixture("operations", data.company_id)
  try {
    await page.route("https://tile.openstreetmap.org/**", route => route.abort())
    await login(page, setup.manager_email, data.password)
    await page.goto("/admin/operaciones")
    await expect(page.locator('[data-operations-target="mapStatus"]')).toContainText("teselas")
    await page.locator(".operations-run-select").first().click()
    await expect(page.locator(".ops-detail-stops li").first()).toBeVisible()
  } finally { fixture("cleanup", data.company_id) }
})

test("mobile follow-up opens the map and returns to published routes", async ({ page }) => {
  const data = fixture("create")
  const setup = fixture("operations", data.company_id)
  try {
    await page.route("https://tile.openstreetmap.org/**", route => route.abort())
    await login(page, setup.manager_email, data.password)
    await page.goto("/admin/operaciones")
    await expect(page.locator(".operations-run-select").first()).toBeVisible()
    await page.locator(".v2-follow .listTab button").click()
    await expect(page.locator(".operations-map-panel")).toBeVisible()
    await expect(page.locator(".operations-mobile-back")).toBeVisible()
    await page.locator(".operations-mobile-back").click()
    await expect(page.locator(".operations-run-select").first()).toBeVisible()
    await page.locator("[data-v2-follow-all]").click()
    await expect(page.locator("#modal[open]")).toContainText("Rutas del")
    await expect(page.locator("#modal[open] a.primary")).toHaveAttribute("href", /planificar-rutas.*date=/)
  } finally { fixture("cleanup", data.company_id) }
})

test("Turbo Streams update delivery counters and show driver GPS without polling", async ({ page, context, browser, baseURL }) => {
  test.setTimeout(150000)
  const data = fixture("create")
  fixture("start", data.company_id)
  const setup = fixture("operations", data.company_id)
  const adminContext = await browser.newContext({ baseURL, viewport: { width: 1365, height: 1000 } })
  try {
    await login(page, data.email, data.password)
    await ready(page)
    const admin = await adminContext.newPage()
    await login(admin, setup.manager_email, data.password)
    await admin.goto("/admin/operaciones")
    await expect(admin.locator(".operations-run-meta").first()).toContainText("0 de 3 con resultado")
    await expect(admin.locator("turbo-cable-stream-source")).toHaveAttribute("connected", "", { timeout: 20000 })
    // Disable the fallback to prove the cross-user update arrived via Cable.
    await admin.evaluate(() => {
      const root = document.querySelector('[data-controller="operations"]')
      clearInterval(window.Stimulus.getControllerForElementAndIdentifier(root, "operations").timer)
    })
    await page.locator('[data-repartidor-target="nav"][data-tab="deliveries"]').click()
    await page.locator(`.delivery-item[data-visit-id="${data.visit_ids[0]}"]`).click()
    const dialog = page.locator(`#visit-${data.visit_ids[0]}`)
    await dialog.locator(`#quantity-${data.item_ids[0]}`).fill("20")
    await dialog.getByLabel("Confirmo que los datos de esta visita son correctos.").check()
    await dialog.getByRole("button", { name: "Guardar visita", exact: true }).click()
    await expect(admin.locator(".operations-run-meta").first()).toContainText("1 de 3 con resultado", { timeout: 12000 })
    await ready(page)
    await page.bringToFront()
    await context.grantPermissions(["geolocation"])
    await context.setGeolocation({ latitude: -34.8, longitude: -58.34, accuracy: 12 })
    await page.locator('[data-repartidor-target="nav"][data-tab="profile"]').click()
    const locationReady = () => page.evaluate(async () => {
      const root = document.querySelector('[data-controller~="repartidor"]')
      const driver = window.Stimulus.getControllerForElementAndIdentifier(root, "repartidor")
      const trackingRoot = document.querySelector('[data-controller~="driver-tracking"]')
      const tracking = trackingRoot && window.Stimulus.getControllerForElementAndIdentifier(trackingRoot, "driver-tracking")
      return document.visibilityState === "visible" && navigator.onLine && !!driver?.engine?.csrf &&
        !driver.locked && !driver.paused && await driver.store.active() === root.dataset.repartidorAccountValue &&
        tracking?.connected && !tracking.sharing.busy && !tracking.sharing.stopping && await tracking.allowed()
    })
    await expect.poll(locationReady, { timeout: 15000 }).toBe(true)
    const locationStatus = page.locator('[data-driver-tracking-target="status"]')
    const enableLocation = page.getByRole("button", { name: "Compartir mi ubicación con la empresa", exact: true })
    await enableLocation.click()
    try {
      await expect(locationStatus).toContainText("Última ubicación enviada", { timeout: 15000 })
    } catch (error) {
      // A simultaneous Turbo replacement may abort activation and revoke the
      // consent marker. A second explicit click must recover after revocation.
      if (!/Se requiere conexión|aborted|Ubicación desactivada/.test(await locationStatus.textContent())) throw error
      await expect.poll(locationReady, { timeout: 15000 }).toBe(true)
      await enableLocation.click()
      await expect(locationStatus).toContainText("Última ubicación enviada", { timeout: 15000 })
    }
    await expect.poll(async () => admin.evaluate(() => fetch("/admin/operaciones/mapa").then(response => response.json()).then(data => data.locations.length))).toBe(1)
    await admin.locator(".operations-run-select").first().click()
    await expect(admin.locator(".ops-route-more")).toContainText("Última posición compartida")
    await page.getByRole("button", { name: "Detener ubicación", exact: true }).click()
    await expect(page.locator('[data-driver-tracking-target="status"]')).toHaveText("Ubicación desactivada.")
    await expect.poll(async () => admin.evaluate(() => fetch("/admin/operaciones/mapa").then(response => response.json()).then(data => data.locations.length))).toBe(0)
    await expect(admin.locator(".ops-route-more")).toContainText("Sin ubicación compartida")
    await admin.screenshot({ path: "tmp/operations-desktop.png", fullPage: true })
    await admin.setViewportSize({ width: 390, height: 844 })
    await expect(admin.locator("#side")).toBeHidden()
    await expect(admin.locator(".operations-sidebar")).toBeVisible()
    await admin.locator(".v2-follow .listTab button").click()
    await expect(admin.locator(".operations-map-panel")).toBeVisible()
    await admin.screenshot({ path: "tmp/operations-mobile.png", fullPage: true })
    expect(await admin.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
  } finally {
    await adminContext.close()
    fixture("cleanup", data.company_id)
  }
})

test("dispatch changes update the PWA automatically and preserve an open delivery draft", async ({ page, browser, baseURL }) => {
  test.setTimeout(150000)
  const data = fixture("create")
  const setup = fixture("operations", data.company_id)
  const adminContext = await browser.newContext({ baseURL, viewport: { width: 390, height: 844 } })
  try {
    await login(page, data.email, data.password)
    await ready(page)
    await page.locator('[data-repartidor-target="nav"][data-tab="deliveries"]').click()
    await page.locator(`.delivery-item[data-visit-id="${data.visit_ids[1]}"]`).click()
    const draft = page.locator(`#visit-${data.visit_ids[1]}`)
    await draft.locator('[name="visit[notes]"]').fill("Borrador que no debe perderse")
    const admin = await adminContext.newPage()
    await login(admin, setup.manager_email, data.password)
    await admin.goto("/admin/operaciones")
    await admin.locator(`.operations-run-select[data-run-id="${data.run_id}"]`).click()
    const secondStop = admin.locator(".ops-detail-stops li").nth(1).locator("button").first()
    await secondStop.evaluate(element => element.scrollIntoView({ block: "start" }))
    await secondStop.click()
    await expect(admin.locator(".ops-stop-meta > details > summary").filter({ hasText: `Transferir o reprogramar #${setup.order_ids[1]}` })).toHaveCount(1)
    await admin.locator(".ops-stop-meta > summary").click()
    await admin.getByText(`Transferir o reprogramar #${setup.order_ids[1]}`).click()
    const dispatch = admin.locator('[data-operations-edit="dispatch"]')
    await dispatch.locator('select[name="dispatch[target_run_id]"]').selectOption(String(setup.target_run_id))
    await dispatch.locator("textarea").fill("Vehículo de refuerzo")
    // An already-received stream cannot erase a contextual edit in progress.
    await admin.evaluate(async () => {
      const imports = JSON.parse(document.querySelector('script[type="importmap"]').textContent).imports
      const { Turbo } = await import(imports["@hotwired/turbo-rails"])
      Turbo.renderStreamMessage('<turbo-stream action="replace" target="operations-board"><template><div id="operations-board">Obsolete render</div></template></turbo-stream>')
    })
    await expect(admin.locator("turbo-stream")).toHaveCount(0)
    await expect(dispatch.locator("textarea")).toHaveValue("Vehículo de refuerzo")
    await dispatch.getByRole("button", { name: "Confirmar cambio", exact: true }).click()
    await expect(admin.locator('[data-operations-target="status"]')).toContainText("Cambio confirmado")
    await forceSync(page)
    await expect(page.locator('[data-repartidor-target="planUpdate"]')).not.toHaveAttribute("hidden")
    await expect(draft.locator('[name="visit[notes]"]')).toHaveValue("Borrador que no debe perderse")
    await expect(draft).toBeVisible()
    await draft.getByRole("button", { name: "Cerrar", exact: true }).click()
    page.once("dialog", dialog => dialog.accept())
    await page.getByRole("button", { name: "Aplicar ruta actualizada", exact: true }).click()
    await expect(page.locator(`.delivery-item[data-visit-id="${data.visit_ids[1]}"]`)).toHaveCount(0)
    await expect(page.locator(`.delivery-item[data-visit-id="${data.visit_ids[2]}"]`)).toHaveCount(1)
    await page.getByRole("button", { name: "Abrir perfil" }).click()
    await page.getByRole("button", { name: /Pausar jornada/ }).click()
    // With no draft, an unassignment is applied as soon as fresh work arrives.
    await admin.getByRole("button", { name: /Todas las rutas/ }).click()
    await admin.locator(`.operations-run-select[data-run-id="${data.run_id}"]`).click()
    const lastStop = admin.locator(".ops-detail-stops li").last().locator("button").first()
    await lastStop.evaluate(element => element.scrollIntoView({ block: "start" }))
    await lastStop.click()
    await expect(admin.locator(".ops-stop-meta > details > summary").filter({ hasText: `Transferir o reprogramar #${setup.order_ids[2]}` })).toHaveCount(1)
    await admin.locator(".ops-stop-meta > summary").click()
    await admin.getByText(`Transferir o reprogramar #${setup.order_ids[2]}`).click()
    const reprogram = admin.locator('[data-operations-edit="dispatch"]')
    await reprogram.locator("select").first().selectOption("reschedule")
    const tomorrow = new Date(`${setup.date}T12:00:00Z`)
    tomorrow.setUTCDate(tomorrow.getUTCDate() + 1)
    await reprogram.locator('input[type="date"]').fill(tomorrow.toISOString().slice(0, 10))
    await reprogram.locator("textarea").fill("Entregar mañana")
    await reprogram.getByRole("button", { name: "Confirmar cambio", exact: true }).click()
    await expect(admin.locator('[data-operations-target="status"]')).toContainText("Cambio confirmado")
    await ready(page)
    await forceSync(page)
    await expect(page.locator(`.delivery-item[data-visit-id="${data.visit_ids[2]}"]`)).toHaveCount(0)
    await expect(page.locator('[data-repartidor-target="pauseStatus"]')).toHaveText("PAUSA LOCAL")
    expect(fixture("inspect", data.company_id).operations).toEqual([])
    // A downloaded fragment cannot reactivate an old account using the stale
    // authentication metadata of its original document.
    await page.evaluate(async () => {
      const root = document.querySelector('[data-controller~="repartidor"]')
      const fragment = root.outerHTML
      const imports = JSON.parse(document.querySelector('script[type="importmap"]').textContent).imports
      const { OfflineStore } = await import(imports["offline/store"])
      const store = new OfflineStore()
      await store.activate("999:999")
      root.outerHTML = fragment
    })
    await expect(page.locator('[data-controller~="repartidor"]')).toContainText("La cuenta está bloqueada")
    expect(await page.evaluate(async () => {
      const imports = JSON.parse(document.querySelector('script[type="importmap"]').textContent).imports
      const { OfflineStore } = await import(imports["offline/store"])
      return new OfflineStore().active()
    })).toBe("999:999")
  } finally {
    await adminContext.close()
    fixture("cleanup", data.company_id)
  }
})
