const assert = require("node:assert/strict")
const fs = require("node:fs")
const { chromium } = require("playwright")

// Usar una base rutahoy_test_* con db:prepare y generar RUTAHOY_E2E_DATA con
// bin/rails runner test/e2e/prepare_geolocation.rb antes de iniciar Rails.

const base = process.env.RUTAHOY_E2E_BASE_URL
const dataFile = process.env.RUTAHOY_E2E_DATA
assert(base && dataFile, "Indicá RUTAHOY_E2E_BASE_URL y RUTAHOY_E2E_DATA")
const data = JSON.parse(fs.readFileSync(dataFile, "utf8"))
const output = "tmp/geolocation-screenshots"
fs.mkdirSync(output, { recursive: true })

async function login(page, email) {
  await page.goto(`${base}/ingresar`)
  await page.locator('input[name="email_address"]').fill(email)
  await page.locator('input[name="password"]').fill("Password123!")
  await page.locator('input[type="submit"]').click()
  await page.waitForURL(email.includes("driver") ? /\/repartidor\// : /\/admin\//)
}

async function openCustomer(page) {
  await page.goto(`${base}/admin/clientes`)
  await page.getByRole("link", { name: "Agregar cliente" }).first().click()
  const form = page.locator("turbo-frame#drawer form")
  await form.waitFor()
  await form.locator('select[name="work_mode"]').selectOption("one_off")
  await form.locator('select[name="customer[locality_id]"]').selectOption(String(data.locality_id))
  return form
}

async function fillAddress(form, name, street, number) {
  await form.locator('input[name="customer[name]"]').fill(name)
  await form.locator('input[name="customer[street]"]').fill(street)
  await form.locator('input[name="customer[street_number]"]').fill(number)
  await form.locator('input[name="customer[street_number]"]').press("Tab")
}

async function run() {
  const browser = await chromium.launch({ headless: true,
    executablePath: process.env.RUTAHOY_E2E_CHROME || undefined, args: [ "--no-sandbox" ] })
  try {
    const page = await browser.newPage({ viewport: { width: 1440, height: 900 } })
    const lookups = []
    await page.route("**/admin/clientes/buscar-ubicacion", async (route) => {
      const address = route.request().postDataJSON()
      lookups.push(address)
      let candidates = []
      if (address.street === "Mitre" && address.street_number === "100") {
        candidates = [ { latitude: -34.744, longitude: -58.395, location_status: "confirmed",
          precision: "house_number", precise: true, token: data.exact_token,
          display_name: "Mitre 100, Banfield", match_detail: "Coincidencia exacta" } ]
      } else if (address.street === "Belgrano" && address.street_number === "45") {
        candidates = [ { latitude: -34.742, longitude: -58.397, location_status: "needs_review",
          precision: "street", precise: false, token: data.approximate_token,
          display_name: "Belgrano, Banfield", match_detail: "Coincidencia de calle" } ]
      }
      await route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify({ candidates }) })
    })
    await login(page, "visual-admin@test.local")

    let form = await openCustomer(page)
    await form.locator('input[name="customer[name]"]').fill("Casa exacta")
    await form.locator('input[name="customer[street]"]').fill("Mitre")
    await form.locator('input[name="customer[street]"]').press("Tab")
    await page.waitForTimeout(450)
    assert.equal(lookups.length, 0, "No debe buscar antes de completar la altura")
    await form.locator('input[name="customer[street_number]"]').fill("100")
    await form.locator('input[name="customer[street_number]"]').press("Tab")
    await form.getByText("Dirección encontrada").waitFor()
    assert.equal(lookups.length, 1)
    assert.equal(await form.locator('[data-location-picker-target="panel"]').isVisible(), false)
    await page.screenshot({ path: `${output}/01-exacta-escritorio.png` })
    await form.getByRole("button", { name: "Guardar cliente" }).click()
    await page.getByRole("link", { name: "Casa exacta" }).first().waitFor()

    form = await openCustomer(page)
    await fillAddress(form, "Casa aproximada", "Belgrano", "45")
    await form.getByText("Ubicación aproximada").waitFor()
    await page.screenshot({ path: `${output}/02-aproximada-escritorio.png` })
    await form.getByRole("button", { name: "Guardar cliente" }).click()
    await page.getByRole("link", { name: "Casa aproximada" }).first().waitFor()

    form = await openCustomer(page)
    await fillAddress(form, "Casa sin pin", "Calle sin resultado", "5")
    await form.getByText("Ubicación no encontrada").waitFor()
    await page.screenshot({ path: `${output}/03-sin-coordenadas-escritorio.png` })
    await form.getByRole("button", { name: "Guardar cliente" }).click()
    await page.getByRole("link", { name: "Casa sin pin" }).first().waitFor()

    form = await openCustomer(page)
    await form.locator('input[name="customer[name]"]').fill("Casa sin altura")
    await form.locator('input[name="customer[street]"]').fill("Calle sin altura")
    await form.locator('input[name="customer[street]"]').press("Tab")
    const beforeNoNumber = lookups.length
    await page.waitForTimeout(450)
    assert.equal(lookups.length, beforeNoNumber)
    await form.getByRole("button", { name: "Buscar domicilio sin altura" }).click()
    await form.getByText("Ubicación no encontrada").waitFor()
    assert.equal(lookups.length, beforeNoNumber + 1)

    await page.goto(`${base}/admin/clientes`)
    await page.getByRole("link", { name: "Casa exacta" }).first().click()
    form = page.locator('turbo-frame#drawer form[data-controller*="location-picker"]')
    await form.waitFor()
    assert.equal(await form.locator('input[name="customer[latitude]"]').inputValue(), "-34.744")
    await page.screenshot({ path: `${output}/04-edicion-escritorio.png` })
    await form.locator('input[name="customer[street_number]"]').fill("101")
    await form.locator('input[name="customer[street_number]"]').press("Tab")
    await form.getByText("Ubicación no encontrada").waitFor()
    assert.equal(await form.locator('input[name="customer[latitude]"]').inputValue(), "")
    await page.screenshot({ path: `${output}/05-domicilio-modificado.png` })
    await form.locator('[data-location-picker-target="mapToggle"]').click()
    const map = form.locator('[data-location-picker-target="map"]')
    await map.waitFor({ state: "visible" })
    await map.scrollIntoViewIfNeeded()
    await page.screenshot({ path: `${output}/06-mapa-desplegado.png` })
    await map.click({ position: { x: 130, y: 95 } })
    await form.getByText("Ubicación ajustada").waitFor()
    await page.screenshot({ path: `${output}/06b-pin-ajustado.png` })

    const mobile = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1 })
    await mobile.route("**/admin/clientes/buscar-ubicacion", (route) =>
      route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify({ candidates: [] }) }))
    await login(mobile, "visual-admin@test.local")
    const mobileForm = await openCustomer(mobile)
    await fillAddress(mobileForm, "Casa móvil", "Calle sin resultado", "7")
    await mobileForm.getByText("Ubicación no encontrada").waitFor()
    await mobile.screenshot({ path: `${output}/07-alta-movil.png` })
    await mobile.goto(`${base}/admin/repartos`)
    await mobile.getByRole("link", { name: /Agregar visita/ }).first().click()
    await mobile.locator("turbo-frame#drawer form").waitFor()
    await mobile.screenshot({ path: `${output}/08-visita-puntual-movil.png` })

    const driver = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1 })
    await login(driver, "visual-driver@test.local")
    await driver.goto(`${base}/repartidor/hoy`)
    await driver.waitForFunction(() => document.querySelector('[data-driver-pwa-target="pendingBadge"]')?.textContent !== "Comprobando…")
    await driver.waitForTimeout(1000)
    await driver.locator('button[data-section="add"]:not([hidden])').waitFor()
    await driver.locator('button[data-section="add"]').click()
    await driver.locator('button[data-add-action="customer"]').click()
    await driver.locator('[data-driver-pwa-target="newCustomerDialog"][open]').waitFor()
    assert.equal(await driver.getByRole("button", { name: "Buscar en el mapa" }).count(), 0)
    await driver.screenshot({ path: `${output}/09-alta-pwa-movil.png` })
    await driver.context().setOffline(true)
    await driver.locator('[data-driver-pwa-target="newCustomerName"]').fill("Cliente offline visual")
    await driver.locator('[data-driver-pwa-target="newCustomerStreet"]').fill("Calle offline")
    await driver.locator('[data-driver-pwa-target="newCustomerNumber"]').fill("12")
    await driver.locator('[data-driver-pwa-target="newCustomerSubmit"]').click()
    await driver.locator('[data-driver-pwa-target="newCustomerNext"]:not([hidden])').waitFor()
    await driver.screenshot({ path: `${output}/10-alta-pwa-offline.png` })
    await driver.context().setOffline(false)
    console.log(`Playwright: 11 capturas en ${output}`)
  } finally {
    await browser.close()
  }
}

run().catch((error) => { console.error(error); process.exitCode = 1 })
