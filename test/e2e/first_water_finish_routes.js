const assert = require("node:assert/strict")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  try {
    for (const number of [ 1, 2 ]) {
      const context = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })
      const page = await context.newPage()
      await page.goto(`${base}/ingresar`)
      await page.locator('input[name="email_address"]').fill(`repartidor${number}-primera-agua@test.local`)
      await page.locator('input[name="password"]').fill("Password123!")
      await page.locator('input[type="submit"]').click()
      await page.waitForURL(/\/repartidor\//)
      await page.waitForFunction(() => {
        const root = document.querySelector('[data-controller="driver-pwa"]')
        const controller = root && window.Stimulus?.getControllerForElementAndIdentifier(root, "driver-pwa")
        return controller?.snapshot?.routes?.length > 0
      })
      const statuses = await page.evaluate(() => {
        const root = document.querySelector('[data-controller="driver-pwa"]')
        return window.Stimulus.getControllerForElementAndIdentifier(root, "driver-pwa").snapshot.routes.map(route => route.status)
      })
      assert(statuses.every(status => status === "completed"), `Rutas del repartidor ${number}: ${statuses}`)
      assert.equal(await page.getByRole("button", { name: "Finalizar ruta" }).count(), 0)
      await context.close()
    }
    console.log("Playwright móvil: dos rutas finalizadas automáticamente al cerrar la última visita")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
