import { test, expect } from "./playwright_test.js"
import { mkdirSync } from "node:fs"
import { railsRunner } from "./rails_runner.js"

const runFixture = railsRunner
const fixture = (action, id = "") => runFixture("test/browser/fixtures.rb", action, id)
const onboarding = (action, id = "") => runFixture("test/browser/onboarding_fixtures.rb", action, id)

async function login(page, email, password, platform = false) {
  await page.goto(platform ? "/plataforma/session/new" : "/session/new")
  await page.getByLabel("Email", { exact: true }).fill(email)
  await page.getByLabel("Contraseña", { exact: true }).fill(password)
  await page.getByRole("button", { name: platform ? "Ingresar a plataforma" : "Ingresar", exact: true }).click()
  await page.waitForURL(url => !url.pathname.endsWith("/session/new"))
}

async function capture(page, name) {
  for (const [device, width, height] of [["desktop", 1440, 900], ["mobile", 390, 844]]) {
    await page.setViewportSize({ width, height })
    await page.waitForTimeout(350) // Wait for the existing sidebar and viewport transitions.
    await page.evaluate(() => window.scrollTo(0, 0))
    await page.screenshot({ path: `tmp/cobalto/${name}-${device}.png`, fullPage: true })
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
    if (name.startsWith("platform") && device === "mobile") {
      expect(await page.locator('nav[aria-label="Plataforma"]').evaluate(nav =>
        [...nav.querySelectorAll("a, button")].every(item => {
          const bounds = item.getBoundingClientRect()
          return bounds.left >= 0 && bounds.right <= innerWidth
        }))).toBe(true)
    }
  }
  await page.setViewportSize({ width: 1440, height: 900 })
}

test.beforeAll(() => mkdirSync("tmp/cobalto", { recursive: true }))

test("la primera entrada administrativa usa el modo claro de v2", async ({ page }) => {
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  try {
    await page.goto("/session/new")
    await expect(page.locator("html")).toHaveAttribute("data-theme", "dark")
    await login(page, manager.manager_email, account.password)
    await expect(page.locator("body")).toHaveAttribute("data-app-surface", "admin-v2")
    await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
    await expect(page.locator(".side [data-v2-action=theme] span")).toHaveText("Modo oscuro")
  } finally { fixture("cleanup", account.company_id) }
})

test("Cobalto conserva estado, foco y formularios entre acceso, Turbo, Planificar y Seguimiento", async ({ page }) => {
  test.setTimeout(180000)
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const planning = fixture("daily_planning", account.company_id)
  fixture("operations_map", account.company_id)
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await page.goto("/session/new")
    await expect(page.locator("html")).toHaveAttribute("data-theme", "dark")
    await expect(page.locator("html")).toHaveCSS("color-scheme", "dark")
    await capture(page, "access-dark")
    await page.getByRole("button", { name: "Modo claro" }).click()
    await capture(page, "access-light")
    await page.reload()
    await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
    await page.getByRole("button", { name: "Modo oscuro" }).click()
    await login(page, manager.manager_email, account.password)
    await page.goto(`/admin/operaciones?date=${manager.date}`)
    await expect(page.locator(".operations-run")).toHaveCount(4)
    await expect(page.locator(".leaflet-container")).toBeVisible()
    await capture(page, "follow-up-dark")
    const map = await page.locator(".operations-map").evaluate(node => node._leaflet_id)
    const date = page.locator('#head [data-v2-action="calendar"]')
    await date.focus()
    await page.evaluate(() => window.RutaHoyTheme.set("light"))
    await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
    await expect(date).toBeFocused()
    await page.locator(".side [data-v2-action=theme]").focus()
    await expect(page.locator(".side [data-v2-action=theme]")).toBeFocused()
    expect(await page.locator(".operations-map").evaluate(node => node._leaflet_id)).toBe(map)
    await capture(page, "follow-up-light")
    await page.goto(`/admin/planificar-rutas?date=${planning.date}`)
    if (!(await page.locator('[data-daily-planning-target="available"]').isVisible()))
      await page.locator('[data-daily-planning-target="availableButton"]').click()
    await page.locator(`[data-order-id="${planning.order_ids[0]}"] input`).check()
    await capture(page, "planning-light")
    await page.locator(".side [data-v2-action=theme]").click()
    await expect(page.locator(".planning-available-order input:checked")).toHaveCount(1)
    await capture(page, "planning-dark")
    page.once("dialog", dialog => dialog.accept())
    await page.getByRole("link", { name: "Configuración", exact: true }).click()
    await expect(page.getByRole("heading", { name: "Configuración" })).toBeVisible()
    await expect(page.locator('[data-v2-action="theme-settings"]')).toBeVisible()
    await capture(page, "settings-dark")
    await page.locator('[data-v2-action="theme-settings"]').click()
    await expect(page.locator(".side [data-v2-action=theme] span")).toHaveText("Modo oscuro")
    await capture(page, "settings-light")
    await page.getByRole("link", { name: "Programar", exact: true }).click()
    await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
    await page.goBack()
    await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
    const second = await page.context().newPage()
    await second.goto("/session/new")
    await page.locator(".side [data-v2-action=theme]").click()
    await expect(second.locator("html")).toHaveAttribute("data-theme", "dark")
    await second.close()
  } finally { fixture("cleanup", account.company_id) }
})

