import { expect } from "@playwright/test"
import { execFileSync } from "node:child_process"
export function fixture(action, id = "", source = "fixtures") {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", `test/browser/${source}.rb`, action, String(id)], { encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}
export async function login(page, email, password) {
  const bucket = [...email].reduce((sum, char) => (sum * 31 + char.charCodeAt(0)) % 200, 0) + 1
  await page.route("**/session", route => route.continue({ headers: { ...route.request().headers(), "X-Forwarded-For": `198.51.100.${bucket}` } }))
  await page.goto("/session/new")
  await page.locator('[name="email_address"]').fill(email)
  await page.locator('[name="password"]').fill(password)
  await page.getByRole("button", { name: "Ingresar", exact: true }).click()
  await page.waitForURL(url => url.pathname.startsWith("/admin") || url.pathname.startsWith("/repartidor"))
}
export async function refresh(page) {
  return page.evaluate(async () => {
    const root = document.querySelector('[data-controller="daily-planning"]')
    return window.Stimulus.getControllerForElementAndIdentifier(root, "daily-planning").refreshStatus(true)
  })
}
export async function available(page) {
  const picker = page.locator('[data-daily-planning-target="available"]')
  if (!await picker.isVisible()) await page.locator('[data-daily-planning-target="availableButton"]').click()
  await expect(picker).toBeVisible()
}
export async function chooseOrders(page, ids) {
  await expect(page.locator('[data-daily-planning-target="editor"]')).toHaveAttribute("aria-busy", "false")
  const selected = await page.locator(".planning-stop[data-order-ids]").evaluateAll(rows => rows.flatMap(row => JSON.parse(row.dataset.orderIds)))
  const missing = ids.filter(id => !selected.includes(String(id)))
  if (!missing.length) return
  await available(page)
  for (const id of missing) await page.locator(`[data-order-id="${id}"] input`).check()
  await page.locator('[data-daily-planning-target="seeRoute"]').click()
}
export async function save(page) {
  const responsePromise = page.waitForResponse(response => response.url().includes("/preparacion") && response.request().method() === "POST", { timeout: 45000 })
  await page.getByRole("button", { name: "Guardar borrador", exact: true }).click()
  const response = await responsePromise
  if (!response.ok()) throw new Error(`No se guardó el borrador: HTTP ${response.status()} ${await response.text()}`)
  await expect(page.getByRole("button", { name: "Guardar borrador", exact: true })).toBeEnabled()
  await expect(page.locator('[data-daily-planning-target="notice"]')).toContainText("Borrador guardado")
}
export async function requestOptimization(page) {
  // The editor may persist a draft before sending the optimization request.
  const response = page.waitForResponse(response => response.url().includes("/optimizar") && response.request().method() === "POST", { timeout: 45000 })
  await page.locator('[data-daily-planning-target="primary"]').click()
  await response
  await expect(page.locator('[data-daily-planning-target="editor"]')).toHaveAttribute("aria-busy", "false", { timeout: 45000 })
}
export async function review(page) { await page.locator('[data-daily-planning-target="primary"]').click(); await expect(page.locator('[data-daily-planning-target="review"]')).toBeVisible({ timeout: 30000 }) }
export async function publish(page) { await page.getByRole("button", { name: "Publicar ruta", exact: true }).click(); await expect(page.locator(".planning-publish-dialog")).toBeVisible(); await page.getByRole("button", { name: "Confirmar publicación" }).click(); await expect(page.locator(".planning-published")).toBeVisible({ timeout: 30000 }) }
export const editor = page => page.locator(".planning-editor")
