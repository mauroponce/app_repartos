import { test, expect } from "./playwright_test.js"
import { railsRunner } from "./rails_runner.js"

const fixture = (action, id = "") => railsRunner("test/browser/fixtures.rb", action, id)

test("drivers and products filter in place without losing directory rows", async ({ page }) => {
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
      { path: "/admin/repartidores", title: "Conductores", label: "Buscar conductor", row: "tr[data-v2-row]", search: "Chofer 40", count: "1 conductor" },
      { path: "/admin/productos", title: "Productos", label: "Buscar en el listado", row: "article[data-v2-row]", search: "Artículo 40", count: "1 producto" }
    ]) {
      await page.goto(directory.path)
      await expect(page.getByRole("heading", { name: directory.title, exact: true })).toBeVisible()
      await expect(page.locator(".side").getByRole("link", { name: directory.title })).toBeVisible()
      const rows = page.locator(directory.row)
      const initialCount = await rows.count()
      expect(initialCount).toBeGreaterThanOrEqual(40)
      const documentHandle = await page.evaluateHandle(() => document)
      await page.getByRole("searchbox", { name: directory.label }).fill(directory.search)
      await expect(rows.filter({ visible: true })).toHaveCount(1)
      await expect(rows.filter({ visible: true }).first()).toContainText(directory.search)
      await expect(page.locator("#totalShown")).toHaveText(directory.count)
      expect(await documentHandle.evaluate(original => original === document)).toBe(true)
      await page.getByRole("searchbox", { name: directory.label }).fill("")
      await expect(rows.filter({ visible: true })).toHaveCount(initialCount)
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true)
      await expect(page).toHaveURL(new RegExp(directory.path + "$"))
    }
  } finally {
    fixture("cleanup", account.company_id)
  }
})
