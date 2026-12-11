import { test, expect } from "@playwright/test"
import { execFileSync } from "node:child_process"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/route_workspace_fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

async function login(page, data) {
  // Browser fixtures share a development server; isolate their login throttle buckets.
  await page.route("**/session", route => route.continue({ headers: { ...route.request().headers(), "X-Forwarded-For": `198.51.100.${data.company_id % 200 + 1}` } }))
  await page.goto("/session/new")
  await page.locator('[name="email_address"]').fill(data.email)
  await page.locator('[name="password"]').fill(data.password)
  await page.getByRole("button", { name: "Ingresar", exact: true }).click()
  await page.waitForURL(url => url.pathname.startsWith("/admin"))
}

async function loginDriver(page, data) {
  await page.route("**/session", route => route.continue({ headers: { ...route.request().headers(), "X-Forwarded-For": `203.0.113.${data.company_id % 200 + 1}` } }))
  await page.goto("/session/new")
  await page.locator('[name="email_address"]').fill(data.driver_email)
  await page.locator('[name="password"]').fill(data.password)
  await page.getByRole("button", { name: "Ingresar", exact: true }).click()
  await page.waitForURL(url => url.pathname.startsWith("/repartidor"))
}

test("twelve orders form eight stops in the desktop and mobile workspace, then save a draft", async ({ page }) => {
  test.setTimeout(150000)
  const data = fixture("create")
  try {
    await login(page, data)
    await page.setViewportSize({ width: 1440, height: 900 })
    await page.goto(`/admin/repartos/new?date=${data.date}`)
    await expect(page).toHaveURL(/\/admin\/planificar-rutas/)
    await expect(page.locator(".daily-planning-order")).toHaveCount(12)
    await page.getByRole("button", { name: "Seleccionar visibles" }).click()
    await expect(page.locator('[data-daily-planning-target="selectionCount"]')).toContainText("12 pedidos seleccionados")
    await page.getByRole("button", { name: "Agregar a hoja" }).click()
    await expect(page.locator(".daily-planning-run")).toHaveCount(1)
    const runId = fixture("inspect", data.company_id).runs[0].id
    await page.goto(`/admin/repartos/${runId}/planificar`)
    await expect(page.locator(".planner-stops .planning-stop")).toHaveCount(8)
    await expect(page.locator('[data-route-workspace-target="count"]')).toContainText("12 entregas · 8 paradas")
    await expect(page.locator(".planner-map .leaflet-marker-icon.planner-pin.chosen")).toHaveCount(8)
    const mapCenter = await page.evaluate(() => {
      const element = document.querySelector('[data-controller="route-workspace"]')
      const controller = window.Stimulus.getControllerForElementAndIdentifier(element, "route-workspace")
      controller.map.setView([-34.82, -58.38], 15, { animate: false })
      return controller.map.getCenter()
    })
    await page.getByRole("button", { name: "Bajar parada 1" }).focus()
    await page.keyboard.press("Enter")
    const centerAfterReorder = await page.evaluate(() => {
      const element = document.querySelector('[data-controller="route-workspace"]')
      return window.Stimulus.getControllerForElementAndIdentifier(element, "route-workspace").map.getCenter()
    })
    expect(centerAfterReorder.lat).toBeCloseTo(mapCenter.lat, 3)
    expect(centerAfterReorder.lng).toBeCloseTo(mapCenter.lng, 3)
    await expect(page.locator(".planner-stops .planning-stop").first()).toContainText("Cliente 2")
    const dragHandle = await page.locator(".planner-stops .planner-drag-handle").first().boundingBox()
    const dropStop = await page.locator(".planner-stops .planning-stop").nth(1).boundingBox()
    await page.mouse.move(dragHandle.x + dragHandle.width / 2, dragHandle.y + dragHandle.height / 2)
    await page.mouse.down()
    await page.mouse.move(dropStop.x + dropStop.width / 2, dropStop.y + dropStop.height / 2, { steps: 8 })
    await page.mouse.up()
    await expect(page.locator(".planner-stops .planning-stop").first()).toContainText("Cliente 1")
    await page.getByRole("button", { name: "Bajar parada 1" }).focus()
    await page.keyboard.press("Enter")
    await expect(page.locator(".planner-stops .planning-stop").first()).toContainText("Cliente 2")
    await page.getByRole("tab", { name: "En esta ruta" }).click()
    await page.getByRole("combobox", { name: "Filtrar por localidad" }).selectOption("Banfield")
    await expect(page.locator(".planner-order:visible")).toHaveCount(6)
    await expect(page.locator('[data-route-workspace-target="count"]')).toContainText("12 entregas · 8 paradas")
    await page.getByRole("combobox", { name: "Filtrar por localidad" }).selectOption("")
    await page.getByRole("searchbox", { name: "Buscar por cliente, dirección o localidad" }).fill("Cliente 1")
    await expect(page.locator(".planner-order:visible")).toHaveCount(2)
    await expect(page.locator('[data-route-workspace-target="count"]')).toContainText("12 entregas · 8 paradas")
    await page.getByRole("searchbox", { name: "Buscar por cliente, dirección o localidad" }).clear()
    await page.screenshot({ path: "tmp/planificador-desktop.png", fullPage: true })
    for (const width of [1024, 768, 390]) {
      await page.setViewportSize({ width, height: 844 })
      await page.waitForTimeout(400)
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
    }
    await expect(page.locator(".planner-map")).toBeVisible()
    await page.screenshot({ path: "tmp/planificador-mobile.png", fullPage: true })
    await page.getByRole("button", { name: "Guardar borrador" }).click()
    await expect(page).toHaveURL(/\/admin\/repartos\/\d+$/, { timeout: 30000 })
    const persisted = fixture("inspect", data.company_id).runs
    expect(persisted).toMatchObject([{ status: "draft", orders: 12, visits: 8, driver_id: null }])
    expect(persisted[0].stop_names.slice(0, 2)).toEqual(["Cliente 2", "Cliente 1"])
  } finally { fixture("cleanup", data.company_id) }
})

