const assert = require("node:assert/strict")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("admin-primera-agua@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/admin\//)
    await page.goto(`${base}/admin/operaciones-repartidor`)
    assert.match(await page.locator("body").innerText(), /Cliente ficticio 053/)
    await page.getByRole("link", { name: "Resolver" }).first().click()
    assert.match(await page.locator("body").innerText(), /Saldo|cobro|cierre/i)
    await page.locator('textarea[name="resolution_reason"]').fill(
      "Intento ficticio rechazado por cobro incompatible con saldo a favor. Se revisó la visita y se registró un cierre corregido sin ese cobro."
    )
    await page.getByRole("button", { name: "Confirmar conciliación" }).click()
    await page.getByText("Operación conciliada como duplicado.").waitFor()
    await page.goto(`${base}/admin/operaciones-repartidor`)
    assert.match(await page.locator("body").innerText(), /No hay operaciones pendientes/)
    console.log("Playwright: operación rechazada revisada y conciliada desde administración")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
