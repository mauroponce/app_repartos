import { test, expect } from "@playwright/test"
import { execFileSync } from "node:child_process"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

test("client pagination replaces the table without reloading or jumping to the top", async ({ page }) => {
  const account = fixture("create")
  try {
    const manager = fixture("operations", account.company_id)
    fixture("customer_directory", account.company_id)
    await page.goto("/session/new")
    await page.getByLabel("Email", { exact: true }).fill(manager.manager_email)
    await page.getByLabel("Contraseña", { exact: true }).fill(account.password)
    await page.getByRole("button", { name: "Ingresar", exact: true }).click()
    await page.waitForURL(url => url.pathname.startsWith("/admin"))
    await page.goto("/admin/clientes")

    const directory = page.locator("turbo-frame#directory")
    const pagination = directory.getByRole("navigation", { name: "Paginación de clientes" })
    await expect(directory.locator(".customer-row")).toHaveCount(25)
    const firstCustomer = await directory.locator(".customer-name").first().textContent()
    await pagination.scrollIntoViewIfNeeded()
    const initialScroll = await page.evaluate(() => {
      window.directoryDocument = document
      window.directoryTable = document.querySelector("#directory table")
      window.directoryHeader = document.querySelector("#directory thead")
      window.directoryBody = document.querySelector("#customers")
      window.directoryPagination = document.querySelector("#customer-pagination")
      return window.scrollY
    })
    expect(initialScroll).toBeGreaterThan(200)

    await pagination.getByRole("link", { name: "Siguiente →" }).click()
    await expect(pagination.getByRole("status")).toContainText("Página 2 de 2")
    await expect(directory.locator(".customer-row")).toHaveCount(16)
    expect(await directory.locator(".customer-name").first().textContent()).not.toBe(firstCustomer)
    expect(await page.evaluate(() => window.directoryDocument === document)).toBe(true)
    expect(await page.evaluate(() => window.directoryTable === document.querySelector("#directory table"))).toBe(true)
    expect(await page.evaluate(() => window.directoryHeader === document.querySelector("#directory thead"))).toBe(true)
    expect(await page.evaluate(() => window.directoryBody === document.querySelector("#customers"))).toBe(true)
    expect(await page.evaluate(() => window.directoryPagination === document.querySelector("#customer-pagination"))).toBe(true)
    expect(await page.evaluate(() => window.scrollY)).toBeGreaterThan(200)
    await expect(page).toHaveURL(/\/admin\/clientes$/)

    await pagination.getByRole("link", { name: "← Anterior" }).click()
    await expect(pagination.getByRole("status")).toContainText("Página 1 de 2")
    await expect(directory.locator(".customer-name").first()).toHaveText(firstCustomer.trim())
    expect(await page.evaluate(() => window.scrollY)).toBeGreaterThan(200)
  } finally {
    fixture("cleanup", account.company_id)
  }
})
