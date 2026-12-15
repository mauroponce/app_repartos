import { test, expect } from "./playwright_test.js"
import { execFileSync } from "node:child_process"
import { available, refresh, save, publish, requestOptimization } from "./planning_test_helpers.js"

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

test("twelve orders form eight stops in one editor on desktop and mobile and save a draft", async ({ page }) => {
  const data = fixture("create")
  try {
    await login(page, data)
    await page.setViewportSize({ width: 1366, height: 768 })
    await page.goto(`/admin/repartos/new?date=${data.date}`)
    await available(page)
    await expect(page.locator(".planning-available-order")).toHaveCount(12)
    await page.getByRole("button", { name: "Seleccionar visibles" }).click()
    await refresh(page)
    await expect(page.locator('.planning-available-order input:checked')).toHaveCount(12)
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await expect(page.locator(".planning-stop")).toHaveCount(8)
    await page.getByLabel("Opciones de Cliente 1").click()
    await page.getByRole("button", { name: "Bajar una posición" }).focus()
    await page.keyboard.press("Enter")
    await expect(page.locator(".planning-stop").first()).toContainText("Cliente 2")
    await save(page)
    const persisted = fixture("inspect", data.company_id).runs
    expect(persisted).toHaveLength(1)
    expect(persisted[0].status).toBe("draft")
    expect(persisted[0].orders).toBe(12)
    expect(persisted[0].visits).toBe(8)
    for (const width of [1024, 768, 390]) {
      await page.setViewportSize({ width, height: 844 })
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
    }
    await page.locator(".v2-planning .listTab button").click()
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    await page.locator(".planning-mobile-back").click()
    await expect(page.locator(".planning-stop")).toHaveCount(8)
  } finally { fixture("cleanup", data.company_id) }
})

test("changing the date discards edited selection after confirmation and loads availability", async ({ page }) => {
  const data = fixture("create")
  try {
    await login(page, data)
    await page.goto(`/admin/repartos/new?date=${data.date}`)
    await available(page)
    await page.locator('[data-daily-planning-target="search"]').fill("Cliente 1")
    await page.locator('.planning-available-order input').first().check()
    page.once("dialog", dialog => dialog.dismiss())
    await page.getByRole("link", { name: "Día siguiente", exact: true }).click()
    await expect(page).toHaveURL(new RegExp(`date=${data.date}`))
    page.once("dialog", dialog => dialog.accept())
    await page.getByRole("link", { name: "Día siguiente", exact: true }).click()
    await page.waitForURL(url => url.searchParams.get("date") !== data.date)
    await expect(page.locator(".planning-stop")).toHaveCount(0)
    await page.getByRole("link", { name: "Día anterior", exact: true }).click()
    await page.waitForURL(url => url.searchParams.get("date") === data.date)
    await expect(page.locator(".planning-stop")).toHaveCount(0)
  } finally { fixture("cleanup", data.company_id) }
})

test("an OSRM proposal stays out of driver PWA until the visible order is explicitly published", async ({ page, browser }) => {
  const data = fixture("create", "today")
  const driverContext = await browser.newContext()
  try {
    await login(page, data)
    await page.goto(`/admin/repartos/new?date=${data.date}`)
    await available(page)
    await page.getByRole("button", { name: "Seleccionar visibles" }).click()
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await page.locator("#planning-driver").selectOption(String(data.driver_id))
    await requestOptimization(page)
    const run = fixture("inspect", data.company_id).runs[0]
    expect(run.status).toBe("draft")
    const driver = await driverContext.newPage()
    await loginDriver(driver, data)
    await driver.goto("/repartidor/api/v1/work")
    expect(JSON.parse(await driver.locator("body").innerText()).packages.map(row => row.id)).not.toContain(run.id)
    fixture("calculate", data.company_id)
    await refresh(page)
    if (await page.locator('[data-daily-planning-target="review"]').isHidden()) await page.locator('[data-daily-planning-target="primary"]').click()
    await expect(page.locator('[data-daily-planning-target="review"]')).toBeVisible()
    await expect(page.getByRole("button", { name: "Propuesta", exact: true })).toBeVisible()
    await page.getByRole("button", { name: "Orden actual", exact: true }).click()
    await publish(page)
    const published = fixture("inspect", data.company_id).runs[0]
    expect(published.status).toBe("assigned")
    expect(published.proposal_status).not.toBe("applied")
    await driver.reload()
    expect(JSON.parse(await driver.locator("body").innerText()).packages.map(row => row.id)).toContain(run.id)
  } finally { await driverContext.close(); fixture("cleanup", data.company_id) }
})

test("manual review keeps the current order when a late or existing proposal becomes ready", async ({ page }) => {
  const data = fixture("create", "today")
  try {
    await login(page, data)
    await page.goto(`/admin/repartos/new?date=${data.date}`)
    await available(page)
    await page.getByRole("button", { name: "Seleccionar visibles" }).click()
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await page.locator("#planning-driver").selectOption(String(data.driver_id))
    await requestOptimization(page)
    if (await page.locator('[data-daily-planning-target="review"]').isVisible()) await page.getByRole("button", { name: /Editar ruta/ }).click()
    await page.getByRole("button", { name: "Revisar orden manual" }).click()
    await expect(page.locator('[data-daily-planning-target="review"]')).toBeVisible()
    fixture("calculate", data.company_id)
    await refresh(page)
    await expect(page.getByRole("button", { name: "Orden actual" })).toHaveAttribute("aria-pressed", "true")
    await page.getByRole("button", { name: /Editar ruta/ }).click()
    await page.getByRole("button", { name: "Revisar orden manual" }).click()
    await expect(page.getByRole("button", { name: "Orden actual" })).toHaveAttribute("aria-pressed", "true")
    await publish(page)
    expect(fixture("inspect", data.company_id).runs[0]).toMatchObject({ status: "assigned" })
    expect(fixture("inspect", data.company_id).runs[0].proposal_status).not.toBe("applied")
  } finally { fixture("cleanup", data.company_id) }
})

test("a failed optimization leaves an explicit manual route to review", async ({ page }) => {
  const data = fixture("create", "today")
  try {
    await login(page, data)
    await page.goto(`/admin/repartos/new?date=${data.date}`)
    await available(page)
    await page.getByRole("button", { name: "Seleccionar visibles" }).click()
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await page.locator("#planning-driver").selectOption(String(data.driver_id))
    await requestOptimization(page)
    fixture("fail_calculation", data.company_id)
    await refresh(page)
    await expect(page.locator('[data-daily-planning-target="review"]')).toBeHidden()
    await expect(page.getByRole("button", { name: "Revisar orden manual" })).toBeVisible()
    await page.getByRole("button", { name: "Revisar orden manual" }).click()
    await expect(page.locator('[data-daily-planning-target="review"]')).toBeVisible()
    await expect(page.getByRole("button", { name: "Publicar ruta" })).toBeVisible()
  } finally { fixture("cleanup", data.company_id) }
})
