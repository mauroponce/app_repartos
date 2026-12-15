import { test, expect } from "./playwright_test.js"
import { mkdirSync } from "node:fs"
import { railsRunner } from "./rails_runner.js"

const fixture = (action, id = "") => railsRunner("test/browser/fixtures.rb", action, id)
const brandDir = `${process.env.PWA_TEST_OUTPUT_DIR || "tmp"}/brand`

async function login(page, email, password) {
  await page.goto("/session/new")
  await page.getByLabel("Email", { exact: true }).fill(email)
  await page.getByLabel("Contraseña", { exact: true }).fill(password)
  await page.getByRole("button", { name: "Ingresar", exact: true }).click()
  await page.waitForURL(url => !url.pathname.endsWith("/session/new"))
}

async function fitsInside(child, parent) {
  return child.evaluate((element, parentSelector) => {
    const box = element.getBoundingClientRect()
    const outer = element.closest(parentSelector).getBoundingClientRect()
    return box.left >= outer.left - 1 && box.right <= outer.right + 1 && box.top >= outer.top - 1 && box.bottom <= outer.bottom + 1
  }, parent)
}

test("la marca RutaHoy conserva proporción y espacio en acceso, administración y reparto", async ({ browser }) => {
  test.setTimeout(120000)
  mkdirSync(brandDir, { recursive: true })
  const data = fixture("create")
  const manager = fixture("operations", data.company_id)
  const adminContext = await browser.newContext({ viewport: { width: 1280, height: 800 } })
  const driverContext = await browser.newContext({ viewport: { width: 390, height: 844 } })
  try {
    const admin = await adminContext.newPage()
    await admin.goto("/session/new")
    for (const mode of ["dark", "light"]) {
      await admin.evaluate(value => window.RutaHoyTheme.set(value), mode)
      await expect(admin.locator(".auth-brand .brand-logo-symbol")).toBeVisible()
      await expect(admin.locator(".auth-brand .brand-logo-name")).toBeVisible()
      await expect(admin.locator(".auth-brand .brand-logo-symbol path")).toHaveCSS("fill", "rgb(59, 130, 246)")
      await admin.screenshot({ path: `${brandDir}/access-${mode}.png` })
    }
    await login(admin, manager.manager_email, data.password)
    await admin.goto("/admin/operaciones")
    await expect(admin.locator(".side .brand-logo-name")).toBeVisible()
    await expect(admin.locator(".side .branding [role=img]")).toHaveAttribute("aria-label", "RutaHoy")
    await expect(admin.locator(".side .brand-logo-symbol")).toHaveCSS("width", "29px")
    await expect(admin.locator(".side .brand-logo-name")).toHaveCSS("width", "91px")
    await admin.getByRole("button", { name: "Contraer menú" }).click()
    await expect(admin.locator("body")).toHaveClass(/slim/)
    await expect(admin.locator(".side .collapse use")).toHaveAttribute("href", "#ic-PanelLeftOpen")
    await expect(admin.locator(".side .brand-logo-name")).toBeHidden()
    await admin.getByRole("button", { name: "Expandir menú" }).click()
    await expect(admin.locator(".side .collapse use")).toHaveAttribute("href", "#ic-PanelLeftClose")
    for (const mode of ["dark", "light"]) {
      await admin.evaluate(value => window.RutaHoyTheme.set(value), mode)
      await admin.screenshot({ path: `${brandDir}/admin-${mode}.png` })
    }
    for (const width of [320, 360, 390]) {
      await admin.setViewportSize({ width, height: 844 })
      await admin.getByRole("button", { name: "Menú" }).click()
      const menu = admin.getByRole("dialog", { name: "RutaHoy" })
      await expect(menu).toBeVisible()
      await expect(menu.getByRole("link", { name: "Seguimiento" })).toBeVisible()
      await menu.getByRole("button", { name: "Más opciones" }).click()
      const tools = admin.getByRole("dialog", { name: "Más opciones" })
      await expect(tools.locator(".slot")).toHaveCount(5)
      await expect(tools.getByRole("button", { name: "Probar ejemplos" })).toHaveCount(0)
      await tools.getByRole("button", { name: "Cerrar" }).click()
    }

    const driver = await driverContext.newPage()
    await login(driver, data.email, data.password)
    await driver.goto("/repartidor")
    for (const width of [320, 360, 390, 1280]) {
      await driver.setViewportSize({ width, height: 844 })
      await expect(driver.locator(".v4-brand .brand-logo-symbol")).toBeVisible()
      await expect.poll(() => fitsInside(driver.locator(".v4-brand"), ".v4-head")).toBe(true)
      await expect.poll(async () => {
        const left = await driver.locator(".v4-brand").boundingBox()
        const right = await driver.locator(".v4-head-actions").boundingBox()
        return left.x + left.width <= right.x + 1
      }).toBe(true)
    }
    for (const mode of ["dark", "light"]) {
      await driver.evaluate(value => window.RutaHoyTheme.set(value), mode)
      await driver.screenshot({ path: `${brandDir}/driver-${mode}.png` })
    }
    await expect(driver.locator("link[rel='apple-touch-icon']")).toHaveAttribute("href", "/repartidor/apple-touch-icon.png")
    await expect.poll(async () => driver.evaluate(async () => (await caches.keys()).some(key => key.startsWith("repartidor-offline-")))).toBe(true)
    const cachedPaths = await driver.evaluate(async () => (await Promise.all((await caches.keys()).map(async key => (await (await caches.open(key)).keys()).map(request => new URL(request.url).pathname)))).flat())
    for (const path of ["/repartidor/manifest.webmanifest", "/repartidor/icon-192.png", "/repartidor/icon-512.png", "/repartidor/apple-touch-icon.png"]) expect(cachedPaths).toContain(path)
    expect(cachedPaths).not.toContain("/repartidor")
  } finally {
    await adminContext.close()
    await driverContext.close()
    fixture("cleanup", data.company_id)
  }
})
