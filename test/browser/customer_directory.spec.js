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

test("client pagination replaces the directory rows without reloading", async ({ page }) => {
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

    const directory = page.locator("turbo-frame#directory")
    const pagination = directory.getByRole("navigation", { name: "Paginación de clientes" })
    await expect(directory.locator(".customer-row")).toHaveCount(25)
    const firstCustomer = await directory.locator(".directory-name").first().textContent()
    await pagination.scrollIntoViewIfNeeded()
    await page.evaluate(() => {
      window.directoryDocument = document
      window.directoryFrame = document.querySelector("#directory")
    })

    await pagination.getByRole("link", { name: "Siguiente →" }).click()
    await expect(pagination.getByRole("status")).toContainText("Página 2 de 2")
    await expect(directory.locator(".customer-row")).toHaveCount(16)
    expect(await directory.locator(".directory-name").first().textContent()).not.toBe(firstCustomer)
    expect(await page.evaluate(() => window.directoryDocument === document)).toBe(true)
    expect(await page.evaluate(() => window.directoryFrame === document.querySelector("#directory"))).toBe(true)
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
    await expect(page).toHaveURL(/\/admin\/clientes$/)

    await pagination.getByRole("link", { name: "← Anterior" }).click()
    await expect(pagination.getByRole("status")).toContainText("Página 1 de 2")
    await expect(directory.locator(".directory-name").first()).toHaveText(firstCustomer.trim())
  } finally {
    fixture("cleanup", account.company_id)
  }
})

test("customer entry keeps manual addresses and invalidates an adjusted point", async ({ page }) => {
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
    await expect(dialog.locator(".customer-map")).toBeVisible()
    await expect(dialog.locator(".client-options details")).toHaveCount(2)
    const desktop = await dialog.evaluate(node => ({ scrollHeight: node.scrollHeight, clientHeight: node.clientHeight }))
    expect(desktop.scrollHeight).toBeLessThanOrEqual(desktop.clientHeight + 1)
    await page.screenshot({ path: `${captureDir}/customer-new-dark.png` })
    await page.evaluate(() => document.documentElement.dataset.theme = "light")
    expect(await dialog.evaluate(node => node.scrollHeight <= node.clientHeight + 1)).toBe(true)
    await page.evaluate(() => document.documentElement.dataset.theme = "dark")

    await page.getByLabel("Nombre del comercio").fill("Almacén Norte")
    await page.getByLabel("Calle y altura").fill("Av. Espora 821")
    await page.getByLabel("Localidad").fill("Adrogué")
    await expect(dialog.getByText("Ubicación pendiente. Podés guardar y marcarla después.")).toBeVisible()
    await page.setViewportSize({ width: 390, height: 844 })
    await page.evaluate(() => document.documentElement.dataset.theme = "light")
    await page.screenshot({ path: `${captureDir}/customer-pending-light.png` })
    expect(await dialog.evaluate(node => node.scrollWidth <= node.clientWidth + 1)).toBe(true)
    await page.evaluate(() => document.documentElement.dataset.theme = "dark")
    expect(await dialog.evaluate(node => node.scrollWidth <= node.clientWidth + 1)).toBe(true)
    await expect(dialog.getByRole("link", { name: "Cancelar" })).toBeVisible()
    await expect(dialog.getByRole("button", { name: "Guardar cliente" })).toBeVisible()

    await page.getByLabel("Calle y altura").fill("Av. Espora")
    await expect(dialog.getByRole("option").first()).toBeVisible()
    await dialog.getByRole("option").first().click()
    await expect(dialog.locator("input[name='customer[latitude]']")).not.toHaveValue("")
    await expect(dialog.locator("input[name='customer[name]']")).toHaveValue("Almacén Norte")
    await page.getByLabel("Localidad").fill("Burzaco")
    await expect(dialog.locator("input[name='customer[latitude]']")).toHaveValue("")
    await expect(dialog.locator("input[name='customer[longitude]']")).toHaveValue("")
    await expect(dialog.locator("input[name='customer[location_confirmed]']")).toHaveValue("false")

    await dialog.getByText("Horario habitual de pedidos puntuales").click()
    await dialog.locator("#customer-hours-choice").selectOption("preferred")
    await dialog.locator("input[name='customer[usual_preferred_time]']").fill("10:30")
    await expect(dialog.locator("[data-customer-options-target=summary]")).toHaveText("Preferida · 10:30")
    await dialog.locator("#customer-hours-choice").selectOption("window")
    await expect(dialog.locator("input[name='customer[usual_preferred_time]']")).toHaveValue("")
    await dialog.locator("input[name='customer[usual_window_start]']").fill("11:00")
    await dialog.locator("input[name='customer[usual_window_end]']").fill("12:00")
    await expect(dialog.locator("[data-customer-options-target=summary]")).toHaveText("11:00 – 12:00")
    await dialog.locator("#customer-hours-choice").selectOption("none")
    await expect(dialog.locator("input[name='customer[usual_window_start]']")).toHaveValue("")
    await expect(dialog.locator("input[name='customer[usual_window_end]']")).toHaveValue("")

    await page.getByLabel("Calle y altura").fill("Calle Manual 123")
    await expect(dialog.getByRole("option").first()).toBeVisible()
    await page.getByRole("button", { name: "Guardar cliente" }).click()
    await page.waitForURL(url => /^\/admin\/clientes\/\d+$/.test(url.pathname))
    await expect(page.getByRole("dialog", { name: "Almacén Norte" })).toBeVisible()
    await expect(page.getByRole("region", { name: "Siguiente paso después de guardar el cliente" })).toContainText("Falta marcar el punto")
    await expect(page.getByText("Calle Manual 123")).toBeVisible()
  } finally {
    fixture("cleanup", account.company_id)
  }
})

