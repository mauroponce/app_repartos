const assert = require("node:assert/strict")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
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
    await page.getByRole("button", { name: /Cliente ficticio 069/ }).first().waitFor()

    async function open(name, action) {
      await page.getByRole("button", { name: new RegExp(name) }).first().click()
      await page.locator(".driver-detail-sheet").getByRole("button", { name: action }).click()
    }
    async function save() {
      await page.locator('dialog[open] [data-driver-pwa-target="closureSubmit"]').click()
      await page.locator("dialog[open]").waitFor({ state: "hidden" })
      const back = page.locator("[data-driver-detail-backdrop] [aria-label='Volver']")
      if (await back.isVisible()) await back.click()
    }

    if (!process.env.RUTAHOY_E2E_CONTINUE) {
      await open("Cliente ficticio 039", "Registrar venta")
      await page.locator('dialog[open] [data-driver-pwa-target="statusInput"]').selectOption("partially_delivered")
      await page.locator('dialog[open] [aria-label="Entregados Agua descartable ficticia"]').fill("2")
      await page.locator('dialog[open] [aria-label="Pendientes Agua descartable ficticia"]').fill("1")
      const partialDate = await page.locator('dialog[open] [data-driver-pwa-target="rescheduleDate"]').getAttribute("min")
      await page.locator('dialog[open] [data-driver-pwa-target="rescheduleDate"]').fill(partialDate)
      await page.locator('dialog[open] [data-driver-pwa-target="waterCash"]').fill("3000")
      await save()

      await page.getByRole("button", { name: /Cliente ficticio 059/ }).first().click()
      await page.locator(".driver-detail-sheet").getByRole("button", { name: "Volver más tarde" }).click()
      await page.getByText(/Volver más tarde/).first().waitFor()
      const back = page.locator("[data-driver-detail-backdrop] [aria-label='Volver']")
      if (await back.isVisible()) await back.click()
    }
    await open("Cliente ficticio 059", "No necesitaba agua")
    await save()

    await open("Cliente ficticio 069", "No atendió / Otro motivo")
    await page.locator('dialog[open] [data-driver-pwa-target="statusInput"]').selectOption("rescheduled")
    const date = await page.locator('dialog[open] [data-driver-pwa-target="rescheduleDate"]').getAttribute("min")
    await page.locator('dialog[open] [data-driver-pwa-target="rescheduleDate"]').fill(date)
    await save()

    await open("Cliente ficticio 079", "No necesitaba agua")
    await save()
    await page.locator('[data-driver-pwa-target="pendingBadge"]').getByText("Al día").waitFor({ timeout: 30000 })
    await page.reload()
    await page.getByLabel("Mostrar realizadas").check()
    for (const name of [ "039", "059", "069", "079" ]) await page.getByText(`Cliente ficticio ${name}`).first().waitFor()
    console.log("Playwright móvil: entrega parcial, repaso, reprogramación y visita sin compra sincronizados")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
