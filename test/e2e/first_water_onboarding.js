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
    await page.locator('input[name="email_address"]').fill("soporte-primera-agua@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/super-admin\//)
    await page.goto(`${base}/super-admin/empresas`)
    let createdCompany = false
    if (!(await page.locator("body").innerText()).includes("Distribuidora Ficticia Primera Agua")) {
      const companyPage = await page.goto(`${base}/super-admin/empresas/nuevo`)
      assert.equal(companyPage.status(), 200)
      await page.locator('select[name="company[business_type]"]').selectOption("water_delivery")
      await page.locator('input[name="company[name]"]').fill("Distribuidora Ficticia Primera Agua")
      await page.locator('select[name="company[province_name]"]').selectOption("Buenos Aires")
      await page.locator('input[name="company[depot_street]"]').fill("Calle Ficticia")
      await page.locator('input[name="company[depot_street_number]"]').fill("100")
      await page.locator('select[name="company[depot_locality_id]"]').selectOption({ label: "Morón" })
      await page.locator('input[name="admin[name]"]').fill("Administración ficticia")
      await page.locator('input[name="admin[email_address]"]').fill("admin-primera-agua@test.local")
      await page.locator('input[name="admin[password]"]').fill("Password123!")
      await page.getByRole("button", { name: "Crear empresa y administrador" }).click()
      await page.waitForURL(/\/super-admin\/empresas(?:\?.*)?$/)
      createdCompany = true
    }
    assert.match(await page.locator("body").innerText(), /Distribuidora Ficticia Primera Agua/)
    await page.getByRole("button", { name: /Opciones de/ }).click()
    await page.getByRole("menuitem", { name: "Cerrar Sesión" }).click()
    await page.waitForURL(/\/ingresar/)
    await page.locator('input[name="email_address"]').fill("admin-primera-agua@test.local")
    await page.locator('input[name="password"]').fill("Password123!")
    await page.locator('input[type="submit"]').click()
    await page.waitForURL(/\/admin\//)
    if (createdCompany) {
      await page.goto(`${base}/admin/clientes`)
      assert.match(await page.locator("body").innerText(), /Todavía no cargaste clientes/)
    }
    await page.goto(`${base}/admin/productos`)
    if (createdCompany) assert.match(await page.locator("body").innerText(), /Todavía no hay productos disponibles/)
    for (const [ name, price, unit ] of [
      [ "Agua 20 L ficticia", "5000", "unit" ],
      [ "Soda retornable ficticia", "2200", "pack" ],
      [ "Agua descartable ficticia", "1500", "crate" ]
    ]) {
      await page.getByRole("link", { name: /Agregar producto/ }).first().click()
      const form = page.locator('turbo-frame#drawer form')
      await form.locator('input[name="product[name]"]').fill(name)
      await form.locator('input[name="product[price]"]').fill(price)
      await form.locator('select[name="product[sale_unit]"]').selectOption(unit)
      await form.getByRole("button", { name: "Guardar producto" }).click()
      await page.getByText(name, { exact: true }).waitFor()
    }
    assert.equal(await page.locator("tbody tr").count(), 3)
    assert.deepEqual(errors, [])
    console.log("Playwright: empresa, administrador y tres productos creados desde la interfaz")
  } finally {
    await browser.close()
  }
}

run().catch(error => { console.error(error); process.exitCode = 1 })
