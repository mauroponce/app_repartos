import { test, expect } from "./playwright_test.js"
import { fixture, login } from "./planning_test_helpers.js"
import { pathToFileURL } from "node:url"
import { existsSync, mkdirSync, writeFileSync } from "node:fs"

const reference = process.env.RUTAHOY_HTML || "/home/mauro/Desktop/RutaHoy-Rutas-Semanales.html"
const directory = "tmp/correcciones-evidencia"
test.use({ locale: "es-AR", timezoneId: "America/Argentina/Buenos_Aires", deviceScaleFactor: 1 })

test("capturas y medidas de Planificar y Seguimiento contra el HTML", async ({ page, browser }) => {
  test.skip(!existsSync(reference), "No está disponible el HTML de referencia en este entorno")
  test.setTimeout(240000)
  mkdirSync(directory, { recursive: true })
  const data = fixture("visual_weekly")
  const mock = await browser.newPage()
  const results = []
  try {
    await login(page, data.email, data.password)
    await mock.goto(pathToFileURL(reference).href)
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    for (const [width, height] of [[1440, 900], [1024, 768], [390, 844]]) {
      await page.setViewportSize({ width, height }); await mock.setViewportSize({ width, height })
      for (const state of ["plan", "follow"]) {
        await mock.locator(`${width === 390 ? ".mobileNav" : "#side"} button[data-a="${state}"]`).click()
        await page.goto(`/admin/${state === "plan" ? "planificar-rutas" : "operaciones"}?date=${data.date}`)
        for (const collapsed of width === 1440 ? [false, true] : [false]) {
          if (collapsed) {
            await mock.locator("button[data-a=collapse]").click()
            await page.locator(".sidebar .collapse").click()
          }
          const prefix = `${state}-${width}x${height}${collapsed ? "-contraida" : "-abierta"}`
          await mock.screenshot({ path: `${directory}/${prefix}-html.png`, fullPage: false })
          await page.screenshot({ path: `${directory}/${prefix}-rails.png`, fullPage: false })
          const selectors = state === "plan" ? [".planning-stage", ".planning-editor", ".planning-map-pane"] : [".operations-workspace", ".operations-sidebar", ".operations-map-panel"]
          const measures = async (target, list) => target.evaluate(list => list.map(selector => {
            const element = document.querySelector(selector), rect = element?.getBoundingClientRect()
            return rect ? { selector, x: rect.x, y: rect.y, width: rect.width, height: rect.height } : { selector, missing: true }
          }), list)
          const entry = { state, width, height, collapsed, html: await measures(mock, ["#side", "#sharedArea", ".pane", ".mapSpace"]), rails: await measures(page, ["#sidebar", ...selectors]) }
          if (width === 390) {
            const toggle = await mock.locator(".pane .listTab").boundingBox()
            entry.html[2] = { ...entry.html[2], selector: ".pane, debajo de .listTab", y: entry.html[2].y + toggle.height, height: entry.html[2].height - toggle.height }
          }
          results.push(entry)
          for (const index of width >= 1024 ? [0, 2, 3] : [1, 2]) for (const key of ["x", "y", "width", "height"])
            expect(Math.abs(entry.html[index][key] - entry.rails[index][key])).toBeLessThanOrEqual(1)
          if (width === 390) {
            await mock.locator('button[data-a="showmap"]:visible').click()
            await page.locator(state === "plan" ? ".v2-planning .listTab button" : ".operations-mobile-map-toggle").click()
            await mock.screenshot({ path: `${directory}/${prefix}-mapa-html.png`, fullPage: false })
            await page.screenshot({ path: `${directory}/${prefix}-mapa-rails.png`, fullPage: false })
            entry.mobileMap = { html: await measures(mock, [".mapSpace", ".geo"]), rails: await measures(page, [selectors[2], state === "plan" ? ".planning-map" : ".operations-map"]) }
            for (const index of [0, 1]) for (const key of ["x", "y", "width", "height"])
              expect(Math.abs(entry.mobileMap.html[index][key] - entry.mobileMap.rails[index][key])).toBeLessThanOrEqual(1)
          }
          if (collapsed) {
            await mock.locator("button[data-a=collapse]").click()
            await page.locator(".sidebar .collapse").click()
          }
        }
      }
    }
    writeFileSync(`${directory}/mediciones.json`, JSON.stringify(results, null, 2))
  } finally {
    await mock.close()
    fixture("cleanup", data.company_id)
  }
})
