import { test, expect } from "./playwright_test.js"
import { fixture, login, available, chooseOrders, refresh, save, publish } from "./planning_test_helpers.js"

test("el marcador agrupado cambia solo los pedidos visibles y conserva la selección oculta", async ({ page }) => {
  const account = fixture("create"), manager = fixture("operations", account.company_id), group = fixture("planning_filtered_group", account.company_id)
  try {
    await login(page, manager.manager_email, account.password)
    await page.goto(`/admin/planificar-rutas?date=${group.date}`)
    await available(page)
    await page.locator(".planning-picker-filters summary").click()
    await page.locator('[data-daily-planning-target="timeFilter"]').selectOption("morning")
    await page.locator(".planning-mobile-map-toggle").click()
    await expect(page.locator(".realPin:has(.markerBall.available)")).toHaveCount(1)
    await expect(page.locator(".realPin:has(.markerBall.available)")).toHaveAttribute("title", /1 pedido/)
    await page.locator(".realPin:has(.markerBall.available)").click()
    await page.locator(".planning-mobile-back").click()
    await expect(page.locator(`[data-order-id="${group.order_ids[0]}"] input`)).toBeChecked()
    await page.locator('[data-daily-planning-target="timeFilter"]').selectOption("")
    await page.locator(".planning-mobile-map-toggle").click()
    await expect(page.locator(".realPin:has(.markerBall.available)")).toHaveCount(1)
    await page.locator(".planning-mobile-back").click()
    await page.locator('[data-daily-planning-target="timeFilter"]').selectOption("afternoon")
    await expect(page.locator('[data-daily-planning-target="selectionCount"]')).toContainText("1 fuera del filtro")
    await page.locator(".planning-mobile-map-toggle").click()
    await page.locator(".realPin:has(.markerBall.available)").click()
    await page.locator(".planning-mobile-back").click()
    await page.getByRole("button", { name: "Limpiar filtros" }).click()
    await expect(page.locator(".planning-available-order input:checked")).toHaveCount(2)
    await page.locator(`[data-order-id="${group.order_ids[1]}"] input`).uncheck()
    await page.getByRole("button", { name: /Armar ruta/ }).click()
    await save(page)
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await available(page)
    await expect(page.locator(`[data-order-id="${group.order_ids[1]}"]`)).toBeVisible()
    await expect(page.locator(`[data-order-id="${group.order_ids[0]}"] input`)).toBeChecked()
  } finally { fixture("cleanup", account.company_id) }
})

test("daily planner groups orders, reorders by keyboard and preserves work on save failure", async ({ page }) => {
  test.setTimeout(150000)
  const account = fixture("create"), manager = fixture("operations", account.company_id), planning = fixture("daily_planning", account.company_id)
  try {
    await page.setViewportSize({ width: 1366, height: 768 })
    await login(page, manager.manager_email, account.password)
    await page.goto(`/admin/planificar-rutas?date=${planning.date}`)
    await chooseOrders(page, planning.order_ids)
    await expect(page.locator(".planning-stop")).toHaveCount(2)
    await expect(page.locator(".planning-stop").first()).toContainText("2 pedidos en esta parada")
    await expect(page.locator(".planning-map")).toBeVisible()
    await expect(page.locator(".planning-editor")).toBeVisible()
    await page.getByLabel("Opciones de Offline Test Customer").click()
    await page.getByRole("button", { name: "Bajar parada 1" }).focus()
    await page.keyboard.press("Enter")
    await expect(page.locator(".planning-stop").first()).toContainText("Sin coordenadas")
    await page.getByLabel("Opciones de Offline Test Customer").click()
    await save(page)
    const runId = new URL(page.url()).searchParams.get("run_id")
    await page.getByLabel("Opciones de Sin coordenadas").click()
    await page.locator(".planning-stop").filter({ hasText: "Sin coordenadas" }).getByRole("button", { name: "Ver detalle y pedidos" }).click()
    await page.getByRole("button", { name: `Quitar pedido #${planning.order_ids[2]}` }).click()
    await page.route("**/planificar-rutas/preparacion", route => route.abort())
    await page.getByRole("button", { name: "Guardar borrador", exact: true }).click()
    await expect(page.locator(".planning-action-error")).toContainText("Sin conexión con el servidor")
    expect(new URL(page.url()).searchParams.get("run_id")).toBe(runId)
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await page.unroute("**/planificar-rutas/preparacion")
    await page.getByRole("button", { name: "Guardar borrador", exact: true }).click()
    await expect(page.locator('[data-daily-planning-target="notice"]')).toContainText("No se confirmó el cambio")
    await save(page)
    await available(page)
    await expect(page.locator(`[data-order-id="${planning.order_ids[2]}"]`)).toBeVisible()
    await page.getByRole("button", { name: /Armar ruta/ }).click()
    await page.getByLabel("Opciones de Offline Test Customer").click()
    await page.locator(".planning-stop").filter({ hasText: "Offline Test Customer" }).getByRole("button", { name: "Ver detalle y pedidos" }).click()
    await expect(page.getByRole("button", { name: `Quitar pedido #${planning.order_ids[0]}` })).toBeVisible()
    await page.getByRole("button", { name: `Quitar pedido #${planning.order_ids[0]}` }).click()
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await expect(page.locator(".planning-stop")).not.toContainText("2 pedidos")
    await save(page)
  } finally { fixture("cleanup", account.company_id) }
})

