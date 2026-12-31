const assert = require("node:assert/strict")
const fs = require("node:fs")
const { chromium } = require("playwright")

const base = process.env.RUTAHOY_E2E_BASE_URL
assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
const output = "tmp/simplification-screenshots"
fs.mkdirSync(output, { recursive: true })

async function run() {
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  try {
    const page = await browser.newPage({ viewport: { width: 375, height: 812 } })
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("visual-driver@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/repartidor\//)
    await page.locator('button[data-section="add"]:not([hidden])').waitFor()
    await page.waitForTimeout(1500)
    await page.locator('button[data-section="add"]').click()
    await page.locator('button[data-add-action="customer"]').click()
    const dialog = page.locator('[data-driver-pwa-target="newCustomerDialog"]')
    await dialog.locator('[data-new-customer-schedule-choice] summary').click()
    await dialog.locator('[data-new-customer-weekday][value="1"]').check()
    await dialog.locator('[data-new-customer-weekday][value="4"]').check()
    await dialog.locator('[data-new-customer-driver]').selectOption({ label: "Otra repartidora visual" })
    await dialog.locator('[data-driver-pwa-target="newCustomerStreet"]').fill("Calle recurrente visual")
    await dialog.locator('[data-driver-pwa-target="newCustomerNumber"]').fill("55")
    await page.screenshot({ path: `${output}/recurrencia-375.png` })
    await page.setViewportSize({ width: 320, height: 720 })
    await page.screenshot({ path: `${output}/recurrencia-320.png` })
    await page.setViewportSize({ width: 375, height: 812 })
    await page.context().setOffline(true)
    await dialog.locator('[data-driver-pwa-target="newCustomerSubmit"]').click()
    await dialog.getByText("2 días recurrentes guardados").waitFor()
    await page.screenshot({ path: `${output}/recurrencia-offline-375.png` })
    await page.context().setOffline(false)
    console.log(`Playwright: recurrencia en ${output}`)
  } finally {
    await browser.close()
  }
}

run().catch((error) => { console.error(error); process.exitCode = 1 })
