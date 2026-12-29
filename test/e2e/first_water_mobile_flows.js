const assert = require("node:assert/strict")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  try {
    const context = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })
    let page = await context.newPage()
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("repartidor1-primera-agua@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/repartidor\//)
    await page.getByRole("button", { name: /Cliente ficticio 009/ }).first().waitFor()
    const offlineUrl = page.url()
    await context.setOffline(true)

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

    await open("Cliente ficticio 009", "Registrar venta")
    await page.locator('dialog[open] [data-driver-pwa-target="waterCash"]').fill("4500")
    await save()
    await open("Cliente ficticio 029", "Registrar venta")
    await page.locator('dialog[open] [aria-label="Retirados Bidón ficticio"]').fill("6")
    await page.locator('dialog[open] [data-driver-pwa-target="waterCash"]').fill("2200")
    await page.locator('dialog[open] [data-driver-pwa-target="waterTransfer"]').fill("2200")
    await page.locator('dialog[open] [data-driver-pwa-target="waterTransferReference"]').fill("Transferencia ficticia")
    await save()
    await open("Cliente ficticio 049", "No atendió / Otro motivo")
    await save()
    assert.match(await page.locator("body").innerText(), /Sin confirmar \(3\)/)

    await page.close()
    page = await context.newPage()
    await page.goto(offlineUrl)
    await page.getByText("Sin confirmar (3)").waitFor({ timeout: 20000 })
    await page.getByLabel("Mostrar realizadas").check()
    for (const name of [ "009", "029", "049" ]) await page.getByText(`Cliente ficticio ${name}`).first().waitFor()
    await context.setOffline(false)
    await page.evaluate(() => window.dispatchEvent(new Event("online")))
    await page.getByText("Al día").waitFor({ timeout: 30000 })
    await page.reload()
    assert.doesNotMatch(await page.locator("body").innerText(), /Sin confirmar \([1-9]/)
    console.log("Playwright móvil: venta en efectivo, venta mixta con envases y cliente ausente; tres cierres offline persistidos y sincronizados")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
