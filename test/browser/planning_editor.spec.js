import { test, expect } from "@playwright/test"
import { mkdirSync } from "node:fs"
import { fixture, login, refresh, review, publish, save } from "./planning_test_helpers.js"
const source = "planning_editor_fixtures"

test("Lima se prepara sin escritura, comparte mapa y revisión y confirma su punto en contexto", async ({ page }) => {
  test.setTimeout(150000)
  const data = fixture("create_lima", "", source)
  const errors = []; page.on("pageerror", error => errors.push(error.message)); page.on("console", message => { if (message.type() === "error" && /Error (connecting|invoking)/.test(message.text())) errors.push(message.text()) })
  try {
    await login(page, data.manager_email, data.password)
    await page.setViewportSize({ width: 1877, height: 825 })
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await expect(page.locator(".planning-stop")).toContainText("Lima Market")
    await expect(page.locator(".planning-stop")).toContainText("3 cajas · 7,25 litros")
    await expect(page.locator(".planning-stop")).toContainText("Meeks 1350, Temperley")
    await expect(page.locator(".planning-stop")).toContainText("Preferido · 10:30")
    await expect(page.locator(".planning-map")).toBeVisible()
    await expect(page.locator(".leaflet-container")).toHaveCount(1)
    expect(fixture("inspect_editor", data.company_id, source).runs).toEqual([])
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    mkdirSync("tmp/planning-redesign", { recursive: true })
    await page.screenshot({ path: "tmp/planning-redesign/phase1-lima-1877-light.png", animations: "disabled" })
    for (const [width, height] of [[1877, 825], [1366, 768], [390, 844]]) {
      await page.setViewportSize({ width, height })
      await page.locator('[data-daily-planning-target="editorScroll"]').evaluate(element => { element.scrollTop = 0 })
      for (const theme of ["light", "dark"]) {
        await page.evaluate(theme => window.RutaHoyTheme.set(theme), theme)
        await expect(page.getByRole("button", { name: "Guardar borrador", exact: true })).toBeInViewport()
        expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
        if (width === 390) {
          const title = await page.getByRole("heading", { name: "Planificar rutas", exact: true }).boundingBox()
          expect(title.width).toBeGreaterThan(300); expect(title.height).toBeLessThan(60)
        }
        await page.screenshot({ path: `tmp/planning-redesign/lima-${width}-${theme}.png`, animations: "disabled" })
      }
    }
    await page.setViewportSize({ width: 1877, height: 825 })
    await page.locator('#planning-driver').selectOption(String(data.driver_ids[0]))
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    expect(fixture("inspect_editor", data.company_id, source).runs).toEqual([])
    await page.getByRole("button", { name: "Ubicar", exact: true }).last().click()
    await page.getByLabel("Latitud", { exact: true }).fill("-34.768")
    await page.getByLabel("Longitud", { exact: true }).fill("-58.402")
    await page.getByRole("button", { name: "Confirmar punto" }).click()
    await expect(page.locator('.planning-location')).toBeHidden()
    await expect(page.locator(".planning-stop")).toHaveCount(1)
    await expect(page.locator(".planning-selected-pin")).toHaveCount(1)
    await expect(page.locator("#planning-driver")).toHaveValue(String(data.driver_ids[0]))
    await expect(page.getByRole("button", { name: "Calcular en este orden" })).toBeVisible()
    for (const origin of ["open", "company"]) {
      await page.getByRole("button", { name: "Editar", exact: true }).click()
      await page.locator('[name="origin"]').selectOption(origin)
      await page.getByRole("button", { name: "Aplicar opciones" }).click()
      await expect(page.getByRole("button", { name: "Calcular en este orden" })).toHaveCount(origin === "company" ? 1 : 0)
      await expect(page.locator('[data-daily-planning-target="primary"]')).toHaveText("Revisar ruta →")
      expect(fixture("inspect_editor", data.company_id, source).runs).toEqual([])
    }
    await review(page)
    await expect(page.locator('[data-review-summary]')).toContainText("1 parada · 1 entrega · 0 visitas")
    expect(fixture("inspect_editor", data.company_id, source).runs[0].status).toBe("draft")
    await publish(page)
    const state = fixture("inspect_editor", data.company_id, source)
    expect(state.runs).toHaveLength(1); expect(state.runs[0].status).toBe("assigned")
    await expect(page.getByRole("link", { name: "Ver seguimiento →", exact: true })).toHaveAttribute("href", new RegExp(`date=${data.date}.*run_id=${state.runs[0].id}`))
    expect(errors).toEqual([])
  } finally { fixture("cleanup", data.company_id, source) }
})

