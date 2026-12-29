const assert = require("node:assert/strict")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const from = Number(process.env.RUTAHOY_E2E_FROM || 1)
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  try {
    const context = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })
    const page = await context.newPage()
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("repartidor1-primera-agua@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/repartidor\//)
    await page.getByRole("button", { name: /Cliente ficticio 017/ }).first().waitFor()

    async function selectCustomer(dialog, searchTarget, name) {
      await dialog.locator(`[data-driver-pwa-target="${searchTarget}"]`).fill(name)
      await dialog.getByRole("button", { name: new RegExp(name) }).click()
    }
    async function opportunity(mode, name) {
      await page.getByRole("button", { name: /Nuevo pedido/ }).first().click()
      const dialog = page.locator('dialog[data-driver-pwa-target="opportunityDialog"][open]')
      if (mode === "sale") await dialog.getByRole("button", { name: "Entregar ahora" }).click()
      await selectCustomer(dialog, "opportunitySearch", name)
      return dialog
    }

    if (from <= 1) {
      const dialog = await opportunity("order", "Cliente ficticio 091")
      await dialog.getByLabel("Cantidad de Agua 20 L ficticia").fill("1")
      const today = await dialog.locator('[data-driver-pwa-target="opportunityDate"]').inputValue()
      const tomorrow = new Date(Date.parse(`${today}T00:00:00Z`) + 86400000).toISOString().slice(0, 10)
      await dialog.locator('[data-driver-pwa-target="opportunityDate"]').fill(tomorrow)
      await dialog.locator('[data-driver-pwa-target="opportunitySubmit"]').click()
      await dialog.waitFor({ state: "hidden" })
    }

    if (from <= 2) {
      const dialog = await opportunity("sale", "Cliente ficticio 092")
      await dialog.getByLabel("Cantidad de Agua 20 L ficticia").fill("1")
      await dialog.locator('[data-driver-pwa-target="opportunityCash"]').fill("5000")
      await dialog.locator('[data-driver-pwa-target="opportunitySubmit"]').click()
      await dialog.waitFor({ state: "hidden" })
    }

    if (from <= 3) {
      await page.getByText("Acciones rápidas").first().click()
      await page.getByRole("button", { name: "Registrar cobro" }).first().click()
      const dialog = page.locator('dialog[data-driver-pwa-target="collectionDialog"][open]')
      await selectCustomer(dialog, "collectionSearch", "Cliente ficticio 002")
      await dialog.locator('[data-driver-pwa-target="collectionCash"]').fill("500")
      await dialog.locator('[data-driver-pwa-target="collectionSubmit"]').click()
      await dialog.waitFor({ state: "hidden" })
    }

    if (from <= 4) {
      await page.getByRole("button", { name: /Nuevo pedido/ }).first().click()
      await page.locator('dialog[data-driver-pwa-target="opportunityDialog"][open]').getByRole("button", { name: "+ Nuevo cliente" }).click()
      const dialog = page.locator('dialog[data-driver-pwa-target="newCustomerDialog"][open]')
      await dialog.locator('[data-driver-pwa-target="newCustomerName"]').fill("Cliente móvil ficticio 101")
      await dialog.locator('[data-driver-pwa-target="newCustomerStreet"]').fill("Calle ficticia móvil")
      await dialog.locator('[data-driver-pwa-target="newCustomerNumber"]').fill("101")
      await dialog.locator('[data-driver-pwa-target="newCustomerLocality"]').selectOption({ index: 1 })
      await dialog.locator('[data-driver-pwa-target="newCustomerSubmit"]').click()
      await dialog.getByText("Cliente móvil ficticio 101").waitFor()
      await dialog.getByRole("button", { name: "Finalizar" }).click()
    }

    await page.locator('[data-driver-pwa-target="pendingBadge"]').getByText("Al día").waitFor({ timeout: 30000 })
    console.log("Playwright móvil: pedido futuro, venta espontánea, cobro independiente y alta de cliente sincronizados")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
