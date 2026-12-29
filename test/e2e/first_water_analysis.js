const assert = require("node:assert/strict")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const parts = Object.fromEntries(new Intl.DateTimeFormat("en-US", { timeZone: "America/Argentina/Buenos_Aires",
    year: "numeric", month: "2-digit", day: "2-digit" }).formatToParts(new Date()).map(part => [ part.type, part.value ]))
  const date = `${parts.year}-${parts.month}-${parts.day}`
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
    const report = await page.goto(`${base}/admin/analizar/informe?kind=daily&date=${date}`)
    assert.equal(report.status(), 200)
    const body = await page.locator("body").innerText()
    assert.match(body, /Ventas registradas/)
    assert.match(body, /\$326\.500/)
    assert.match(body, /10 saldos iniciales sin confirmar/)
    await page.goto(`${base}/admin/analizar/informe?kind=daily&date=${date}&section=routes`)
    assert.match(await page.locator("body").innerText(), /6 diferencias por conciliar/)
    const csv = await page.request.get(`${base}/admin/analizar/informe.csv?kind=daily&date=${date}`)
    assert.equal(csv.status(), 200)
    const text = await csv.text()
    assert.match(text, /Resumen;[^\n]*;Ventas registradas;[^\n]*;326500,0;/)
    assert.match(text, /Resumen;[^\n]*;Cobros confirmados;[^\n]*;134400,0;/)
    assert.match(text, /Rendiciones con diferencias de carga documentadas/)
    await page.goto(`${base}/admin/clientes?q=Cliente%20ficticio%20006`)
    const history = page.locator('a[href*="/historial"]').first()
    assert(await history.count() > 0)
    await history.click()
    await page.getByRole("heading", { name: "Historial de movimientos" }).waitFor()
    assert.deepEqual(errors, [])
    console.log("Playwright: Analizar, saldos sin confirmar, envases por conciliar, CSV e historial")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
