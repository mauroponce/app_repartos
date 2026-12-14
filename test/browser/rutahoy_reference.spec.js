import { test, expect } from "./playwright_test.js"
import { pathToFileURL } from "node:url"
import { resolve } from "node:path"
import { fixture, login } from "./planning_test_helpers.js"

const reference = process.env.RUTAHOY_REFERENCIA
const artifactDir = process.env.RUTAHOY_CAPTURE_DIR || "tmp/rutahoy-paridad"
test.use({ locale: "es-AR", timezoneId: "America/Argentina/Buenos_Aires", deviceScaleFactor: 1 })

function selectors(state, mobile = false) {
  const directory = ["clientes", "cliente", "repartidores", "repartidor", "productos", "configuracion"].includes(state)
  const result = {
    principal: ".main-shell",
    cabecera: state === "seguimiento" ? ".operations-topbar" : directory ? ".directory-header" : ".planning-header",
    titulo: state === "seguimiento" ? ".operations-topbar h1" : directory ? ".directory-header h1" : ".planning-header h1",
    simbolo: ".branding .brand-logo-symbol",
    logotipo: ".branding .brand-logo-name",
    separador: ".side-nav>.navitem:nth-child(3)"
  }
  for (let i = 1; i <= 6; i++) {
    result[`icono${i}`] = `.side-nav>.navitem:nth-child(${i})>svg`
    result[`texto${i}`] = `.side-nav>.navitem:nth-child(${i})>span`
  }
  if (mobile && !directory) result.panel = state === "seguimiento" ? ".operations-workspace" : ".planning-stage"
  if (state === "cliente" || state === "repartidor") {
    const drawer = state === "cliente" ? ".client-modal" : ".driver-form-dialog"
    Object.assign(result, {
      drawer,
      drawerCabecera: `${drawer} .modal-title`,
      drawerTitulo: `${drawer} .modal-title h1`,
      drawerContenido: state === "cliente" ? ".client-modal .client-body" : ".driver-form-dialog .driver-form-body",
      drawerPie: `${drawer} .form-actions`
    })
    if (state === "cliente") Object.assign(result, { dias: ".customer-weekdays", dia: ".customer-weekdays button" })
  }
  if (state === "pedido") Object.assign(result, {
    drawer: ".quick-stop-panel", drawerCabecera: ".quick-stop-head", drawerTitulo: ".quick-stop-head h2",
    drawerContenido: ".quick-stop-fields", drawerPie: ".quick-stop-actions"
  })
  if (state === "editor" || state === "revision") Object.assign(result, { parada: ".planning-stop", numero: ".planning-stop-number" })
  return result
}

test("la referencia HTML mide las superficies administrativas y los doce estados", async ({ page, browser }) => {
  test.skip(!reference, "Definí RUTAHOY_REFERENCIA con la carpeta local del paquete para ejecutar la auditoría visual")
  test.setTimeout(360000)
  const auditor = pathToFileURL(resolve(reference, "comparar-rutahoy.mjs")).href
  const { compararRutaHoy } = await import(auditor)
  const data = fixture("visual_weekly")
  const empty = fixture("visual_empty")
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, data.email, data.password)
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    const compare = async state => compararRutaHoy(page, { estado: state, tema: "light", dir: artifactDir, selectores: selectors(state) })
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await compare("plan")
    await page.locator('.planning-available [data-action="daily-planning#openQuickStop"]').click()
    await compare("pedido")
    await page.goto(`/admin/operaciones?date=${data.date}`)
    await compare("seguimiento")
    for (const [state, path] of [["clientes", "/admin/clientes"], ["repartidores", "/admin/repartidores"], ["productos", "/admin/productos"], ["configuracion", "/admin/configuracion-empresa/edit"]]) {
      await page.goto(path)
      await compare(state)
    }
    for (const [state, path] of [["cliente", "/admin/clientes"], ["repartidor", "/admin/repartidores"]]) {
      await page.goto(path)
      await page.locator('.directory-header-actions a[data-turbo-frame="modal"]').click()
      await page.locator("dialog.customer-dialog[open]").waitFor()
      if (state === "cliente") {
        for (const day of [1, 7]) {
          const button = page.locator(`.customer-weekdays button[data-weekday="${day}"]`)
          if (await button.getAttribute("aria-pressed") !== "true") await button.click()
        }
      }
      await compare(state)
    }
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await page.locator('[data-action="daily-planning#selectVisible"]').click()
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await compare("editor")
    await page.locator("#planning-driver").selectOption({ label: "Camila Acosta" })
    await page.getByRole("button", { name: "Revisar orden manual" }).click()
    await expect(page.locator(".planning-review")).toBeVisible({ timeout: 30000 })
    await compare("revision")

    const secondContext = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: "es-AR", timezoneId: "America/Argentina/Buenos_Aires" })
    const second = await secondContext.newPage()
    try {
      await login(second, empty.email, empty.password)
      await second.setViewportSize({ width: 1440, height: 900 })
      await second.evaluate(() => window.RutaHoyTheme.set("light"))
      await second.goto(`/admin/planificar-rutas?date=${data.date}`)
      await compararRutaHoy(second, { estado: "vacio", tema: "light", dir: artifactDir, selectores: selectors("vacio") })
    } finally { await secondContext.close() }
  } finally {
    fixture("cleanup", data.company_id)
    fixture("cleanup", empty.company_id)
  }
})
