import { test, expect } from "./playwright_test.js"
import { execFileSync } from "node:child_process"
import { mkdirSync } from "node:fs"
import { chooseOrders, save, review, publish } from "./planning_test_helpers.js"

mkdirSync("tmp/interface_comparison", { recursive: true })

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

async function login(page, email, password) {
  await page.goto("/session/new")
  await page.locator('[name="email_address"]').fill(email)
  await page.locator('[name="password"]').fill(password)
  await page.getByRole("button", { name: "Ingresar" }).click()
  await page.waitForURL(url => url.pathname === "/admin")
}

test("el editor y Mapa comparten selección; publicar abre la ruta en Seguimiento", async ({ page }) => {
  const account = fixture("create"), manager = fixture("operations", account.company_id), planning = fixture("daily_planning", account.company_id)
  try {
    await login(page, manager.manager_email, account.password)
    await page.goto(`/admin/planificar-rutas?date=${planning.date}`)
    await chooseOrders(page, [planning.order_ids[0], planning.order_ids[2]])
    await page.locator(".v2-planning .listTab button").click()
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    await page.locator(".planning-mobile-back").click()
    await expect(page.locator(".planning-stop")).toHaveCount(2)
    await page.locator("#planning-driver").selectOption(String(manager.replacement_id))
    await save(page)
    const runId = new URL(page.url()).searchParams.get("run_id")
    await page.getByLabel("Opciones de Offline Test Customer").click()
    await page.getByRole("button", { name: "Bajar una posición" }).click()
    await expect(page.locator(".planning-stop").first()).toContainText("Sin coordenadas")
    await review(page)
    await publish(page)
    const follow = page.locator(".planning-published").getByRole("link", { name: /Ver seguimiento/ })
    await expect(follow).toHaveCount(1)
    await follow.click()
    await expect(page).toHaveURL(new RegExp(`/admin/operaciones\\?date=.*run_id=${runId}`))
    await expect(page.locator(`.operations-run[data-run-id="${runId}"]`)).toHaveCount(1)
    await expect(page.locator(".operations-detail")).toBeVisible()
    await expect(page.locator(".operations-progress")).toContainText("0 de")
    await expect(page.locator(".operations-detail")).toContainText("Sin vehículo")
  } finally { fixture("cleanup", account.company_id) }
})

test("una incidencia confirmada permite reprogramar y seguir el nuevo pedido", async ({ page }) => {
  test.setTimeout(120000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const incident = fixture("follow_up_incident", account.company_id)
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, manager.manager_email, account.password)
    await page.goto(`/admin/operaciones?date=${incident.date}`)
    await expect(page.locator(".operations-run")).toHaveCount(3)
    await page.locator("#operations-incidents summary").click()
    await page.locator("#operations-incidents").getByRole("button", { name: "Ver parada" }).click()
    await expect(page.locator(".ops-detail-stops .cardStop.selected")).toContainText("Mercado Sur")
    await page.screenshot({ path: "tmp/interface_comparison/rails_fixture_watch_incident_desktop.png" })
    await expect(page.locator(".operations-progress")).toContainText("1 de 4 paradas con resultado")
    await page.getByText(`Reprogramar para mañana · #${incident.order_id}`).click()
    await page.locator('.ops-stop-detail textarea[name="reason"]').fill("Local cerrado; acordado para mañana")
    page.once("dialog", dialog => dialog.accept())
    await page.getByRole("button", { name: "Confirmar reprogramación" }).click()
    await expect(page.getByRole("link", { name: /Ver pedido/ })).toBeVisible()
    await page.getByRole("link", { name: /Ver pedido/ }).click()
    await expect(page).toHaveURL(/\/admin\/entregas\/\d+/)
    await page.goto(`/admin/planificar-rutas?date=${incident.tomorrow}`)
    await expect(page.locator(".planning-stop")).toContainText("Mercado Sur")
    await page.goto(`/admin/operaciones?date=${incident.date}`)
    await expect(page.locator("#operations-incidents summary")).toContainText("1 incidencia")
  } finally { fixture("cleanup", account.company_id) }
})

test("la fecha completamente publicada muestra un solo paso a Seguimiento", async ({ page }) => {
  test.setTimeout(90000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  try {
    await login(page, manager.manager_email, account.password)
    await page.goto(`/admin/planificar-rutas?date=${manager.date}`)
    await expect(page.getByRole("heading", { name: "Todo está asignado" })).toBeVisible()
    await expect(page.locator(".planning-editor-footer")).toBeHidden()
    await expect(page.locator(".planning-stop")).toHaveCount(0)
    await expect(page.getByRole("link", { name: /^Ver seguimiento/ })).toHaveCount(1)
    await page.screenshot({ path: "tmp/interface_comparison/rails_fixture_plan_assigned_desktop.png" })
    for (const [width, height] of [[1440, 900], [1280, 720], [390, 844]]) {
      await page.setViewportSize({ width, height })
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
      await expect(page.getByRole("link", { name: /^Ver seguimiento/ })).toBeVisible()
      if (width === 390) await page.screenshot({ path: "tmp/interface_comparison/rails_fixture_plan_assigned_mobile.png" })
    }
  } finally { fixture("cleanup", account.company_id) }
})

test("publicar el último borrador deja un solo enlace a la ruta recién publicada", async ({ page }) => {
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const draft = fixture("planning_last_draft", account.company_id)
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, manager.manager_email, account.password)
    await page.goto(`/admin/planificar-rutas?date=${draft.date}`)
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await page.locator("#planning-driver").selectOption(String(manager.replacement_id))
    await save(page)
    await review(page)
    await publish(page)
    await expect(page.locator(".planning-published").getByRole("heading", { name: "Ruta publicada" })).toBeVisible()
    await expect(page.getByRole("link", { name: /^Ver seguimiento/ })).toHaveCount(1)
    await page.getByRole("link", { name: /^Ver seguimiento/ }).click()
    await expect(page).toHaveURL(new RegExp(`/admin/operaciones\\?date=${draft.date}.*run_id=${draft.run_id}`))
    await expect(page.locator(`.operations-run[data-run-id="${draft.run_id}"]`)).toHaveCount(1)
    await expect(page.locator(".operations-detail")).toBeVisible()
    await expect(page.locator(".operations-detail")).toContainText("Último borrador")
  } finally { fixture("cleanup", account.company_id) }
})
