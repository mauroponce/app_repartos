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
    await page.goto(`${base}/admin/repartos/tabla`)
    const routes = await page.locator('tr[id^="reconciliation-route-"]').evaluateAll(rows => rows.map(row => ({
      href: row.querySelector('a[href*="/rendicion"]')?.getAttribute("href"),
      cash: Number(row.querySelector("td:nth-child(3)").textContent.replace(/[^\d,]/g, "").replace(",", "."))
    })))
    assert.equal(routes.length, 2)
    for (const [ index, route ] of routes.entries()) {
      assert(route.href && Number.isFinite(route.cash))
      await page.goto(new URL(route.href, base).href)
      const form = page.locator('form[action*="/rendicion"]:has(input[name="counted_cash"])')
      await form.locator('input[name="counted_cash"]').fill(String(index === 0 ? route.cash - 500 : route.cash))
      if (index === 0) await form.locator('textarea[name="reason"]').fill("Diferencia de caja ficticia para prueba")
      await form.getByRole("button", { name: "Confirmar rendición" }).click()
      await page.getByText("Rendición confirmada.").waitFor()
    }
    console.log("Playwright: dos rendiciones; una con diferencia de efectivo documentada")
  } finally { await browser.close() }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
