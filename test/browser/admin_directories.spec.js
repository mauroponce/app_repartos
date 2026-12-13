import { test, expect } from "@playwright/test"
import { execFileSync } from "node:child_process"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

test("drivers and products paginate in place with readable table text", async ({ page }) => {
  const account = fixture("create")
  try {
    const manager = fixture("operations", account.company_id)
    fixture("admin_directories", account.company_id)
    await page.setViewportSize({ width: 1365, height: 700 })
    await page.goto("/session/new")
    await page.getByLabel("Email", { exact: true }).fill(manager.manager_email)
    await page.getByLabel("Contraseña", { exact: true }).fill(account.password)
    await page.getByRole("button", { name: "Ingresar", exact: true }).click()
    await page.waitForURL(url => url.pathname.startsWith("/admin"))

    for (const directory of [
      { path: "/admin/repartidores", frame: "directory", rows: ".driver-row", footer: "driver-pagination", count: 17 },
      { path: "/admin/productos", frame: "product-results", rows: ".product-row", footer: "product-pagination", count: 15 }
    ]) {
      await page.goto(directory.path)
      if (directory.path.endsWith("repartidores")) {
        await expect(page.getByRole("heading", { name: "Repartidores", exact: true })).toBeVisible()
        await expect(page.locator(".sidebar").getByRole("link", { name: "Repartidores" })).toBeVisible()
      }
      const frame = page.locator(`turbo-frame#${directory.frame}`)
      const footer = frame.locator(`#${directory.footer}`)
      await expect(frame.locator(directory.rows)).toHaveCount(25)
      const firstName = await frame.locator(".customer-name").first().textContent()
      const tableContrast = await frame.locator("table").evaluate(table => {
        const luminance = color => {
          const values = color.trim().startsWith("#")
            ? [1, 3, 5].map(index => parseInt(color.slice(index, index + 2), 16))
            : color.match(/[\d.]+/g).slice(0, 3).map(Number)
          const channels = values.map(value => {
            const normalized = value / 255
            return normalized <= 0.04045 ? normalized / 12.92 : ((normalized + 0.055) / 1.055) ** 2.4
          })
          return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
        }
        const background = luminance(getComputedStyle(document.documentElement).getPropertyValue("--surface-raised"))
        return ["th", "td"].map(selector => {
          const foreground = luminance(getComputedStyle(table.querySelector(selector)).color)
          return (Math.max(foreground, background) + 0.05) / (Math.min(foreground, background) + 0.05)
        })
      })
      expect(tableContrast.every(ratio => ratio >= 4.5)).toBe(true)
      await footer.scrollIntoViewIfNeeded()
      const initialScroll = await page.evaluate(frameId => {
        window.directoryDocument = document
        window.directoryTable = document.querySelector(`#${frameId} table`)
        window.directoryHeader = document.querySelector(`#${frameId} thead`)
        window.directoryBody = document.querySelector(`#${frameId} tbody`)
        window.directoryFooter = document.querySelector(`#${frameId} nav.table-footer`)
        return window.scrollY
      }, directory.frame)
      expect(initialScroll).toBeGreaterThan(200)

      await footer.getByRole("link", { name: "Siguiente →" }).click()
      await expect(footer.getByRole("status")).toContainText("Página 2 de 2")
      await expect(frame.locator(directory.rows)).toHaveCount(directory.count)
      expect(await frame.locator(".customer-name").first().textContent()).not.toBe(firstName)
      expect(await page.evaluate(frameId => window.directoryDocument === document &&
        window.directoryTable === document.querySelector(`#${frameId} table`) &&
        window.directoryHeader === document.querySelector(`#${frameId} thead`) &&
        window.directoryBody === document.querySelector(`#${frameId} tbody`) &&
        window.directoryFooter === document.querySelector(`#${frameId} nav.table-footer`), directory.frame)).toBe(true)
      expect(await page.evaluate(() => window.scrollY)).toBeGreaterThan(200)
      await expect(page).toHaveURL(new RegExp(`${directory.path}$`))

      await footer.getByRole("link", { name: "← Anterior" }).click()
      await expect(footer.getByRole("status")).toContainText("Página 1 de 2")
      await expect(frame.locator(".customer-name").first()).toHaveText(firstName.trim())
    }
  } finally {
    fixture("cleanup", account.company_id)
  }
})