test("la preselección inicial permite cambiar fecha sin aviso y quitarla no cancela el pedido", async ({ page }) => {
  const data = fixture("create_lima", "", source)
  try {
    await login(page, data.manager_email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    const dialogs = []; page.on("dialog", async dialog => { dialogs.push(dialog.message()); await dialog.accept() })
    await page.getByRole("link", { name: "Día siguiente", exact: true }).click()
    await page.waitForURL(url => url.searchParams.get("date") !== data.date)
    expect(dialogs).toEqual([])
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await page.getByLabel("Opciones de Lima Market").click()
    await page.getByRole("button", { name: "Quitar de la preparación" }).click()
    await expect(page.locator(".planning-stop")).toHaveCount(0)
    const state = fixture("inspect_editor", data.company_id, source)
    expect(state.runs).toEqual([]); expect(state.orders[0][2]).toBe("pending")
  } finally { fixture("cleanup", data.company_id, source) }
})

test("cinco repartidores reciben solo sus doce sugeridos y el pie permanece accesible en ambos temas", async ({ page }) => {
  test.setTimeout(180000)
  const data = fixture("create_sixty", "", source)
  try {
    await login(page, data.manager_email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    for (const [index, id] of data.driver_ids.entries()) {
      await page.locator("#planning-driver").selectOption(String(id))
      if (index) await page.getByRole("button", { name: "Reemplazar la selección libre" }).click()
      await expect(page.locator(".planning-stop")).toHaveCount(12)
      const chosen = await page.locator(".planning-stop").evaluateAll(rows => rows.flatMap(row => JSON.parse(row.dataset.orderIds)))
      expect(chosen).toEqual(data.order_ids.filter((_, orderIndex) => orderIndex % 5 === index).map(String))
    }
    expect(fixture("inspect_editor", data.company_id, source).runs).toEqual([])
    for (const [width, height] of [[1877, 825], [1366, 768], [390, 844]]) {
      await page.setViewportSize({ width, height })
      await page.locator('[data-daily-planning-target="editorScroll"]').evaluate(element => { element.scrollTop = 0 })
      for (const theme of ["light", "dark"]) {
        await page.evaluate(theme => window.RutaHoyTheme.set(theme), theme)
        await expect(page.locator("html")).toHaveAttribute("data-theme", theme)
        await expect(page.getByRole("button", { name: "Guardar borrador", exact: true })).toBeInViewport()
        expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
        if (width > 760) {
          await expect(page.locator(".planning-map")).toBeVisible()
          await expect(page.locator(".planning-selected-pin")).toHaveCount(12)
          const editor = await page.locator(".planning-editor").boundingBox(), map = await page.locator(".planning-map").boundingBox()
          expect(map.x).toBeGreaterThanOrEqual(editor.x + editor.width - 1)
          await expect.poll(() => page.locator('.planning-selected-pin').evaluateAll(markers => markers.every(marker => {
            const point = marker.getBoundingClientRect(), map = marker.closest('.planning-map').getBoundingClientRect()
            return point.top >= map.top && point.bottom <= map.bottom && point.left >= map.left && point.right <= map.right
          }))).toBe(true)
        }
        await page.screenshot({ path: `tmp/planning-redesign/many-${width}-${theme}.png`, animations: "disabled" })
      }
      await page.locator('[data-daily-planning-target="editorScroll"]').evaluate(element => { element.scrollTop = element.scrollHeight })
      await expect(page.locator(".planning-stop").last()).toBeInViewport()
      await expect(page.getByRole("button", { name: "Guardar borrador", exact: true })).toBeInViewport()
      if (width <= 760) {
        await page.getByRole("button", { name: "Ver mapa", exact: true }).click()
        await expect(page.locator(".planning-map")).toBeVisible()
        await page.getByRole("button", { name: "Volver a la ruta", exact: false }).click()
        await expect(page.getByRole("button", { name: "Ver mapa", exact: true })).toBeFocused()
        await expect(page.locator(".planning-stop").last()).toBeInViewport()
      }
    }
    await page.setViewportSize({ width: 1366, height: 768 })
    await save(page)
    const state = fixture("inspect_editor", data.company_id, source)
    expect(state.runs).toHaveLength(1); expect(state.runs[0].order_ids).toHaveLength(12)
    expect(state.orders.filter(row => row[1] === null)).toHaveLength(48)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&driver_id=${data.driver_ids[0]}`)
    await expect(page.locator("#planning-driver")).toHaveValue(String(data.driver_ids[0]))
    await expect(page.locator(".planning-stop")).toHaveCount(12)
    const idsFor = index => data.order_ids.filter((_, orderIndex) => orderIndex % 5 === index).map(String)
    const visibleIds = () => page.locator(".planning-stop").evaluateAll(rows => rows.flatMap(row => JSON.parse(row.dataset.orderIds)))
    expect(await visibleIds()).toEqual(idsFor(0))
    await page.goto(`/admin/planificar-rutas?date=${data.date}&run_id=${state.runs[0].id}&driver_id=${data.driver_ids[0]}`)
    await expect(page.locator("#planning-driver")).toHaveValue(String(data.driver_ids[4]))
    expect(await visibleIds()).toEqual(idsFor(4))
    expect(fixture("inspect_editor", data.company_id, source).runs).toHaveLength(1)
  } finally { fixture("cleanup", data.company_id, source) }
})

test("el pedido, la salida y la vuelta sobreviven dos correcciones externas y un estado 200", async ({ page }) => {
  test.setTimeout(150000)
  const data = fixture("create_lima", "", source)
  try {
    await login(page, data.manager_email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await save(page)
    const runId = fixture("inspect_editor", data.company_id, source).runs[0].id
    await page.getByRole("button", { name: "Editar", exact: true }).click()
    await page.locator('[name="departure"]').fill("09:15")
    await page.getByRole("button", { name: "Aplicar opciones" }).click()
    for (let attempt = 0; attempt < 2; attempt++) {
      await page.getByLabel("Opciones de Lima Market").click()
      await page.getByRole("button", { name: "Ver detalle y pedidos" }).click()
      await page.getByRole("link", { name: "Revisar dirección del cliente" }).click()
      await page.getByRole("link", { name: "Cancelar", exact: true }).click()
      await expect(page.locator('[data-daily-planning-target="settingsSummary"]')).toContainText("09:15")
      await expect(page.locator(".planning-stop")).toHaveCount(1)
      await expect(page).toHaveURL(new RegExp(`date=${data.date}`))
      const response = page.waitForResponse(response => response.url().includes("/estado") && response.status() === 200)
      await refresh(page); await response
    }
    await save(page)
    const state = fixture("inspect_editor", data.company_id, source)
    expect(state.runs).toHaveLength(1); expect(state.runs[0]).toMatchObject({ id: runId, departure: "09:15", order_ids: data.order_ids })
  } finally { fixture("cleanup", data.company_id, source) }
})

test("sin Leaflet se puede cancelar o confirmar por teclado y revisar la ruta manual", async ({ page }) => {
  const data = fixture("create_lima", "", source)
  try {
    await page.route("**/assets/leaflet-*.js", route => route.abort())
    await login(page, data.manager_email, data.password)
    await page.setViewportSize({ width: 1366, height: 768 })
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await expect(page.locator('[data-daily-planning-target="mapStatus"]')).toContainText("Mapa no disponible")
    await page.locator("#planning-driver").selectOption(String(data.driver_ids[0]))
    await page.locator('[data-daily-planning-target="mapIssues"]').getByRole("button", { name: "Ubicar" }).focus()
    await page.keyboard.press("Enter")
    await expect(page.getByLabel("Latitud", { exact: true })).toBeFocused()
    await page.getByRole("button", { name: "Cancelar", exact: true }).click()
    await expect(page.locator('[data-daily-planning-target="mapIssues"]').getByRole("button", { name: "Ubicar" })).toBeFocused()
    await review(page)
    await expect(page.locator('[data-review-metrics]')).toContainText("Sin cálculo vial vigente")
    expect(fixture("inspect_editor", data.company_id, source).runs[0]).toMatchObject({ status: "draft", proposals: 0 })
    await publish(page)
  } finally { fixture("cleanup", data.company_id, source) }
})

test("una publicación pendiente o fallida permanece en planificación y se resuelve con confirmación manual", async ({ page }) => {
  const data = fixture("create_lima", "", source)
  try {
    await login(page, data.manager_email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await page.locator("#planning-driver").selectOption(String(data.driver_ids[0]))
    await save(page)
    fixture("block_pending", data.company_id, source)
    await refresh(page)
    await expect(page.locator('[data-daily-planning-target="calculation"]')).toContainText("Publicación pendiente")
    await expect(page.getByRole("heading", { name: "Todo está asignado" })).toBeHidden()
    await page.getByRole("button", { name: /^Rutas del día/ }).click()
    await expect(page.locator(".planning-day-run")).toContainText("Publicación pendiente")
    await page.getByRole("button", { name: "Cerrar rutas del día" }).click()
    fixture("block_failed", data.company_id, source)
    await refresh(page)
    await expect(page.locator('[data-daily-planning-target="calculation"]')).toContainText("OSRM sin conexión")
    await review(page)
    await publish(page)
    expect(fixture("inspect_editor", data.company_id, source).runs[0].status).toBe("assigned")
  } finally { fixture("cleanup", data.company_id, source) }
})

test("el texto al 200 por ciento conserva los controles y la última parada en móvil", async ({ page }) => {
  const data = fixture("create_lima", "", source)
  try {
    await login(page, data.manager_email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await page.evaluate(() => {
      const elements = [...document.querySelectorAll('.planning-workspace :is(button,label,strong,p,small,summary,select,input,h1,h2)')]
      const sizes = elements.map(element => parseFloat(getComputedStyle(element).fontSize))
      elements.forEach((element, index) => { element.style.fontSize = `${sizes[index] * 2}px`; element.style.lineHeight = '1.4' })
    })
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
    await expect(page.getByRole("button", { name: "Guardar borrador", exact: true })).toBeInViewport()
    await expect(page.locator('[data-daily-planning-target="primary"]')).toBeInViewport()
    expect(await page.locator('.planning-editor-footer .btn').evaluateAll(buttons => buttons.every(button => button.scrollHeight <= button.clientHeight && button.scrollWidth <= button.clientWidth))).toBe(true)
    await page.locator('[data-daily-planning-target="editorScroll"]').evaluate(element => { element.scrollTop = element.scrollHeight })
    await expect(page.locator(".planning-stop")).toBeInViewport()
    await page.screenshot({ path: "tmp/planning-redesign/lima-texto200-390.png", animations: "disabled" })
  } finally { fixture("cleanup", data.company_id, source) }
})
