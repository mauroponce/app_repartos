import { test, expect } from "./playwright_test.js"
import { execFileSync } from "node:child_process"
import { mkdirSync } from "node:fs"
import { available, review } from "./planning_test_helpers.js"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

const comparisonDir = process.env.RUTAHOY_CAPTURE_DIR || "tmp/interface_comparison/playwright"
const capture = async (page, name) => page.screenshot({ path: `${comparisonDir}/rails_visual_${name}.png` })
const settleSidebar = async (page, mobile) => {
  if (mobile) await expect(page.locator(".side")).toBeHidden()
  else await expect(page.locator(".side")).toBeVisible()
}

test("los estados visuales de Seguimiento y Planificar conservan composición, datos reales y acciones", async ({ page }) => {
  test.setTimeout(240000)
  mkdirSync(comparisonDir, { recursive: true })
  const data = fixture("visual_reference")
  try {
    await page.setViewportSize({ width: 1366, height: 768 })
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(data.email)
    await page.locator('[name="password"]').fill(data.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL(url => url.pathname === "/admin")

    await page.goto(`/admin/operaciones?date=${data.today}`)
    await expect(page.locator(".operations-run")).toHaveCount(3)
    await expect(page.locator(".operations-progress")).toContainText("9 de 12 paradas con resultado")
    await expect(page.locator("#operations-incidents summary")).toContainText("1 incidencia")
    await expect(page.locator(".leaflet-tile-loaded").first()).toBeVisible({ timeout: 30000 })
    await expect(page.locator(".ops-stop-pin").first()).toBeVisible({ timeout: 30000 })
    await page.waitForTimeout(900)
    await capture(page, "watch_desktop")
    const mapBefore = await page.locator(".operations-map-panel").boundingBox()
    await page.locator(`.operations-run-select[data-run-id="${data.run_ids[0]}"]`).click()
    const mapAfter = await page.locator(".operations-map-panel").boundingBox()
    expect(Math.abs(mapBefore.x - mapAfter.x)).toBeLessThan(1)
    expect(Math.abs(mapBefore.width - mapAfter.width)).toBeLessThan(1)
    await expect(page.locator(".ops-detail-stops li[data-stop-id]")).toHaveCount(4)
    await capture(page, "watch_route_desktop")
    await page.getByRole("button", { name: /Todas las rutas/ }).click()
    await page.locator("#operations-incidents summary").click()
    await page.locator("#operations-incidents").getByRole("button", { name: "Ver parada" }).click()
    await expect(page.locator(".ops-detail-stops .cardStop.selected")).toContainText("Mercado Sur")
    await expect(page.locator(".ops-stop-detail").getByText("Reprogramar para mañana", { exact: false })).toBeVisible()
    await capture(page, "watch_incident_desktop")
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await capture(page, "watch_incident_light_desktop")
    await page.evaluate(() => window.RutaHoyTheme.set("dark"))
    await page.setViewportSize({ width: 390, height: 844 })
    await settleSidebar(page, true)
    await page.evaluate(() => window.scrollTo(0, 0))
    expect(await page.evaluate(() => window.scrollX)).toBe(0)
    await page.waitForTimeout(700)
    await capture(page, "watch_incident_mobile")
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await capture(page, "watch_incident_light_mobile")
    await page.evaluate(() => window.RutaHoyTheme.set("dark"))
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
    await expect(page.locator(".ops-stop-detail")).toBeVisible()
    await expect(page.locator(".operations-map-panel")).toBeHidden()
    await page.getByRole("button", { name: /Todas las rutas/ }).click()
    await page.waitForTimeout(700)
    await capture(page, "watch_mobile")
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await capture(page, "watch_light_mobile")
    await page.setViewportSize({ width: 1366, height: 768 })
    await settleSidebar(page, false)
    await capture(page, "watch_light_desktop")
    await page.setViewportSize({ width: 1280, height: 720 })
    await settleSidebar(page, false)
    await capture(page, "watch_light_1280")
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)

    await page.setViewportSize({ width: 1366, height: 768 })
    await settleSidebar(page, false)
    await page.goto(`/admin/planificar-rutas?date=${data.tomorrow}`)
    await page.getByRole("button", { name: /^Rutas del día/ }).click()
    await expect(page.locator(".planning-day-run button")).toHaveCount(2)
    await page.getByRole("button", { name: "Retomar esta vuelta" }).first().click()
    await expect(page.locator(".planning-editor")).toBeVisible()
    await expect(page.locator(".planning-map")).toBeVisible()
    await capture(page, "plan_desktop_light")
    await page.evaluate(() => window.RutaHoyTheme.set("dark"))
    await available(page)
    await expect(page.locator(".planning-available-order")).toHaveCount(7)
    await page.locator(".planning-available-order input").nth(0).check()
    await page.locator(".planning-available-order input").nth(1).check()
    await expect(page.locator(".planning-available-order input:checked")).toHaveCount(4)
    await page.locator('[data-daily-planning-target="seeRoute"]').click()
    await capture(page, "plan_selected_desktop")
    await page.getByRole("button", { name: "Revisar orden manual" }).click()
    await expect(page.locator('[data-daily-planning-target="review"]')).toBeVisible({ timeout: 30000 })
    await capture(page, "plan_review_desktop")
    await page.getByRole("button", { name: /Editar ruta/ }).click()
    await page.setViewportSize({ width: 390, height: 844 })
    await settleSidebar(page, true)
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
    await expect(page.getByRole("button", { name: "Guardar borrador", exact: true })).toBeInViewport()
    await capture(page, "plan_mobile")
    await page.locator(".v2-planning .listTab button").click()
    await expect(page.locator(".leaflet-container")).toBeVisible()
    await capture(page, "plan_map_mobile")
    await page.getByRole("button", { name: /Volver a la ruta/ }).click()
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await capture(page, "plan_light_mobile")
    await page.setViewportSize({ width: 1280, height: 720 })
    await capture(page, "plan_light_1280")
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
    await page.goto(`/admin/planificar-rutas?date=${data.today}`)
    await expect(page.getByRole("heading", { name: "Todo está asignado" })).toBeVisible()
    await expect(page.getByRole("link", { name: /^Ver seguimiento/ })).toHaveCount(1)
    await capture(page, "plan_assigned_desktop")

  } finally { fixture("cleanup", data.company_id) }
})

