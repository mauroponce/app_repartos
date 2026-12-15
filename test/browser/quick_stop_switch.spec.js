import { test, expect } from "./playwright_test.js"
import { fixture, login } from "./planning_test_helpers.js"

async function openOrder(page, name) {
  await page.goto("/admin/clientes")
  await page.locator("#dirQuery").fill(name)
  await page.locator(".dirRow").filter({ hasText: name }).getByRole("link", { name: "Cargar pedido" }).click()
  const modal = page.locator("#modal")
  await expect(modal).toBeVisible()
  return modal
}

async function selectCustomer(modal, name) {
  await modal.getByRole("button", { name: "Desplegar clientes" }).click()
  await modal.getByRole("combobox", { name: "Cliente" }).fill(name)
  await modal.getByRole("option", { name: new RegExp(name) }).click()
}

test("Cargar pedido v2 separa el historial de dos clientes y bloquea la fecha asignada", async ({ page }) => {
  const account = fixture("create"), manager = fixture("operations", account.company_id)
  const data = fixture("quick_switch", account.company_id)
  try {
    await login(page, manager.manager_email, account.password)
    const modal = await openOrder(page, "Cliente A revisión")
    await modal.locator("#oDate").fill(data.date)
    await expect(modal.locator("#goodList .goodRow")).toHaveCount(2)
    await expect(modal.locator("#oNotes")).toHaveValue("Ingresar por el portón")
    await selectCustomer(modal, "Cliente B asignado")
    await expect(modal.locator("#obligation")).toContainText("asignada")
    await expect(modal.getByRole("button", { name: /Guardar para el/ })).toBeDisabled()
    await selectCustomer(modal, "Cliente A revisión")
    await expect(modal.locator("#goodList .goodRow")).toHaveCount(2)
    await expect(modal.locator("#oNotes")).toHaveValue("Ingresar por el portón")
    expect(fixture("quick_switch_inspect", account.company_id).orders.find(row => row.customer === "Cliente A revisión").items)
      .toEqual([["Agua", 3], ["Leche", 2]])
  } finally { fixture("cleanup", account.company_id) }
})

test("Cargar pedido v2 guarda una visita libre en otra fecha sin tocar el pedido existente", async ({ page }) => {
  const account = fixture("create"), manager = fixture("operations", account.company_id)
  const data = fixture("quick_switch", account.company_id)
  try {
    await page.setViewportSize({ width: 390, height: 844 })
    await login(page, manager.manager_email, account.password)
    const modal = await openOrder(page, "Cliente C libre")
    await modal.locator("#oDate").fill(data.next_date)
    await expect(modal.locator("#obligation")).toBeEmpty()
    await modal.getByLabel("Tipo de parada").selectOption("visit")
    await modal.locator("#oNotes").fill("Tocar timbre")
    await modal.getByRole("button", { name: /Guardar para el/ }).click()
    await expect(page).toHaveURL(/\/admin\/clientes\?pedido_guardado=1/)
    const orders = fixture("quick_switch_inspect", account.company_id).orders
    expect(orders.find(row => row.customer === "Cliente C libre" && row.date === data.next_date)).toMatchObject({ kind: "visit", notes: "Tocar timbre", items: [] })
    expect(orders.find(row => row.customer === "Cliente A revisión").items).toEqual([["Agua", 3], ["Leche", 2]])
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
  } finally { fixture("cleanup", account.company_id) }
})