test("changing the date clears old selections after confirmation and loads new availability", async ({ page }) => {
  test.setTimeout(90000)
  const data = fixture("create")
  try {
    await login(page, data)
    await page.goto(`/admin/repartos/new?date=${data.date}`)
    await page.locator('.daily-planning-order input[type="checkbox"]').first().check()
    await expect(page.locator('[data-daily-planning-target="selectionCount"]')).toContainText("1 pedido seleccionado")
    const nextDate = new Date(`${data.date}T12:00:00Z`)
    nextDate.setUTCDate(nextDate.getUTCDate() + 1)
    page.once("dialog", dialog => dialog.accept())
    await page.locator('[data-daily-planning-target="date"]').fill(nextDate.toISOString().slice(0, 10))
    await expect(page.locator(".daily-planning-order")).toHaveCount(0)
    await expect(page.locator('[data-daily-planning-target="selectionCount"]')).toContainText("0 pedidos seleccionados")
  } finally { fixture("cleanup", data.company_id) }
})

test("an OSRM proposal stays out of the driver PWA until explicit publication", async ({ page, browser }) => {
  test.setTimeout(150000)
  const data = fixture("create", "today")
  const driverContext = await browser.newContext()
  try {
    await login(page, data)
    await page.goto(`/admin/repartos/new?date=${data.date}`)
    await page.getByRole("button", { name: "Seleccionar visibles" }).click()
    await page.getByRole("button", { name: "Agregar a hoja" }).click()
    await expect(page.locator(".daily-planning-run")).toHaveCount(1)
    await page.getByRole("button", { name: "Hojas", exact: true }).click()
    const runId = fixture("inspect", data.company_id).runs[0].id
    const card = page.locator(`.daily-planning-run[data-run-id="${runId}"]`)
    const detail = card.locator(".daily-planning-run-detail")
    if (!(await detail.evaluate(element => element.open))) await detail.locator(":scope > summary").click()
    await card.locator('select[name="delivery_run[driver_id]"]').selectOption(String(data.driver_id))
    await card.getByRole("button", { name: "Guardar datos" }).click()
    await expect(page.locator(`.daily-planning-run[data-run-id="${runId}"]`)).toContainText("Repartidor")
    await page.goto(`/admin/repartos/${runId}/planificar`)
    await page.getByRole("button", { name: "Optimizar ruta" }).click()
    await expect(page).toHaveURL(/\/admin\/repartos\/\d+\/optimizacion\/\d+$/, { timeout: 30000 })
    const run = fixture("inspect", data.company_id).runs[0]
    expect(run.status).toBe("draft")
    const driver = await driverContext.newPage()
    await loginDriver(driver, data)
    await driver.goto("/repartidor/api/v1/work")
    const before = JSON.parse(await driver.locator("body").innerText())
    expect(before.packages.map(row => row.id)).not.toContain(run.id)
    fixture("calculate", data.company_id)
    await page.reload()
    await expect(page.getByRole("button", { name: "Publicar ruta propuesta" })).toBeVisible()
    const proposalUrl = page.url()
    await page.getByRole("link", { name: "Volver al planificador" }).click()
    await page.getByRole("button", { name: "Hojas", exact: true }).click()
    const routeCard = page.locator(`.daily-planning-run[data-run-id="${run.id}"]`)
    await expect(routeCard).toBeVisible()
    const routeDetails = routeCard.locator(".daily-planning-run-detail")
    if (!(await routeDetails.evaluate(element => element.open))) await routeDetails.locator(":scope > summary").click()
    await expect(routeCard.locator(".daily-planning-review")).toContainText("Propuesta:")
    await page.goto(`/admin/repartos/${run.id}/planificar`)
    await expect(page.locator('[data-route-workspace-target="distance"]')).toContainText("km estimados")
    await expect(page.locator(".planner-map .leaflet-overlay-pane path")).toHaveCount(1)
    await page.goto(proposalUrl)
    await expect(page.getByRole("button", { name: "Publicar ruta propuesta" })).toBeVisible()
    page.once("dialog", dialog => dialog.accept())
    await page.getByRole("button", { name: "Publicar ruta propuesta" }).click()
    await expect(page).toHaveURL(new RegExp(`/admin/repartos/${run.id}$`), { timeout: 30000 })
    expect(fixture("inspect", data.company_id).runs[0]).toMatchObject({ status: "assigned", proposal_status: "applied" })
    await driver.reload()
    const work = JSON.parse(await driver.locator("body").innerText())
    expect(work.packages.map(row => row.id)).toContain(run.id)
  } finally { await driverContext.close(); fixture("cleanup", data.company_id) }
})
