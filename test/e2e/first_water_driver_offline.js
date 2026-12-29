const assert = require("node:assert/strict")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  const errors = []
  try {
    const context = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })
    let page = await context.newPage()
    page.on("pageerror", error => errors.push(error.message))
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("repartidor1-primera-agua@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/repartidor\//)
    await page.getByRole("button", { name: /Cliente ficticio 001/ }).first().click()
    await page.locator(".driver-detail-sheet").getByRole("button", { name: "No necesitaba agua" }).click()
    await context.setOffline(true)
    await page.locator('dialog[open] [data-driver-pwa-target="closureSubmit"]').click()
    await page.locator('dialog[open]').waitFor({ state: "hidden" })
    assert.match(await page.locator("body").innerText(), /Sin confirmar|Pendiente|Sin conexión/)
    const offlineUrl = page.url()
    await page.close()
    page = await context.newPage()
    page.on("pageerror", error => errors.push(error.message))
    await page.goto(offlineUrl)
    await page.getByLabel("Mostrar realizadas").check()
    await page.getByText("Cliente ficticio 001").first().waitFor({ timeout: 20000 })
    assert.match(await page.locator("body").innerText(), /Cliente ficticio 001/)
    assert.match(await page.locator("body").innerText(), /Sin confirmar|Pendiente|Sin conexión/)
    await context.setOffline(false)
    await page.evaluate(() => window.dispatchEvent(new Event("online")))
    await page.getByText("Al día").waitFor({ timeout: 20000 })
    assert.deepEqual(errors, [])
    console.log("Playwright móvil: cierre sin compra offline y sincronización completados")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
