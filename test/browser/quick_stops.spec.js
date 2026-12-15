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

async function managerLogin(page, email, password) {
  await page.goto("/session/new")
  await page.locator('[name="email_address"]').fill(email)
  await page.locator('[name="password"]').fill(password)
  await page.getByRole("button", { name: "Ingresar" }).click()
  await page.waitForURL(url => url.pathname === "/admin")
}

test("Planificar agrega una visita sin mercadería desde el selector v2 y la mantiene libre hasta publicarla", async ({ page }) => {
  const account = fixture("create"), manager = fixture("operations", account.company_id)
  const tomorrow = new Date(`${manager.date}T12:00:00Z`)
  tomorrow.setUTCDate(tomorrow.getUTCDate() + 1)
  try {
    await managerLogin(page, manager.manager_email, account.password)
    await page.goto(`/admin/planificar-rutas?date=${tomorrow.toISOString().slice(0, 10)}`)
    await page.getByRole("button", { name: "Agregar parada" }).first().click()
    const modal = page.locator("#orderModal")
    await expect(modal).toBeVisible()
    await modal.getByRole("combobox", { name: "Cliente" }).fill("Offline Test Customer")
    await modal.getByRole("option", { name: /Offline Test Customer/ }).click()
    await modal.getByLabel("Tipo de parada").selectOption("visit")
    await expect(modal.locator("#goods")).toBeHidden()
    await modal.getByRole("button", { name: /Guardar para el/ }).click()
    await expect(modal).toBeHidden()
    await expect(page.locator(".planning-stop")).toContainText("Offline Test Customer")
    await expect(page.locator(".planning-stop")).toContainText("Visita")
    await expect(page.locator(".planning-published")).toBeHidden()
  } finally { fixture("cleanup", account.company_id) }
})

test("Cargar pedido v2 edita cantidades y nota de una fecha sin abrir Planificar", async ({ page }) => {
  const account = fixture("create"), manager = fixture("operations", account.company_id)
  const data = fixture("quick_review", account.company_id)
  try {
    await managerLogin(page, manager.manager_email, account.password)
    await page.goto("/admin/clientes")
    await page.locator("#dirQuery").fill("Pedido puntual revisión")
    await page.locator(".dirRow").filter({ hasText: "Pedido puntual revisión" }).getByRole("link", { name: "Cargar pedido" }).click()
    const modal = page.locator("#modal")
    await expect(modal).toBeVisible()
    await modal.locator("#oDate").fill(data.date)
    await expect(modal.locator("#goodList .goodRow")).toHaveCount(2)
    await expect(modal.locator("#oNotes")).toHaveValue("Ingresar por el portón")
    await modal.getByRole("button", { name: "Agregar producto" }).click()
    await modal.locator("#goodList .goodRow").last().locator(".gname").fill("Gaseosa")
    await modal.locator("#goodList .goodRow").last().locator(".gqty").fill("1")
    await modal.getByRole("button", { name: /Guardar para el/ }).click()
    await expect(page).toHaveURL(/\/admin\/clientes\?pedido_guardado=1/)
    const order = fixture("quick_review_inspect", account.company_id).orders.find(row => row.customer === "Pedido puntual revisión")
    expect(order.notes).toBe("Ingresar por el portón")
    expect(order.items).toEqual([["Agua", 3], ["Leche", 2], ["Gaseosa", 1]])
  } finally { fixture("cleanup", account.company_id) }
})

test("el selector v2 distingue clientes homónimos y excluye inactivos", async ({ page }) => {
  const account = fixture("create"), manager = fixture("operations", account.company_id)
  const data = fixture("quick_customer_picker", account.company_id)
  try {
    await managerLogin(page, manager.manager_email, account.password)
    await page.goto("/admin/clientes")
    await page.locator(".dirRow").first().getByRole("link", { name: "Cargar pedido" }).click()
    const modal = page.locator("#modal")
    await modal.getByRole("button", { name: "Limpiar cliente" }).click()
    await modal.getByRole("combobox", { name: "Cliente" }).fill("Autoservicio del Barrio")
    await expect(modal.getByRole("option", { name: /Autoservicio del Barrio/ })).toHaveCount(2)
    await modal.getByRole("option", { name: /Alsina 421/ }).click()
    await expect(modal.locator("#cid")).not.toHaveValue(String(data.selected_id))
    await expect(modal.locator("#qaddr")).toContainText("Alsina 421")
    await modal.getByRole("button", { name: "Limpiar cliente" }).click()
    await modal.getByRole("combobox", { name: "Cliente" }).fill("Almacén inactivo")
    await expect(modal.locator("#options")).toContainText("Sin coincidencias")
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
    await page.getByRole("button", { name: "Iniciar vuelta" }).click()
    await expect(page.getByRole("button", { name: "Iniciar vuelta" })).not.toBeVisible()
    await context.setOffline(true)
    await page.locator('[data-repartidor-target="nav"][data-tab="deliveries"]').click()
    await page.locator(`.delivery-item[data-visit-id="${visit.visit_id}"]`).click()
    const dialog = page.locator(`#visit-${visit.visit_id}`)
    await expect(dialog).toContainText("Esta visita no lleva mercadería")
    await expect(dialog.locator('[name="visit[items][][delivered_quantity]"]')).toHaveCount(0)
    await dialog.getByLabel("Confirmo que los datos de esta visita son correctos.").check()
    await dialog.getByRole("button", { name: "Guardar visita" }).click()
    await expect(dialog).not.toBeVisible()
    await context.setOffline(false)
    await syncNow(page)
    await expect.poll(() => fixture("quick_visit_inspect", account.company_id), { timeout: 30000 }).toMatchObject({
      order_status: "completed", fulfillment: "no_merchandise", visit_status: "completed", sync_statuses: ["synced"]
    })
  } finally {
    await context.setOffline(false)
    fixture("cleanup", account.company_id)
  }
})
