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
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("visual-admin@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/admin\//)
    await page.goto(`${base}/admin/clientes`)
    await page.getByRole("link", { name: "Ana López" }).first().click()
    await page.locator('turbo-frame#drawer form[data-controller*="location-picker"]').waitFor()
    await page.screenshot({ path: `${output}/cliente-con-historial.png` })

    const tomorrow = new Date(Date.now() + 86400000).toISOString().slice(0, 10)
    await page.goto(`${base}/admin/repartos?date=${tomorrow}`)
    await page.getByText("Visitas previstas").waitFor()
    assert.match(await page.locator("body").innerText(), /Ana López/)
    assert.equal(await page.getByText("Ventas registradas").count(), 0)
    await page.screenshot({ path: `${output}/repartos-futuro-con-visitas.png` })
    console.log(`Playwright: cliente con historial y planificación futura en ${output}`)
  } finally {
    await browser.close()
  }
}

run().catch((error) => { console.error(error); process.exitCode = 1 })
