const assert = require("node:assert/strict")
const path = require("node:path")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  try {
    const page = await browser.newPage()
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("soporte-primera-agua@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/super-admin\//)
    await page.goto(`${base}/super-admin/empresas`)
    const importLink = page.locator('a[href*="importar-distribuidora"]').first()
    const href = await importLink.getAttribute("href")
    assert(href, "No aparece la importación de la empresa")
    await page.goto(new URL(href, base).toString())
    await page.getByRole("link", { name: "Cargar archivo" }).click()
    await page.locator('input[name="source_file"]').setInputFiles(path.resolve("tmp/first_water_import.xlsx"))
    await page.getByRole("button", { name: "Validar archivo" }).click()
    await page.waitForURL(/\/importar-distribuidora\/\d+/)
    const review = await page.locator("body").innerText()
    assert.match(review, /Clientes nuevos\s+100/)
    assert.doesNotMatch(review, /Errores bloqueantes \([1-9]/)
    await page.getByRole("button", { name: "Confirmar importación" }).click()
    await page.waitForURL(/\/resultado/)
    assert.match(await page.locator("body").innerText(), /Importación completada/)
    console.log("Playwright: 100 clientes importados desde Super Admin")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
