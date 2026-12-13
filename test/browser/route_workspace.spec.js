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
    await page.evaluate(async () => {
      const root = document.querySelector('[data-controller="daily-planning"]')
      await window.Stimulus.getControllerForElementAndIdentifier(root, "daily-planning").refreshStatus()
    })
    await expect(page.locator('.daily-planning-order input[type="checkbox"]:checked')).toHaveCount(12)
    await page.getByRole("button", { name: /Armar.*ruta/ }).click()
    await expect(page.locator(".daily-planning-run")).toHaveCount(1)
    const runId = fixture("inspect", data.company_id).runs[0].id
    const card = page.locator(`.daily-planning-run[data-run-id="${runId}"]`)
    await expect(card).toContainText("8 paradas · 12 entregas")
    const details = card.locator(".daily-planning-run-detail")
    if (!(await details.evaluate(element => element.open))) await card.locator(".daily-planning-run-focus").click()
    await expect(card.locator(".daily-planning-stops > li")).toHaveCount(8)
    await card.getByRole("button", { name: "Bajar parada 1" }).focus()
    await page.keyboard.press("Enter")
    await expect(card.locator(".daily-planning-stops > li").first()).toContainText("Cliente 2")
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    await page.screenshot({ path: "tmp/planificador-desktop.png", fullPage: true })
    await card.locator(".planning-sheet-close").click()
    await expect(page.locator(".daily-planning")).toHaveAttribute("data-editor-open", "false")
    for (const width of [1024, 768, 390]) {
      await page.setViewportSize({ width, height: 844 })
      await page.waitForTimeout(400)
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
    }
    await page.getByRole("button", { name: "Mapa", exact: true }).click()
    await expect(page.locator(".leaflet-container")).toBeVisible()
    await page.screenshot({ path: "tmp/planificador-mobile.png", fullPage: true })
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
    await page.locator(".planning-filters > summary").click()
    await page.locator('[data-daily-planning-target="search"]').fill("Cliente 1")
    await page.locator(".planning-filters > summary").click()
    await page.locator('.daily-planning-order input[type="checkbox"]').first().check()
    await expect(page.locator('[data-daily-planning-target="selectionCount"]')).toContainText("1 pedido seleccionado")
    const nextDate = new Date(`${data.date}T12:00:00Z`)
    nextDate.setUTCDate(nextDate.getUTCDate() + 1)
    page.once("dialog", dialog => dialog.accept())
    await page.locator(".planning-date-menu > summary").click()
    await page.locator('[data-daily-planning-target="date"]').fill(nextDate.toISOString().slice(0, 10))
    await expect(page.locator(".daily-planning-order")).toHaveCount(0)
    await expect(page.locator('[data-daily-planning-target="selectionCount"]')).toContainText("0 pedidos seleccionados")
    await page.locator(".planning-date-menu > summary").click()
    await page.locator('[data-daily-planning-target="date"]').fill(data.date)
    await expect(page.locator('[data-daily-planning-target="search"]')).toHaveValue("Cliente 1")
    await expect(page.locator('[data-daily-planning-target="selectionCount"]')).toContainText("0 pedidos seleccionados")
  } finally { fixture("cleanup", data.company_id) }
})

test("an OSRM proposal stays out of the driver PWA until explicit publication", async ({ page, browser }) => {
  test.setTimeout(150000)
  const data = fixture("create", "today")
  const driverContext = await browser.newContext()
  try {
    await login(page, data)
    await page.setViewportSize({ width: 1440, height: 900 })
    await page.goto(`/admin/repartos/new?date=${data.date}`)
    await page.getByRole("button", { name: "Seleccionar visibles" }).click()
    await page.getByRole("button", { name: /Armar.*ruta/ }).click()
    await expect(page.locator(".daily-planning-run")).toHaveCount(1)
    const runId = fixture("inspect", data.company_id).runs[0].id
    const card = page.locator(`.daily-planning-run[data-run-id="${runId}"]`)
    const detail = card.locator(".daily-planning-run-detail")
    if (!(await detail.evaluate(element => element.open))) await card.locator(".daily-planning-run-focus").click()
    const previousRevision = await card.getAttribute("data-revision")
    await card.locator('select[name="delivery_run[driver_id]"]').selectOption(String(data.driver_id))
    await card.getByRole("button", { name: "Guardar borrador" }).click()
    await expect(card).not.toHaveAttribute("data-revision", previousRevision)
    await expect(card.locator('select[name="delivery_run[driver_id]"]')).toHaveValue(String(data.driver_id))
    await card.getByRole("button", { name: "Optimizar ruta" }).click()
    await expect(card.locator(".daily-planning-review")).toContainText(/Propuesta #\d+:/, { timeout: 30000 })
    const run = fixture("inspect", data.company_id).runs[0]
    expect(run.status).toBe("draft")
    const driver = await driverContext.newPage()
    await loginDriver(driver, data)
    await driver.goto("/repartidor/api/v1/work")
    const before = JSON.parse(await driver.locator("body").innerText())
    expect(before.packages.map(row => row.id)).not.toContain(run.id)
    fixture("calculate", data.company_id)
    await page.reload()
    const routeCard = page.locator(`.daily-planning-run[data-run-id="${run.id}"]`)
    await expect(routeCard).toBeVisible()
    const routeDetails = routeCard.locator(".daily-planning-run-detail")
    if (!(await routeDetails.evaluate(element => element.open))) await routeCard.locator(".daily-planning-run-focus").click()
    await expect(routeCard.locator(".daily-planning-review")).toContainText(/Propuesta #\d+:/)
    await routeCard.locator(".daily-planning-publication summary").click()
    await expect(routeCard.getByRole("button", { name: "Publicar ruta con orden actual" })).toBeVisible()
    page.once("dialog", dialog => dialog.accept())
    await routeCard.getByRole("button", { name: "Publicar ruta con orden actual" }).click()
    await expect(routeCard).toHaveCount(0, { timeout: 30000 })
    await expect(page.locator(".planning-general-follow:visible, .planning-publication-success:not([hidden]) a").first()).toHaveAttribute("href", /\/admin\/operaciones\?date=.*run_id=/)
    const published = fixture("inspect", data.company_id).runs[0]
    expect(published.status).toBe("assigned")
    expect(published.proposal_status).not.toBe("applied")
    await driver.reload()
    const work = JSON.parse(await driver.locator("body").innerText())
    expect(work.packages.map(row => row.id)).toContain(run.id)
  } finally { await driverContext.close(); fixture("cleanup", data.company_id) }
})
