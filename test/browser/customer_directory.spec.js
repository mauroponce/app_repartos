import { test, expect } from "./playwright_test.js"
import { execFileSync } from "node:child_process"
const captureDir = process.env.PWA_TEST_OUTPUT_DIR || "tmp"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

test("client search filters all matching rows in place", async ({ page }) => {
  const account = fixture("create")
  try {
    const manager = fixture("operations", account.company_id)
    fixture("customer_directory", account.company_id)
    await page.goto("/session/new")
    await page.getByLabel("Email", { exact: true }).fill(manager.manager_email)
    await page.getByLabel("Contraseña", { exact: true }).fill(account.password)
    await page.getByRole("button", { name: "Ingresar", exact: true }).click()
    await page.waitForURL(url => url.pathname.startsWith("/admin"))
    await page.goto("/admin/clientes")

    const rows = page.locator("#directory article[data-v2-row]")
    const initialCount = await rows.count()
    expect(initialCount).toBeGreaterThanOrEqual(40)
    const documentHandle = await page.evaluateHandle(() => document)
    const search = page.getByRole("searchbox", { name: "Buscar en el listado" })
    await search.fill("Comercio 40")
    await expect(rows.filter({ visible: true })).toHaveCount(1)
    await expect(rows.filter({ visible: true }).first()).toContainText("Comercio 40")
    await expect(page.locator("#totalShown")).toHaveText("1 cliente")
    expect(await documentHandle.evaluate(original => original === document)).toBe(true)
    await search.fill("")
    await expect(rows.filter({ visible: true })).toHaveCount(initialCount)
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
    await expect(page).toHaveURL(/\/admin\/clientes$/)
  } finally {
    fixture("cleanup", account.company_id)
  }
})

test("customer point can be searched, cleared by address change, and left pending", async ({ page }) => {
  const account = fixture("create")
  try {
    const manager = fixture("operations", account.company_id)
    await page.route(url => url.hostname === "photon.komoot.io", async route => {
      await route.fulfill({ contentType: "application/json", body: JSON.stringify({ features: [{
        geometry: { type: "Point", coordinates: [-58.39, -34.79] },
        properties: { street: "Av. Espora", housenumber: "821", city: "Adrogué", countrycode: "AR" }
      }] }) })
    })
    await page.goto("/session/new")
    await page.getByLabel("Email", { exact: true }).fill(manager.manager_email)
    await page.getByLabel("Contraseña", { exact: true }).fill(account.password)
    await page.getByRole("button", { name: "Ingresar", exact: true }).click()
    await page.waitForURL(url => url.pathname.startsWith("/admin"))
    await page.setViewportSize({ width: 1366, height: 768 })
    await page.goto("/admin/clientes/nuevo")
    const dialog = page.getByRole("dialog", { name: "Agregar cliente" })
    await expect(dialog).toBeVisible()
    await expect(dialog.locator("#mini.leaflet-container")).toBeVisible()
    await page.getByLabel("Nombre del comercio").fill("Almacén Norte")
    await page.getByLabel("Calle y altura").fill("Av. Espora 821")
    await page.getByLabel("Localidad").fill("Adrogué")
    await dialog.getByRole("button", { name: "Buscar dirección" }).click()
    await expect(dialog.locator(".geoOpt")).toHaveCount(1)
    await dialog.locator(".geoOpt").click()
    await expect(dialog.locator("#customerLat")).not.toHaveValue("")
    await expect(dialog.locator("#locationConfirmed")).toHaveValue("true")
    await page.getByLabel("Calle y altura").fill("Calle Manual 123")
    await expect(dialog.locator("#customerLat")).toHaveValue("")
    await expect(dialog.locator("#customerLng")).toHaveValue("")
    await expect(dialog.locator("#locationConfirmed")).toHaveValue("false")
    await dialog.locator("#kindC").selectOption("order")
    await page.setViewportSize({ width: 390, height: 844 })
    expect(await dialog.evaluate(node => node.scrollWidth <= node.clientWidth + 1)).toBe(true)
    await dialog.getByRole("button", { name: "Guardar cliente" }).click()
    await page.waitForURL(url => url.pathname === "/admin/clientes")
    await expect(page.locator("#directory")).toContainText("Almacén Norte")
    await expect(page.locator("body")).toContainText("Falta marcar el punto")
  } finally {
    fixture("cleanup", account.company_id)
  }
})

test("Photon failure leaves manual location pending and permits save", async ({ page }) => {
  const account = fixture("create")
  try {
    const manager = fixture("operations", account.company_id)
    await page.route(url => url.hostname === "photon.komoot.io", route => route.abort())
    await page.goto("/session/new")
    await page.getByLabel("Email", { exact: true }).fill(manager.manager_email)
    await page.getByLabel("Contraseña", { exact: true }).fill(account.password)
    await page.getByRole("button", { name: "Ingresar", exact: true }).click()
    await page.waitForURL(url => url.pathname.startsWith("/admin"))
    await page.goto("/admin/clientes/nuevo")
    const dialog = page.getByRole("dialog", { name: "Agregar cliente" })
    await dialog.getByLabel("Nombre del comercio").fill("Cliente sin punto")
    await dialog.getByLabel("Calle y altura").fill("Falla 123")
    await dialog.getByLabel("Localidad").fill("Adrogué")
    await dialog.getByRole("button", { name: "Buscar dirección" }).click()
    await expect(dialog.locator("#geoMatches")).toContainText("No se pudo consultar Photon")
    await expect(dialog.locator("#customerLat")).toHaveValue("")
    await dialog.locator("#kindC").selectOption("order")
    await dialog.getByRole("button", { name: "Guardar cliente" }).click()
    await page.waitForURL(url => url.pathname === "/admin/clientes")
    await expect(page.locator("#directory")).toContainText("Cliente sin punto")
    await expect(page.locator("body")).toContainText("Falta marcar el punto")
  } finally {
    fixture("cleanup", account.company_id)
  }
})