test("Plataforma y PWA comparten el modo sin permisos administrativos", async ({ page }) => {
  test.skip(process.env.PWA_TEST_SERVER !== "1", "Requiere el servidor de prueba aislado de Plataforma y PWA")
  test.setTimeout(180000)
  const platform = onboarding("bootstrap")
  const account = fixture("create")
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, platform.platform_email, platform.password, true)
    await expect(page.locator("html")).toHaveAttribute("data-theme", "dark")
    await capture(page, "platform-dark")
    await page.getByRole("button", { name: "Modo claro" }).click()
    await capture(page, "platform-light")
    await page.goto("/session/new")
    await login(page, account.email, account.password)
    await expect(page).toHaveURL(/\/repartidor/)
    await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
    await capture(page, "driver-light")
    await page.locator(".header [data-theme-choice=dark]").click()
    await capture(page, "driver-dark")
    await page.reload()
    await expect(page.locator("html")).toHaveAttribute("data-theme", "dark")
    await page.evaluate(() => navigator.serviceWorker.ready)
    await page.waitForFunction(() => Boolean(navigator.serviceWorker.controller))
    await expect.poll(() => page.evaluate(async () => Boolean(await caches.match("/repartidor/shell")))).toBe(true)
    await page.context().setOffline(true)
    await page.goto("/repartidor")
    await expect(page.locator("html")).toHaveAttribute("data-theme", "dark")
    await page.getByRole("button", { name: "Modo claro" }).click()
    await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
    await page.reload()
    await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
  } finally {
    await page.context().setOffline(false)
    fixture("cleanup", account.company_id)
    onboarding("cleanup", platform.token)
  }
})

test("valor inválido y almacenamiento bloqueado mantienen el modo usable", async ({ page }) => {
  await page.addInitScript(() => {
    Object.defineProperty(Storage.prototype, "getItem", { value: () => "other" })
    Object.defineProperty(Storage.prototype, "setItem", { value: () => { throw new Error("blocked") } })
  })
  await page.goto("/session/new")
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark")
  await page.getByRole("button", { name: "Modo claro" }).click()
  await expect(page.locator("html")).toHaveAttribute("data-theme", "light")
  await expect(page.locator('[data-theme-choice="light"]')).toHaveAttribute("aria-pressed", "true")
})

test("el comprobante respeta ambos modos y se imprime en papel blanco", async ({ browser }) => {
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const incident = fixture("follow_up_incident", account.company_id)
  try {
    for (const [email, surface] of [[manager.manager_email, "admin"], [account.email, "driver"]]) {
      const context = await browser.newContext({ extraHTTPHeaders: { "X-Forwarded-For": `198.20.${account.company_id % 256}.${surface === "admin" ? 1 : 2}` } })
      const page = await context.newPage()
      try {
        await login(page, email, account.password)
        await page.goto(`/comprobantes/${incident.visit_id}`)
        await expect(page.locator(".delivery-receipt")).toBeVisible()
        await expect(page.locator("body")).toHaveAttribute("data-app-surface", surface)
        for (const mode of ["dark", "light"]) {
          await page.evaluate(value => window.RutaHoyTheme.set(value), mode)
          await expect(page.locator("html")).toHaveAttribute("data-theme", mode)
          await page.emulateMedia({ media: "print" })
          await expect(page.locator("body")).toHaveCSS("background-color", "rgb(255, 255, 255)")
          await page.emulateMedia({ media: "screen" })
        }
      } finally { await context.close() }
    }
  } finally { fixture("cleanup", account.company_id) }
})
