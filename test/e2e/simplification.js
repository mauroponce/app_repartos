const assert = require("node:assert/strict")
const fs = require("node:fs")
const { chromium } = require("playwright")

const base = process.env.RUTAHOY_E2E_BASE_URL
assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
const output = "tmp/simplification-screenshots"
fs.mkdirSync(output, { recursive: true })

async function login(page, email) {
  await page.goto(`${base}/ingresar`)
  await page.locator('input[name="email_address"]').fill(email)
  await page.locator('input[name="password"]').fill("Password123!")
  await page.locator('input[type="submit"]').click()
  await page.waitForURL(email.includes("driver") ? /\/repartidor\// : /\/admin\//)
}

async function run() {
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  try {
    const driver = await browser.newPage({ viewport: { width: 375, height: 812 }, deviceScaleFactor: 1 })
    await login(driver, "visual-driver@test.local")
    await driver.goto(`${base}/repartidor/hoy`)
    await driver.getByText("Ana López").first().waitFor()
    for (const width of [320, 375, 430]) {
      await driver.setViewportSize({ width, height: 812 })
      await driver.screenshot({ path: `${output}/recorrido-${width}.png` })
      assert(await driver.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `Desborde horizontal a ${width}px`)
    }
    await driver.locator('.driver-stop-menu summary').first().click()
    await driver.screenshot({ path: `${output}/excepciones-375.png` })
    await driver.locator('.driver-stop-menu summary').first().click()
    await driver.locator('button.driver-stop').first().click()
    await driver.screenshot({ path: `${output}/detalle-simple-375.png` })
    await driver.getByRole('button', { name: 'Volver' }).first().click()
    await driver.locator('button[data-section="map"]').click()
    await driver.locator('.driver-map-pin').first().waitFor()
    await driver.waitForTimeout(1200)
    await driver.screenshot({ path: `${output}/mapa-375.png` })
    await driver.locator('button[data-section="stops"]').click()
    await driver.locator('.driver-bulk summary').click()
    await driver.locator('[data-driver-bulk-panel] .driver-bulk-list').waitFor()
    const firstChoice = driver.locator('[data-driver-bulk-panel] .driver-bulk-check').first()
    await firstChoice.uncheck()
    await Promise.all([
      driver.waitForResponse((response) => response.url().includes('/repartidor/hoy.json') && response.ok()),
      driver.locator('button.driver-sync').click()
    ])
    assert.equal(await driver.locator('[data-driver-bulk-panel] .driver-bulk-check').first().isChecked(), false,
      'La sincronización no debe volver a seleccionar una visita desmarcada')
    await driver.locator('[data-driver-bulk-panel] .driver-bulk-check').first().check()
    await driver.screenshot({ path: `${output}/confirmacion-conjunta-375.png` })
    await driver.context().setOffline(true)
    await driver.locator('[data-driver-bulk-confirm]').click()
    await driver.getByText('Terminaste el recorrido').waitFor()
    await driver.screenshot({ path: `${output}/jornada-terminada-pendiente-375.png` })
    await driver.context().setOffline(false)
    await driver.getByText('Al día', { exact: true }).waitFor({ timeout: 15000 })
    await driver.screenshot({ path: `${output}/jornada-terminada-sincronizada-375.png` })

    const admin = await browser.newPage({ viewport: { width: 1440, height: 900 } })
    await login(admin, "visual-admin@test.local")
    await admin.goto(`${base}/admin/repartos`)
    await admin.screenshot({ path: `${output}/repartos-solo-recorridos.png` })
    assert.equal(await admin.getByText('Ventas registradas').count(), 0)
    const tomorrow = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString().slice(0, 10)
    await admin.goto(`${base}/admin/repartos?date=${tomorrow}`)
    await admin.screenshot({ path: `${output}/repartos-futuro.png` })
    assert.equal(await admin.getByText('Fin est.').count(), 0)
    console.log(`Playwright: capturas en ${output}`)
  } finally {
    await browser.close()
  }
}

run().catch((error) => { console.error(error); process.exitCode = 1 })