test("incomplete Photon suggestion and provider failure leave manual location pending", async ({ page }) => {
  const account = fixture("create")
  try {
    const manager = fixture("operations", account.company_id)
    await page.route(url => url.hostname === "photon.komoot.io", async route => {
      if (new URL(route.request().url()).searchParams.get("q").includes("Falla")) return route.abort()
      await route.fulfill({ contentType: "application/json", body: JSON.stringify({ features: [{
        geometry: { type: "Point", coordinates: [-58.39, -34.79] },
        properties: { street: "Calle Sin Altura", city: "Adrogué", type: "street", countrycode: "AR" }
      }] }) })
    })
    await page.goto("/session/new")
    await page.getByLabel("Email", { exact: true }).fill(manager.manager_email)
    await page.getByLabel("Contraseña", { exact: true }).fill(account.password)
    await page.getByRole("button", { name: "Ingresar", exact: true }).click()
    await page.waitForURL(url => url.pathname.startsWith("/admin"))
    await page.goto("/admin/clientes/nuevo")
    await page.getByLabel("Nombre del comercio").fill("Cliente sin punto")
    await page.getByLabel("Calle y altura").fill("Calle Sin Altura")
    await page.getByLabel("Localidad").fill("Adrogué")
    await expect(page.getByRole("option").first()).toBeVisible()
    await page.getByRole("option").first().click()
    await expect(page.locator("input[name='customer[latitude]']")).toHaveValue("")
    await expect(page.getByText("Dirección incompleta. Revisá calle, altura y localidad.")).toBeVisible()
    await page.getByLabel("Calle y altura").fill("Falla 123")
    await expect(page.getByText("La búsqueda no está disponible. Podés completar la dirección a mano.")).toBeVisible()
    await expect(page.locator("input[name='customer[latitude]']")).toHaveValue("")
    await page.getByRole("button", { name: "Guardar cliente" }).click()
    await page.waitForURL(url => /^\/admin\/clientes\/\d+$/.test(url.pathname))
    await expect(page.locator(".flash")).toContainText("Falta marcar el punto")
    await expect(page.getByText("Falla 123")).toBeVisible()
  } finally {
    fixture("cleanup", account.company_id)
  }
})
