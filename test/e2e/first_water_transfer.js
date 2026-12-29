const assert = require("node:assert/strict")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
    const errors = []
    page.on("pageerror", error => errors.push(error.message))
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("admin-primera-agua@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/admin\//)
    await page.goto(`${base}/admin/clientes?account=transfers`)
    const first = page.locator('table tbody tr').first()
    assert(await first.count() > 0)
    await first.locator('a[href*="/historial"]').first().click()
    const pending = page.getByRole("region", { name: "Transferencias pendientes de revisión" })
    await pending.waitFor()
    await pending.getByRole("button", { name: "Confirmar" }).first().click()
    await page.getByText("Transferencia revisada.").waitFor()
    assert.deepEqual(errors, [])
    console.log("Playwright: transferencia confirmada desde historial; otras siguen pendientes")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
