const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const { chromium } = require("playwright")

async function run() {
  const base = process.env.RUTAHOY_E2E_BASE_URL
  assert(base, "Indicá RUTAHOY_E2E_BASE_URL")
  const cases = JSON.parse(fs.readFileSync(path.resolve(__dirname, "../../tmp/historial-e2e-cases.json")))
  const browser = await chromium.launch({
    headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined,
    args: [ "--no-sandbox" ]
  })
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
    await page.goto(`${base}/ingresar`)
    await page.locator('input[name="email_address"]').fill("capturas-historial@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/admin\//)
    const history = `${base}/admin/clientes/${cases.main}/historial`
    await page.goto(history)
    await page.getByRole("heading", { name: "Historial de movimientos" }).waitFor()
    assert.match(await page.locator("body").innerText(), /\$6\.500/)
    assert.equal(await page.locator("section[aria-label='Historial del cliente'] details").count(), 6)
    await page.screenshot({ path: path.resolve(__dirname, "../../tmp/historial-escritorio.png"), fullPage: true })
    await page.getByRole("link", { name: "Cobros", exact: true }).click()
    await page.waitForURL(/filter=payments/)
    await page.getByText("Cobro en efectivo").first().waitFor()
    assert.equal(await page.locator("section[aria-label='Historial del cliente'] details").count(), 1)
    await page.getByRole("button", { name: /Registrar cobro/ }).first().click()
    await page.getByRole("heading", { name: /Registrar pago/ }).waitFor()
    await page.goto(`${base}/admin/clientes/${cases.empty}/historial`)
    assert.match(await page.locator("body").innerText(), /Todavía no hay movimientos de este cliente/)
    await page.goto(`${base}/admin/clientes/${cases.credit}/historial`)
    assert.match(await page.locator("body").innerText(), /Saldo a favor[\s\S]*\$750/)
    await page.goto(`${base}/admin/clientes/${cases.unknown}/historial`)
    assert.match(await page.locator("body").innerText(), /Saldo pendiente de confirmar[\s\S]*Por confirmar/)
    await page.goto(`${base}/admin/clientes/${cases.many}/historial`)
    assert.equal(await page.locator("section[aria-label='Historial del cliente'] details").count(), 25)
    await page.goto(`${base}/admin/clientes/${cases.many}/historial?page=9`)
    assert.equal(await page.locator("section[aria-label='Historial del cliente'] details").count(), 3)
    await page.goto(`${base}/admin/clientes/${cases.transfer}/historial`)
    assert.match(await page.locator("body").innerText(), /\$1\.000[\s\S]*\$400 en transferencias por confirmar/)
    await page.goto(`${base}/admin/clientes/${cases.adjusted}/historial`)
    assert.match(await page.locator("body").innerText(), /Ajuste de cuenta[\s\S]*Corrección o anulación|Corrección o anulación[\s\S]*Ajuste de cuenta/)
    const privateResponse = await page.goto(`${base}/admin/clientes/${cases.private_customer}/historial`)
    assert.equal(privateResponse.status(), 404)
    await page.goto(`${base}/admin/cuentas/${cases.main}`)
    await page.waitForURL(history)
    await page.goto(`${base}/admin/clientes?account=debt`)
    assert.match(await page.locator("body").innerText(), /Filtro aplicado: Clientes con deuda actual/)
    await page.goto(`${base}/admin/analizar/informe`)
    await page.getByText("Deuda conocida al cierre").first().waitFor()
    assert(await page.locator('a[href="/admin/clientes?account=debt"]').count() > 0)
    await page.setViewportSize({ width: 390, height: 844 })
    await page.evaluate(() => localStorage.setItem("rutahoy:theme", "dark"))
    await page.goto(history)
    await page.getByRole("heading", { name: "Historial de movimientos" }).waitFor()
    assert.equal(await page.locator("html").getAttribute("data-theme"), "dark")
    await page.screenshot({ path: path.resolve(__dirname, "../../tmp/historial-celular-oscuro.png"), fullPage: true })
    await page.goto(`${base}/admin/clientes/${cases.adjusted}/historial`)
    const before = await page.locator("section[aria-label='Historial del cliente'] details").count()
    await page.getByRole("button", { name: /Registrar cobro/ }).first().click()
    const form = page.locator("dialog.wa-dialog form")
    await form.locator('input[name="amount"]').fill("10")
    const submitted = await form.evaluate(element => Object.fromEntries(new FormData(element)))
    await form.locator('input[type="submit"]').click()
    await page.getByText("Pago registrado.").waitFor()
    assert.equal(await page.locator("section[aria-label='Historial del cliente'] details").count(), before + 1)
    await page.evaluate(async ({ data, id }) => {
      const token = document.querySelector('meta[name="csrf-token"]')?.content
      const response = await fetch(`/admin/cuentas/${id}/pagos`, {
        method: "POST", credentials: "same-origin", redirect: "follow",
        headers: { "Content-Type": "application/x-www-form-urlencoded", "X-CSRF-Token": token },
        body: new URLSearchParams(data)
      })
      if (!response.ok) throw new Error(`Reintento del cobro: ${response.status}`)
    }, { data: submitted, id: cases.adjusted })
    await page.reload()
    assert.equal(await page.locator("section[aria-label='Historial del cliente'] details").count(), before + 1)
    console.log("Playwright: ocho escenarios, navegación, filtros, cobro idempotente, aislamiento y capturas OK")
  } finally {
    await browser.close()
  }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