test("tile failures remain visible while the editor stays usable", async ({ page }) => {
  const account = fixture("create"), manager = fixture("operations", account.company_id), planning = fixture("daily_planning", account.company_id)
  try {
    await page.route("https://tile.openstreetmap.org/**", route => route.abort())
    await login(page, manager.manager_email, account.password)
    await page.goto(`/admin/planificar-rutas?date=${planning.date}`)
    await chooseOrders(page, [planning.order_ids[0]])
    await page.locator(".planning-mobile-map-toggle").click()
    await expect(page.locator('[data-daily-planning-target="mapStatus"]')).toContainText("Teselas no disponibles")
    await page.locator(".planning-mobile-back").click()
    await save(page)
    await expect(page.locator(".planning-stop")).toHaveCount(1)
  } finally { fixture("cleanup", account.company_id) }
})

test("two administrators preserve local edits and reject a concurrent revision", async ({ page, browser, baseURL }) => {
  test.setTimeout(180000)
  const account = fixture("create"), manager = fixture("operations", account.company_id), planning = fixture("daily_concurrent", account.company_id)
  const context = await browser.newContext({ baseURL }), other = await context.newPage()
  try {
    for (const tab of [page, other]) { await login(tab, manager.manager_email, account.password); await tab.goto(`/admin/planificar-rutas?date=${planning.date}&run_id=${planning.first_run_id}`) }
    await chooseOrders(page, [planning.order_ids[0]])
    await save(page)
    await refresh(other)
    await page.getByRole("button", { name: "Editar", exact: true }).click()
    await page.locator('[name="name"]').fill("Nombre sin guardar")
    await page.getByRole("button", { name: "Aplicar opciones" }).click()
    await other.getByRole("button", { name: "Editar", exact: true }).click()
    await other.locator('[name="name"]').fill("Edición confirmada de otra sesión")
    await other.getByRole("button", { name: "Aplicar opciones" }).click()
    await save(other)
    await refresh(page)
    await expect(page.locator('[data-daily-planning-target="conflict"]')).toBeVisible()
    await expect(page.getByRole("button", { name: "Guardar borrador", exact: true })).toBeDisabled()
    await page.getByRole("button", { name: "Editar", exact: true }).click()
    await expect(page.locator('[name="name"]')).toHaveValue("Nombre sin guardar")
    await page.getByRole("button", { name: "Cerrar opciones" }).click()
    page.once("dialog", dialog => dialog.dismiss())
    await page.getByRole("button", { name: "Descartar edición y actualizar" }).click()
    await expect(page.locator('[data-daily-planning-target="conflict"]')).toBeVisible()
    page.once("dialog", dialog => dialog.accept())
    await page.getByRole("button", { name: "Descartar edición y actualizar" }).click()
    await page.getByRole("button", { name: "Editar", exact: true }).click()
    await expect(page.locator('[name="name"]')).toHaveValue("Edición confirmada de otra sesión")
  } finally { await context.close(); fixture("cleanup", account.company_id) }
})

test("thirty orders become three reviewed manual routes and reach drivers only after publication", async ({ page, browser, baseURL }) => {
  test.setTimeout(240000)
  const account = fixture("create"), manager = fixture("operations", account.company_id), many = fixture("daily_many", account.company_id)
  const runIds = []
  try {
    await login(page, manager.manager_email, account.password)
    await page.goto(`/admin/planificar-rutas?date=${many.date}`)
    for (let group = 0; group < 3; group++) {
      if (group) await page.getByRole("button", { name: /^Rutas del día/ }).click()
      if (group) await page.getByRole("button", { name: "Preparar otra vuelta", exact: true }).last().click()
      await available(page)
      for (let index = 0; index < 10; index++) await page.locator(".planning-available-order input").nth(index).check()
      await page.getByRole("button", { name: /Armar ruta/ }).click()
      await page.locator("#planning-driver").selectOption(String([account.user_id, manager.replacement_id, many.third_driver_id][group]))
      await save(page)
      runIds.push(Number(new URL(page.url()).searchParams.get("run_id")))
      await expect(page.locator(".planning-stop")).toHaveCount(10)
    }
    expect(fixture("daily_many_calculate", account.company_id).routes).toBe(3)
    await refresh(page)
    for (const runId of runIds) {
      await page.getByRole("button", { name: /^Rutas del día/ }).click()
      await page.locator(`.planning-day-run[data-run-id="${runId}"]`).getByRole("button", { name: "Retomar esta vuelta" }).click()
      await expect(page.locator('[data-daily-planning-target="calculation"]')).toContainText("estimado OSRM")
      await page.getByRole("button", { name: "Revisar orden manual" }).click()
      await expect(page.locator('[data-daily-planning-target="review"]')).toBeVisible()
      await publish(page)
    }
    for (const [index, email] of [account.email, manager.replacement_email, many.third_driver_email].entries()) {
      const context = await browser.newContext({ baseURL })
      try { const driver = await context.newPage(); await login(driver, email, account.password); await driver.goto("/repartidor/api/v1/work"); expect(JSON.parse(await driver.locator("body").innerText()).packages.map(row => row.id)).toContain(runIds[index]) }
      finally { await context.close() }
    }
  } finally { fixture("cleanup", account.company_id) }
})
