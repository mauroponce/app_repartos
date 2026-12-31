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
    await page.locator('input[name="email_address"]').fill("visual-commerce-driver@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/repartidor\//)
    await page.locator('.driver-stop').first().click()
    await page.getByRole("button", { name: "Registrar operación" }).click()
    const dialog = page.locator('[data-driver-compact-sale][open]')
    await dialog.getByText(/2 × Bidón de 20 L/).waitFor()
    assert.equal(await dialog.locator('[data-compact-return-id]').first().inputValue(), "0")
    const row = dialog.locator('.driver-compact-return').first()
    assert.equal(await row.getByRole("button", { name: "Otra cantidad" }).isVisible(), true)
    assert.equal(await row.locator('input[data-compact-return-id]').isVisible(), false)
    await row.getByRole("button", { name: "Una unidad" }).click()
    assert.equal(await row.locator('input[data-compact-return-id]').inputValue(), "1")
    await dialog.locator('input[name="compact_payment"][value="cash"]').check()
    await page.screenshot({ path: `${output}/operacion-compacta-375.png` })
    await row.getByRole("button", { name: "Otra cantidad" }).click()
    await row.locator('input[data-compact-return-id]').fill("3")
    assert.equal(await row.locator('input[data-compact-return-id]').inputValue(), "3")
    await page.screenshot({ path: `${output}/operacion-envases-375.png` })
    await row.getByRole("button", { name: "Una unidad" }).click()
    await dialog.getByRole("button", { name: "Confirmar operación" }).click()
    await dialog.waitFor({ state: "hidden" })
    console.log(`Playwright: operación compacta en ${output}`)
  } finally {
    await browser.close()
  }
}

run().catch((error) => { console.error(error); process.exitCode = 1 })
