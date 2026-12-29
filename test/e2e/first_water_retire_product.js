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
    await page.goto(`${base}/admin/productos?q=Soda`)
    let row = page.locator("tbody tr", { hasText: "Soda retornable ficticia" })
    assert.equal(await row.count(), 1)
    await row.getByRole("button", { name: "Acciones" }).click()
    await row.getByRole("menuitem", { name: "Dejar de vender" }).click()
    await page.waitForURL(/filter=retired/)
    row = page.locator("tbody tr", { hasText: "Soda retornable ficticia" })
    assert.equal(await row.count(), 1)
    assert.equal(await page.getByRole("menuitem", { name: "Eliminar" }).count(), 0)
    await row.getByRole("button", { name: "Acciones" }).click()
    await row.getByRole("menuitem", { name: "Volver a vender" }).click()
    await page.waitForURL(/\/admin\/productos\?q=Soda/)
    assert.equal(await page.locator("tbody tr", { hasText: "Soda retornable ficticia" }).count(), 1)
    console.log("Playwright: retiro, filtro de retirados y reactivación sin borrado")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
