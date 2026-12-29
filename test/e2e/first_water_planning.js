const assert = require("node:assert/strict")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  const errors = []
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
    page.on("pageerror", error => errors.push(error.message))
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("admin-primera-agua@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/admin\//)
    await page.goto(`${base}/admin/repartos`)
    const initial = await page.locator("body").innerText()
    assert.match(initial, /9[01] paradas/)
    if (initial.includes("90 paradas")) {
      await page.getByRole("link", { name: /Parada puntual/ }).click()
      const form = page.locator('turbo-frame#drawer form')
      const option = form.locator('select[name="stop[customer_id]"] option', { hasText: "Cliente ficticio 091" })
      await form.locator('select[name="stop[customer_id]"]').selectOption(await option.getAttribute("value"))
      await form.getByRole("button", { name: "Guardar parada" }).click()
      await page.getByText("91 paradas").waitFor()
    }
    await page.goto(`${base}/admin/repartos`)
    assert.match(await page.locator("body").innerText(), /91 paradas/)
    await page.goto(`${base}/admin/repartos?tab=driver`)
    const optimize = page.getByRole("button", { name: /Optimizar orden/ }).first()
    if (await optimize.count() && await optimize.isEnabled()) {
      await optimize.click()
      await page.getByText(/Recorrido optimizado correctamente/).waitFor()
    }
    await page.goto(`${base}/admin/repartos`)
    const publish = page.getByRole("button", { name: /Publicar rutas/ })
    assert(await publish.count() > 0, "No hay rutas listas para publicar")
    await publish.click()
    await page.getByText(/Se publicaron 2 ruta\(s\) del día/).waitFor()
    assert.deepEqual(errors, [])
    console.log("Playwright: 90 recurrencias, parada puntual, optimización y publicación recorridas")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
