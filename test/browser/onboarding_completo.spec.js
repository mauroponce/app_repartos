import { test, expect } from "@playwright/test"
import { execFileSync } from "node:child_process"
import { readFileSync } from "node:fs"
import path from "node:path"

const examples = path.resolve("docs/ejemplos/onboarding")
const source = JSON.parse(readFileSync(path.join(examples, "datos_demo.json")))
const fixture = (action, token = "") => JSON.parse(execFileSync("bin/rails", ["runner", "test/browser/onboarding_fixtures.rb", action, token], {
  encoding: "utf8", env: { ...process.env, RAILS_ENV: "test", CI: "" }
}).trim().split("\n").at(-1) || "null")
const inspect = data => fixture("inspect", data.token)
async function login(page, email, password, platform = false) {
  await page.goto(platform ? "/plataforma/session/new" : "/session/new")
  await page.getByLabel("Email", { exact: true }).fill(email)
  await page.getByLabel("Contraseña", { exact: true }).fill(password)
  await page.getByRole("button", { name: platform ? "Ingresar a plataforma" : "Ingresar", exact: true }).click()
  await page.waitForURL(url => !url.pathname.endsWith("/session/new"))
}
async function request(page, url, method, values = {}) {
  return page.evaluate(async ({ url, method, values }) => {
    const response = await fetch(url, { method, headers: { "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content, "Content-Type": "application/x-www-form-urlencoded", "Accept": "text/html" }, body: new URLSearchParams(values) })
    return { status: response.status, url: response.url }
  }, { url, method, values })
}
async function logout(page) {
  if (new URL(page.url()).pathname.startsWith("/repartidor")) {
    await page.locator('[data-repartidor-target="nav"][data-tab="profile"]').click()
  } else {
    await page.getByRole("button", { name: /Menú de usuario:/ }).click()
  }
  await page.getByRole("button", { name: "Cerrar sesión", exact: true }).click()
  await expect(page).toHaveURL(/\/session\/new$/)
}
async function createCompany(page, data) {
  await page.getByRole("link", { name: "Empresas", exact: true }).click()
  await page.getByRole("link", { name: "Crear empresa", exact: true }).click()
  await page.getByLabel("Nombre comercial").fill(`Distribuidora ${data.token}`)
  await page.getByLabel("Provincia", { exact: true }).selectOption("Buenos Aires")
  await expect(page.getByLabel("Zona horaria")).toHaveValue("America/Argentina/Buenos_Aires")
  await page.getByLabel("Nombre del administrador").fill("Administración E2E")
  await page.getByLabel("Email del administrador").fill(data.email)
  await page.getByLabel("Contraseña inicial").fill(data.password)
  await page.getByRole("button", { name: "Crear empresa y administrador", exact: true }).click()
  await expect(page.getByText("Empresa y administrador creados correctamente.")).toBeVisible()
  await expect(page.getByText(data.email, { exact: false })).toBeVisible()
}
async function importCustomers(page, data, filename) {
  await page.goto("/admin/importaciones-clientes/new")
  await page.locator('input[type="file"]').setInputFiles(path.join(examples, filename))
  await page.getByRole("button", { name: "Cargar y leer planilla" }).click()
  await page.waitForURL(/importaciones-clientes\/\d+$/)
  const url = page.url()
  fixture("drain", data.token)
  await page.reload()
  await expect(page.getByRole("heading", { name: "2. Elegir hoja y mapear columnas" })).toBeVisible()
  await expect(page.locator('[name="mapping[name]"]')).toHaveValue("0")
  await expect(page.locator('[name="mapping[phone]"]')).toHaveValue("1")
  await expect(page.locator('[name="mapping[address]"]')).toHaveValue("2")
  await page.getByRole("button", { name: "Procesar direcciones", exact: true }).click()
  await expect(page.locator("progress")).toBeVisible()
  fixture("drain", data.token)
  await page.reload()
  await expect(page.getByRole("heading", { name: "3. Revisar resultados" })).toBeVisible()
  return url
}
async function importProducts(page) {
  await page.goto("/admin/productos")
  await page.getByRole("link", { name: "Importar CSV / Excel" }).click()
  await page.locator('input[type="file"]').setInputFiles(path.join(examples, "productos_demo.xlsx"))
  await page.getByRole("button", { name: /Cargar|Previsualizar/ }).click()
  await expect(page.getByRole("heading", { name: "Previsualización de productos" })).toBeVisible()
  await expect(page.locator('[name="mapping[package_content_unit]"]')).toHaveValue("4")
  await expect(page.locator("tbody tr")).toHaveCount(16)
  await expect(page.locator("tbody tr").filter({ hasText: "HAR-025" })).toContainText("bag")
  await page.getByRole("button", { name: "Confirmar importación", exact: true }).click()
  await expect(page.getByText("Se importaron 16 productos correctamente.")).toBeVisible()
}
async function createDriver(page, name, email, password) {
  await page.goto("/admin/repartidores/nuevo")
  await page.getByLabel("Nombre y apellido").fill(name)
  await page.getByLabel("Email de acceso").fill(email)
  await page.getByLabel("Contraseña inicial").fill(password)
  await page.getByRole("button", { name: "Crear repartidor" }).click()
  await expect(page.getByRole("heading", { name: `Ya podés asignarle rutas a ${name}.` })).toBeVisible()
}
async function merchandise(page, products, quantityLabel) {
  for (let i = 0; i < products.length; i++) {
    if (i) await page.getByRole("button", { name: "+ Agregar producto o ítem manual", exact: true }).click()
    const row = page.locator("fieldset.merchandise-row").nth(i)
    if (await row.getByLabel("Producto del catálogo o ítem manual").locator("option").filter({ hasText: products[i] }).count() === 0) {
      await row.getByRole("searchbox", { name: "Buscar producto" }).fill(products[i])
      await expect(row.getByLabel("Producto del catálogo o ítem manual").locator("option").filter({ hasText: products[i] })).toHaveCount(1)
    }
    const option = row.getByLabel("Producto del catálogo o ítem manual").locator("option").filter({ hasText: products[i] })
    await row.getByLabel("Producto del catálogo o ítem manual").selectOption(await option.getAttribute("value"))
    await expect(row.getByLabel("Descripción *", { exact: true })).toHaveValue(products[i])
    await row.getByLabel(quantityLabel).fill(String(i + 2))
  }
}
async function schedule(page, customer, weekday, start, end, monday) {
  await page.goto(`/admin/clientes/${customer.id}`)
  await page.getByRole("link", { name: /Nueva programación|Agregar programación/ }).click()
  await page.getByLabel("Día semanal").selectOption(String(weekday))
  await page.getByLabel("Desde *", { exact: true }).fill(monday)
  await page.getByLabel("Franja: inicio").fill(start)
  await page.getByLabel("Franja: fin").fill(end)
  await merchandise(page, ["Harina bolsa 25 kg", "Gaseosa 2 litros"], "Cantidad habitual")
  await page.getByRole("button", { name: "Guardar programación" }).click()
  await expect(page.getByText("Programación creada correctamente.")).toBeVisible()
}
async function generate(page, date) {
  await page.goto("/admin/entregas")
  await page.getByText("Preparar obligaciones recurrentes", { exact: true }).click()
  await page.getByLabel("Fecha a preparar").fill(date)
  await page.getByRole("button", { name: "Preparar entregas y visitas", exact: true }).click()
  await expect(page.getByText(/Programaciones procesadas/)).toBeVisible()
}
async function createRun(page, date, name, driver, orderIds) {
  await page.goto(`/admin/repartos/new?date=${date}`)
  for (const id of orderIds) await page.locator(`input[name="order_ids[]"][value="${id}"]`).check()
  await page.getByRole("button", { name: "Armar ruta", exact: true }).click()
  await expect(page.locator(".daily-planning-run").last()).toBeVisible()
  for (const id of orderIds) await expect(page.locator(`.daily-planning-order[data-order-id="${id}"]`)).toHaveCount(0)
  const card = page.locator(".daily-planning-run").last()
  await expect(card).toContainText(`${orderIds.length} ${orderIds.length === 1 ? "parada" : "paradas"}`)
  const detail = card.locator(".daily-planning-run-detail")
  if (!(await detail.evaluate(element => element.open))) await card.locator(".daily-planning-run-focus").click()
  await card.locator('input[name="delivery_run[name]"]').fill(name)
  await card.locator('select[name="delivery_run[driver_id]"]').selectOption(String(driver.id))
  await card.getByRole("button", { name: "Guardar borrador" }).click()
  await expect(page.locator(".daily-planning-run").last()).toContainText(name)
  const updatedDetail = page.locator(".daily-planning-run").last().locator(".daily-planning-run-detail")
  if (!(await updatedDetail.evaluate(element => element.open))) await page.locator(".daily-planning-run").last().locator(".daily-planning-run-focus").click()
  await page.locator(".daily-planning-run").last().locator(".daily-planning-publication > summary").click()
  page.once("dialog", dialog => dialog.accept())
  await page.locator(".daily-planning-run").last().getByRole("button", { name: "Publicar ruta con orden actual", exact: true }).click()
  await expect(page.locator(".planning-general-follow:visible, .planning-publication-success:not([hidden]) a").first()).toHaveAttribute("href", /\/admin\/operaciones\?date=.*run_id=/)
}

test("onboarding completo: plataforma → Excel → geocodificación → catálogo → repartidores → planificación → PWA y aislamiento", async ({ page, browser }, testInfo) => {
  test.skip(process.env.PWA_TEST_SERVER !== "1", "Requires the isolated managed test server")
  test.setTimeout(900000)
  const data = fixture("bootstrap")
  const other = { ...data, token: `${data.token}-otra`, email: `${data.token}-otra@admin.test` }
  let otherContext
  try {
    await login(page, data.platform_email, data.password, true)
    await createCompany(page, data)
    expect(inspect(data).customers).toHaveLength(0)
    expect(inspect(data).administrator.role).toBe("administrator")
    await page.getByRole("button", { name: "Cerrar sesión de plataforma" }).click()
    await expect(page).toHaveURL(/\/plataforma\/session\/new$/)
    await expect(page).toHaveURL(/\/plataforma\/session\/new$/)
    await login(page, data.email, data.password)
    await expect(page.locator("body")).toContainText(`Distribuidora ${data.token}`)

    const importUrl = await importCustomers(page, data, "clientes_demo.xlsx")
    expect(inspect(data).imports[0].precision).toEqual({ approximate: 24, unlocated: 6 })
    await page.goto(`${importUrl}?q=${encodeURIComponent(source.customers[20].name)}`)
    await page.getByRole("link", { name: /Revisar fila/ }).click()
    await page.getByRole("button", { name: "Ver este candidato en el mapa" }).first().click()
    await expect(page.locator(".customer-map-pin")).toHaveCount(1)
    await page.locator('[name="next"]').uncheck()
    await page.getByRole("button", { name: "Confirmar manualmente la ubicación" }).click()
    await expect(page.locator('.import-summary-item[href*="manual"] strong')).toHaveText("1")
    for (const i of [0, 1]) {
      await page.goto(`${importUrl}?q=${encodeURIComponent(source.customers[i].name)}`)
      await page.getByRole("link", { name: /Revisar fila/ }).click()
      await page.getByRole("button", { name: "Ver este candidato en el mapa" }).first().click()
      await page.locator('[name="next"]').uncheck()
      await page.getByRole("button", { name: "Confirmar manualmente la ubicación" }).click()
    }
    await page.locator('[name="acknowledge_pending"]').check()
    await page.getByRole("button", { name: "Confirmar importación", exact: true }).click()
    fixture("drain", data.token)
    await page.reload()
    await expect(page.getByRole("heading", { name: "Importación confirmada", exact: true })).toBeVisible()
    await request(page, `${new URL(importUrl).pathname}/confirm`, "POST")
    fixture("drain", data.token)
    let state = inspect(data)
    expect(state.customers).toHaveLength(30)
    expect(state.customers.filter(row => row.routing)).toHaveLength(3)
    expect(state.customers.filter(row => row.location_verification === "pending").every(row => !row.latitude && !row.longitude)).toBe(true)
    expect(state.imports[0].summary).toMatchObject({ created: 30, manual: 3, pending_location: 27, approximate: 21, unlocated: 6 })
    await page.getByRole("link", { name: "Ver clientes", exact: true }).click()
    await expect(page.getByRole("heading", { name: "Clientes", exact: true })).toBeVisible()
    await page.goto(`/admin/clientes/${state.customers[0].id}`)
    await expect(page.locator(".customer-map")).toBeVisible()

    await importProducts(page)
    await importProducts(page)
    state = inspect(data)
    expect(state.products).toHaveLength(16)
    expect(state.products.map(row => row.sku).sort()).toEqual(source.products.map(row => row.sku).sort())
    expect(state.products.find(row => row.sku === "HAR-025")).toMatchObject({ unit: "bag", package_content_unit: "kg", package_content_quantity: "25.0" })
    for (const [i, name] of ["Juan Rodríguez", "Camila Fernández", "Martín López"].entries()) {
      await createDriver(page, name, `${data.token}-driver${i}@piloto.test`, data.password)
    }
    state = inspect(data)
    expect(state.drivers.map(row => row.name)).toEqual(["Juan Rodríguez", "Camila Fernández", "Martín López"])
    expect(state.drivers.every(row => row.role === "driver" && row.status === "active" && row.company_id === state.id)).toBe(true)
    // Exercise the complete workflow through the UI for representative customers;
    // volume and grouping are covered by dedicated planner tests.
    const plannedCustomers = [0, 1, 20].map(index => state.customers.find(row => row.name === source.customers[index].name))
    expect(plannedCustomers.every(row => row?.routing)).toBe(true)
    await schedule(page, plannedCustomers[0], 1, "08:00", "12:00", data.monday)
    await schedule(page, plannedCustomers[1], 1, "14:00", "18:00", data.monday)
    await schedule(page, plannedCustomers[2], 2, "09:00", "13:00", data.monday)
    const datePlus = days => { const date = new Date(`${data.monday}T12:00:00Z`); date.setUTCDate(date.getUTCDate() + days); return date.toISOString().slice(0, 10) }
    await generate(page, data.monday)
    await generate(page, data.monday)
    await generate(page, datePlus(1))
    await generate(page, datePlus(2))
    state = inspect(data)
    expect(state.schedules).toHaveLength(3)
    expect(state.orders).toHaveLength(3)
    expect(state.orders[0]).toMatchObject({ start: "08:00", end: "12:00", quantities: ["2.0", "3.0"] })
    for (let i = 0; i < 3; i++) await createRun(page, i === 2 ? datePlus(1) : data.monday, `Onboarding hoja ${i + 1}`, state.drivers[i], [state.orders[i].id])
    // The PWA intentionally executes today's work. Add a real punctual order
    // for today as well, so this test works on every weekday without time travel.
    await page.goto("/admin/entregas/nueva")
    await page.getByRole("searchbox", { name: "Buscar cliente" }).fill(state.customers[0].name)
    await expect(page.getByLabel("Cliente *", { exact: true }).locator(`option[value="${state.customers[0].id}"]`)).toHaveCount(1)
    await page.getByLabel("Cliente *", { exact: true }).selectOption(String(state.customers[0].id))
    await page.getByLabel("Fecha de entrega").fill(data.today)
    await merchandise(page, ["Harina bolsa 25 kg", "Gaseosa 2 litros"], "Cantidad solicitada")
    await page.getByRole("button", { name: "Guardar entrega", exact: true }).click()
    await expect(page.getByText(/Entrega creada/)).toBeVisible()
    state = inspect(data)
    const punctual = state.orders.at(-1)
    await createRun(page, data.today, "Onboarding jornada de hoy", state.drivers[0], [punctual.id])
    state = inspect(data)
    expect(state.runs.map(run => run.visits.length)).toEqual([1, 1, 1, 1])
    expect(state.runs.every(run => run.status === "assigned" && !run.blocked)).toBe(true)
    await logout(page)
    await login(page, state.drivers[0].email_address, data.password)
    const run = state.runs.at(-1), visit = run.visits[0]
    await page.goto(`/repartidor?run_id=${run.id}`)
    await expect(page.locator('[data-repartidor-target="syncStatus"]')).toContainText("Datos descargados", { timeout: 30000 })
    await page.getByRole("button", { name: "Iniciar recorrido" }).click()
    await page.locator('[data-repartidor-target="nav"][data-tab="deliveries"]').click()
    await page.locator(`.delivery-item[data-visit-id="${visit.id}"]`).click()
    const dialog = page.locator(`#visit-${visit.id}`)
    await expect(dialog.getByRole("button", { name: "Guardar visita", exact: true })).toBeEnabled()
    for (let i = 0; i < visit.items.length; i++) await dialog.locator(`#quantity-${visit.items[i]}`).fill(String(i + 2))
    await dialog.locator('input[type="checkbox"]').check()
    await dialog.getByRole("button", { name: "Guardar visita", exact: true }).click()
    await expect(dialog).not.toBeVisible()
    await expect.poll(() => inspect(data).operations, { timeout: 30000 }).toContain("synced")
    expect(inspect(data).runs.at(-1).visits[0].status).toBe("completed")
    expect(await page.evaluate(() => navigator.permissions.query({ name: "geolocation" }).then(permission => permission.state))).not.toBe("granted")
    await logout(page)
    await login(page, state.drivers[1].email_address, data.password)
    const ownResponse = await page.goto(`/repartidor/hojas/${state.runs[1].id}`)
    expect(ownResponse.status()).toBe(200)
    await expect(page.getByRole("heading", { name: "Onboarding hoja 2" })).toBeVisible()
    expect((await page.goto(`/repartidor/hojas/${run.id}`)).status()).toBe(404)
    await page.goto("/repartidor")
    expect((await request(page, `/repartidor/visitas/${visit.id}`, "PATCH", { "visit[status]": "closed", "visit[notes]": "Manipulado" })).status).toBe(404)
    await logout(page)
    await login(page, data.email, data.password)
    await page.goto(`/admin/repartos/${run.id}`)
    await expect(page.locator(".visit-card .chip")).toContainText("Completado")

    otherContext = await browser.newContext({ baseURL: new URL(page.url()).origin })
    const otherPage = await otherContext.newPage()
    await login(otherPage, data.platform_email, data.password, true)
    await createCompany(otherPage, other)
    await otherPage.getByRole("button", { name: "Cerrar sesión de plataforma" }).click()
    await expect(otherPage).toHaveURL(/\/plataforma\/session\/new$/)
    await login(otherPage, other.email, other.password)
    for (const url of [`/admin/clientes/${state.customers[0].id}`, `/admin/importaciones-clientes/${state.imports[0].id}`, `/admin/importaciones-productos/${state.product_import_id}`, `/admin/repartos/${run.id}`]) expect((await otherPage.goto(url)).status()).toBe(404)
    await otherPage.goto("/admin")
    expect((await request(otherPage, `/admin/productos/${state.products[0].id}`, "PATCH", { "product[name]": "Intruso", "product[company_id]": String(inspect(other).id) })).status).toBe(404)
    await otherPage.goto("/plataforma")
    await expect(otherPage).toHaveURL(/plataforma\/session\/new/)
    await otherPage.goto("/admin")
    await createDriver(otherPage, "Repartidor otra empresa", `${other.token}@driver.test`, other.password)
    const foreignDriver = inspect(other).drivers[0]
    await page.goto(`/admin/repartos/${state.runs[0].id}/edit`)
    const runRevision = await page.locator('[name="run_revision"]').inputValue()
    expect((await request(page, `/admin/repartos/${state.runs[0].id}`, "PATCH", { run_revision: runRevision, "delivery_run[driver_id]": String(foreignDriver.id), "delivery_run[company_id]": String(inspect(other).id) })).status).toBe(404)
    expect(inspect(data).runs[0].driver_id).toBe(state.drivers[0].id)
    await testInfo.attach("onboarding-results", { body: JSON.stringify(inspect(data), null, 2), contentType: "application/json" })
  } finally {
    await otherContext?.close()
    for (const record of [other, data]) fixture("cleanup", record.token)
  }
})

test("Excel mínimo: extrae localidad de Dirección sin inventar coordenadas", async ({ page }) => {
  test.skip(process.env.PWA_TEST_SERVER !== "1", "Requires the isolated managed test server")
  const data = fixture("bootstrap")
  try {
    await login(page, data.platform_email, data.password, true)
    await createCompany(page, data)
    await page.getByRole("button", { name: "Cerrar sesión de plataforma" }).click()
    await expect(page).toHaveURL(/\/plataforma\/session\/new$/)
    await login(page, data.email, data.password)
    await importCustomers(page, data, "clientes_demo_minimo.xlsx")
    await page.locator('[name="acknowledge_pending"]').check()
    await page.getByRole("button", { name: "Confirmar importación", exact: true }).click()
    fixture("drain", data.token)
    await page.reload()
    await expect(page.getByRole("heading", { name: "Importación confirmada", exact: true })).toBeVisible()
    const customers = inspect(data).customers
    expect(customers).toHaveLength(6)
    expect(customers.map(row => row.city)).toEqual(source.customers.slice(0, 6).map(row => row.city))
    expect(customers.every(row => row.location_verification === "pending" && !row.routing && !row.latitude && !row.longitude)).toBe(true)
    expect(customers[0].address).toBe("Mitre 450, Adrogué, Buenos Aires")
  } finally { fixture("cleanup", data.token) }
})

test("Solid Queue procesa lectura, preparación, geocodificación y confirmación asíncronas", async () => {
  test.skip(process.env.PWA_TEST_SERVER !== "1", "Requires the isolated managed test server")
  test.setTimeout(120000)
  const result = execFileSync("bin/rails", ["runner", "test/browser/onboarding_queue_check.rb"], {
    encoding: "utf8", env: { ...process.env, RAILS_ENV: "test", CI: "" }
  }).trim().split("\n").at(-1)
  expect(JSON.parse(result)).toEqual({ solid_queue: "OK", finished_jobs: 4, customers: 6, state: "completed" })
})