test("los dos espacios de trabajo comparten la geometría real del editor y mapa", async ({ page }) => {
  test.setTimeout(360000)
  mkdirSync(comparisonDir, { recursive: true })
  const data = fixture("visual_reference")
  const boxes = async selectors => {
    await page.evaluate(() => document.fonts.ready)
    await page.evaluate(() => Promise.all(document.querySelector(".shell").getAnimations({ subtree: true }).map(animation => animation.finished.catch(() => {}))))
    return Promise.all(selectors.map(async selector => {
      const element = page.locator(selector)
      await expect(element).toBeVisible()
      const box = await element.boundingBox()
      expect(box).not.toBeNull()
      return box
    }))
  }
  try {
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(data.email)
    await page.locator('[name="password"]').fill(data.password)
    await page.getByRole("button", { name: "Ingresar" }).click()
    await page.waitForURL(url => url.pathname === "/admin")
    for (const [width, height] of [[1877, 825], [1691, 929], [1366, 768], [1024, 768]]) {
      for (const collapsed of [false, true]) {
        for (const theme of ["dark", "light"]) {
          await page.setViewportSize({ width, height })
          await page.goto(`/admin/planificar-rutas?date=${data.today}`)
          await page.evaluate(([compact, mode]) => { document.body.classList.toggle("slim", compact); window.RutaHoyTheme.set(mode) }, [collapsed, theme])
          const planning = await boxes([".planning-editor", ".planning-map"])
          if (width === 1691 && !collapsed) await capture(page, `plan_geometry_${theme}`)
          await page.goto(`/admin/operaciones?date=${data.today}`)
          await page.evaluate(([compact, mode]) => { document.body.classList.toggle("slim", compact); window.RutaHoyTheme.set(mode) }, [collapsed, theme])
          const operations = await boxes([".operations-sidebar", ".operations-map"])
          console.log(`geometry ${width}x${height} ${theme} ${collapsed ? "compact" : "normal"} editor=${JSON.stringify(planning[0])} map=${JSON.stringify(planning[1])} seguimiento=${JSON.stringify(operations[0])} mapa_seguimiento=${JSON.stringify(operations[1])}`)
          if (width === 1691 && !collapsed) await capture(page, `watch_geometry_${theme}`)
          for (const index of [0, 1]) for (const key of ["x", "y", "width", "height"]) {
            expect(Math.abs(planning[index][key] - operations[index][key]), `${width}×${height}, ${theme}, collapsed=${collapsed}, ${key}`).toBeLessThanOrEqual(1)
          }
          expect(planning[0].width).toBeGreaterThanOrEqual(309)
          expect(planning[0].width).toBeLessThanOrEqual(336)
        }
      }
    }
    await page.setViewportSize({ width: 390, height: 844 })
    await page.goto(`/admin/planificar-rutas?date=${data.tomorrow}`)
    await page.getByRole("button", { name: /^Rutas del día/ }).click()
    await page.getByRole("button", { name: "Retomar esta vuelta" }).first().click()
    await page.getByRole("button", { name: "Ver mapa" }).click()
    const mobilePlan = await boxes([".planning-map"])
    await page.goto(`/admin/operaciones?date=${data.today}`)
    await page.getByRole("button", { name: "Ver mapa" }).click()
    const mobileOps = await boxes([".operations-map"])
    expect(mobilePlan[0].width).toBeGreaterThan(300)
    expect(mobileOps[0].width).toBeGreaterThan(300)
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
  } finally { fixture("cleanup", data.company_id) }
})
