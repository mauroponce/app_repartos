import { test, expect } from "@playwright/test"
import { execFileSync } from "node:child_process"
import { mkdirSync } from "node:fs"

const fixture = (action, id = "") => {
  const output = execFileSync("bin/rails", ["runner", "test/browser/fixtures.rb", action, String(id)], { encoding: "utf8", env: { ...process.env, RAILS_ENV: "test" } }).trim()
  return output ? JSON.parse(output.split("\n").at(-1)) : null
}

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

test("la marca Mapa conserva proporción y espacio en acceso, administración y reparto", async ({ browser }) => {
  test.setTimeout(120000)
  mkdirSync("tmp/brand", { recursive: true })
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
      await admin.screenshot({ path: `tmp/brand/access-${mode}.png` })
    }
    await login(admin, manager.manager_email, data.password)
    await admin.goto("/admin/operaciones")
    await expect(admin.locator(".sidebar .brand-logo-name")).toBeVisible()
    await expect(admin.locator(".sidebar .brand-symbol")).toHaveAttribute("aria-label", "RutaHoy, Seguimiento")
    await admin.locator(".brand-words small").evaluate(node => { node.textContent = "Distribuidora Mayorista del Sur con nombre especialmente largo" })
    for (const width of [245, 194]) {
      await admin.addStyleTag({ content: `.shell:not(.collapsed){--side:${width}px}` })
      await expect.poll(() => fitsInside(admin.locator(".brand-words"), ".brand")).toBe(true)
    }
    await admin.getByRole("button", { name: "Contraer menú" }).click()
    await expect(admin.locator(".sidebar .brand-logo-symbol")).toBeVisible()
    await expect(admin.locator(".sidebar .brand-logo-name")).toBeHidden()
    await admin.getByRole("button", { name: "Expandir menú" }).click()
    for (const mode of ["dark", "light"]) {
      await admin.evaluate(value => window.RutaHoyTheme.set(value), mode)
      await admin.screenshot({ path: `tmp/brand/admin-${mode}.png` })
    }
    for (const width of [320, 360, 390]) {
      await admin.setViewportSize({ width, height: 844 })
      await expect(admin.locator(".workspace-topbar .brand-logo-symbol")).toBeVisible()
      await admin.getByRole("button", { name: "Abrir menú" }).click()
      await expect(admin.locator(".sidebar .brand-logo-symbol")).toBeVisible()
      await admin.locator(".mobile-scrim").click({ position: { x: width - 8, y: 100 } })
    }

    const driver = await driverContext.newPage()
    await login(driver, data.email, data.password)
    await driver.goto("/repartidor")
    for (const width of [320, 360, 390, 1280]) {
      await driver.setViewportSize({ width, height: 844 })
      await expect(driver.locator(".header-left .brand-logo-symbol")).toBeVisible()
      await expect.poll(() => fitsInside(driver.locator(".header-left"), ".header")).toBe(true)
      await expect.poll(async () => {
        const left = await driver.locator(".header-left").boundingBox()
        const right = await driver.locator(".header-right").boundingBox()
        return left.x + left.width <= right.x + 1
      }).toBe(true)
    }
    for (const mode of ["dark", "light"]) {
      await driver.evaluate(value => window.RutaHoyTheme.set(value), mode)
      await driver.screenshot({ path: `tmp/brand/driver-${mode}.png` })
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
