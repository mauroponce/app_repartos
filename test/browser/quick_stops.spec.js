import { test, expect } from "@playwright/test"
import { execFileSync } from "node:child_process"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

test("quick stop creates a customer and a no merchandise visit in a draft without leaving the planner", async ({ page }) => {
  test.setTimeout(120000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  try {
    await page.route("https://photon.komoot.io/api/**", route => route.abort("failed"))
    await page.setViewportSize({ width: 1440, height: 900 })
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(manager.manager_email)
    await page.locator('[name="password"]').fill(account.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL(url => url.pathname === "/admin")
    await page.goto("/admin/planificar-rutas")
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    await page.getByRole("button", { name: "Agregar parada" }).click()
    const panel = page.locator(".quick-stop-panel")
    await expect(panel).toBeVisible()
    await panel.getByRole("button", { name: "Crear cliente nuevo" }).click()
    await panel.locator('[name="quick_stop[customer][name]"]').fill("Kiosco de prueba rápida")
    await panel.locator('[name="quick_stop[customer][address]"]').fill("Calle Nueva 321")
    await panel.locator('[name="quick_stop[customer][city]"]').fill("Adrogué")
    await panel.locator('[data-quick-stop-target="addressQuery"]').fill("Calle Nueva 321 Adrogué")
    await expect(panel.locator('[data-quick-stop-target="locationStatus"]')).toContainText("Podés guardar con ubicación pendiente")
    await panel.getByRole("button", { name: "Continuar" }).click()
    await panel.getByLabel("Visita sin mercadería").check()
    await panel.getByRole("button", { name: "Continuar" }).click()
    await panel.getByRole("button", { name: "Continuar" }).click()
    await panel.getByLabel("Crear una hoja nueva en borrador").check()
    await panel.getByRole("button", { name: "Guardar parada" }).click()
    await expect(page).toHaveURL(/\/admin\/planificar-rutas\?date=/)
    await expect(page.locator(".daily-planning-run").last()).toContainText("1 visitas sin mercadería")
    await expect(page.locator(".daily-planning-run").last()).toContainText("Kiosco de prueba rápida")
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    await expect(page.locator(".daily-planning-run").last()).toContainText("No calculado")
  } finally { fixture("cleanup", account.company_id) }
})

test("quick stop verifies a new customer on Leaflet and adds a delivery to a draft", async ({ page }) => {
  test.setTimeout(120000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  try {
    await page.route("https://photon.komoot.io/api/**", route => route.fulfill({ json: { features: [{
      geometry: { type: "Point", coordinates: [-58.35, -34.8] },
      properties: { street: "Mitre", housenumber: "234", city: "Adrogué", countrycode: "ar" }
    }] } }))
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(manager.manager_email)
    await page.locator('[name="password"]').fill(account.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL(url => url.pathname === "/admin")
    await page.goto("/admin/planificar-rutas")
    await page.getByRole("button", { name: "Agregar parada" }).click()
    const panel = page.locator(".quick-stop-panel")
    await panel.getByRole("button", { name: "Crear cliente nuevo" }).click()
    await panel.locator('[name="quick_stop[customer][name]"]').fill("Almacén con mapa")
    await panel.locator('[name="quick_stop[customer][address]"]').fill("Mitre 234")
    await panel.locator('[name="quick_stop[customer][city]"]').fill("Adrogué")
    await panel.locator('[data-quick-stop-target="addressQuery"]').fill("Mitre 234 Adrogué")
    await panel.locator('[data-quick-stop-target="addressResults"] button').first().click()
    await expect(page.locator('.leaflet-marker-icon[title="Ubicación propuesta; arrastrá para ajustar"]')).toHaveCount(1)
    await panel.getByRole("button", { name: "Continuar" }).click()
    await panel.locator('[name="quick_stop[items][][description]"]').first().fill("Caja de prueba")
    await panel.locator('[name="quick_stop[items][][quantity]"]').first().fill("2")
    await panel.getByRole("button", { name: "Continuar" }).click()
    await panel.getByRole("button", { name: "Continuar" }).click()
    await panel.getByLabel("Crear una hoja nueva en borrador").check()
    await panel.getByRole("button", { name: "Guardar parada" }).click()
    await expect(page.locator(".daily-planning-run").last()).toContainText("Almacén con mapa")
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    await expect(page.locator(".daily-planning-run").last()).toContainText("1 entregas")
  } finally { fixture("cleanup", account.company_id) }
})

test("quick stop reuses a customer and creates a Tuesday Thursday delivery rule", async ({ page }) => {
  test.setTimeout(120000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  try {
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(manager.manager_email)
    await page.locator('[name="password"]').fill(account.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL(url => url.pathname === "/admin")
    await page.goto("/admin/planificar-rutas")
    await page.getByRole("button", { name: "Agregar parada" }).click()
    const panel = page.locator(".quick-stop-panel")
    await panel.locator('[data-quick-stop-target="customerQuery"]').fill("Offline Test")
    await panel.locator(".quick-stop-choice").first().click()
    await panel.locator('[name="quick_stop[items][][description]"]').first().fill("Caja de prueba")
    await panel.locator('[name="quick_stop[items][][unit]"]').first().selectOption("box")
    await panel.locator('[name="quick_stop[items][][quantity]"]').first().fill("2")
    await panel.getByRole("button", { name: "Continuar" }).click()
    const starting = await panel.locator('[name="quick_stop[scheduled_date]"]').inputValue()
    const tuesday = new Date(`${starting}T12:00:00Z`)
    while (tuesday.getUTCDay() !== 2) tuesday.setUTCDate(tuesday.getUTCDate() + 1)
    const date = tuesday.toISOString().slice(0, 10)
    const future = fixture("quick_future_draft", `${account.company_id}:${date}`)
    await panel.locator('[name="quick_stop[scheduled_date]"]').fill(date)
    await panel.locator('[name="quick_stop[recurring]"]').check()
    await panel.locator('[name="quick_stop[weekdays][]"][value="2"]').check()
    await panel.locator('[name="quick_stop[weekdays][]"][value="4"]').check()
    await panel.getByRole("button", { name: "Continuar" }).click()
    await panel.getByLabel(`Agregar a ${future.name}`).check()
    await panel.getByRole("button", { name: "Guardar parada" }).click()
    await expect(page).toHaveURL(new RegExp(`date=${date}`))
    await expect(page.locator(".daily-planning-run")).toContainText("Offline Test Customer")
    await expect(page.locator(".daily-planning-run")).toContainText("Borrador futuro")
    await expect(page.locator(".daily-planning-run")).toContainText("1 entregas")
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
  } finally { fixture("cleanup", account.company_id) }
})

test("a no merchandise visit reaches the driver only after publication and syncs offline", async ({ page, context }) => {
  test.setTimeout(120000)
  const account = fixture("create")
  fixture("operations", account.company_id)
  const visit = fixture("quick_visit_setup", account.company_id)
  try {
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(visit.driver_email)
    await page.locator('[name="password"]').fill(account.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL("**/repartidor")
    await page.goto(`/repartidor?run_id=${visit.run_id}`)
    await expect(page.locator('[data-repartidor-target="syncStatus"]')).toContainText("Datos descargados", { timeout: 30000 })
    await page.getByRole("button", { name: "Iniciar recorrido" }).click()
    await expect(page.getByRole("button", { name: "Iniciar recorrido" })).toBeDisabled()
    await context.setOffline(true)
    await page.locator('[data-repartidor-target="nav"][data-tab="deliveries"]').click()
    await page.locator(`.delivery-item[data-visit-id="${visit.visit_id}"]`).click()
    const dialog = page.locator(`#visit-${visit.visit_id}`)
    await expect(dialog).toContainText("Esta visita no lleva mercadería")
    await expect(dialog.locator('[name="visit[items][][delivered_quantity]"]')).toHaveCount(0)
    await dialog.locator('input[type="checkbox"]').check()
    await dialog.getByRole("button", { name: "Guardar visita" }).click()
    await expect(dialog).not.toBeVisible()
    await context.setOffline(false)
    await page.getByRole("button", { name: "Sincronizar ahora" }).click()
    await expect.poll(() => fixture("quick_visit_inspect", account.company_id), { timeout: 30000 }).toMatchObject({
      order_status: "completed", fulfillment: "no_merchandise", visit_status: "completed", sync_statuses: ["synced"]
    })
  } finally {
    await context.setOffline(false)
    fixture("cleanup", account.company_id)
  }
})
