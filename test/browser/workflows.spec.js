import { syncNow } from "./driver_test_helpers.js"
import { test, expect, chromium } from "./playwright_test.js"
import { execFileSync } from "node:child_process"
import { mkdtempSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import path from "node:path"

const fixture = (action, id = "") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
    encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  })
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}
async function login(page, baseURL, email, password) {
  await page.goto(`${baseURL}/session/new`)
  await page.locator('[name="email_address"]').fill(email)
  await page.locator('[name="password"]').fill(password)
  await page.getByRole("button", { name: "Ingresar", exact: true }).click()
  await page.waitForURL(url => url.pathname.startsWith("/admin") || url.pathname.startsWith("/repartidor"), { timeout: 30000 })
}
const queue = page => page.evaluate(async () => {
  const imports = JSON.parse(document.querySelector('script[type="importmap"]').textContent).imports
  const { OfflineStore } = await import(imports["offline/store"])
  const store = new OfflineStore()
  const rows = await store.operations(await store.active())
  store.db.close()
  return rows.filter(row => row.operation_type === "workflow").map(row => ({ id: row.operation_id, state: row.state, command: row.workflow.command, files: row.files.length, error: row.error }))
})

test("offline incident with photo survives restart then receives an administrative decision and confirms execution", async ({ baseURL, launchOptions, browser }) => {
  test.setTimeout(240000)
  const data = fixture("create"), management = fixture("operations", data.company_id)
  const profile = mkdtempSync(path.join(tmpdir(), "repartos-workflow-"))
  let context, adminContext
  try {
    context = await chromium.launchPersistentContext(profile, { ...launchOptions, headless: true, viewport: { width: 390, height: 844 } })
    let page = await context.newPage()
    await login(page, baseURL, data.email, data.password)
    await page.waitForURL("**/repartidor")
    await expect(page.locator('[data-repartidor-target="syncStatus"]')).toContainText("Acceso offline preparado", { timeout: 30000 })
    await context.setOffline(true)
    await page.locator('.v4-actions [data-outcome="failed"]').click()
    const dialog = page.locator(`#visit-${data.visit_ids[0]}`)
    const form = dialog.locator('[data-command="incident_report"]')
    await form.locator('[name="outcome"]').selectOption("pending_notice")
    await form.locator('[name="cause_id"]').selectOption({ label: "Dirección incorrecta" })
    await form.locator('[name="description"]').fill("La numeración no coincide con la dirección de la hoja")
    const photo = await page.evaluate(() => {
      const canvas = document.createElement("canvas"); canvas.width = 50; canvas.height = 30
      return canvas.toDataURL("image/png").split(",")[1]
    })
    await form.locator('[name="photos"]').setInputFiles({ name: "direccion.png", mimeType: "image/png", buffer: Buffer.from(photo, "base64") })
    await form.getByRole("button", { name: "Guardar incidencia" }).click()
    await expect(form.locator('[data-workflow-message]')).toContainText("Pendiente de confirmación del servidor")
    await expect.poll(async () => (await queue(page))[0]?.state, { timeout: 45000 }).toBe("pending")
    const original = (await queue(page))[0]
    expect(original.files).toBe(1)
    await context.close()

    context = await chromium.launchPersistentContext(profile, { ...launchOptions, headless: true, viewport: { width: 390, height: 844 } })
    await context.setOffline(true)
    page = await context.newPage()
    await page.goto(`${baseURL}/repartidor`)
    await expect.poll(async () => (await queue(page))[0]?.id).toBe(original.id)
    let lost = false
    await page.route("**/repartidor/api/v1/workflow-operations", async route => {
      if (!lost) { lost = true; await route.fetch(); await route.abort("failed") }
      else await route.continue()
    })
    await context.setOffline(false)
    await syncNow(page)
    await expect.poll(async () => (await queue(page))[0]?.state, { timeout: 60000 }).toBe("synced")
    const state = fixture("workflow_inspect", data.company_id)
    expect(state.incidents).toHaveLength(1)
    expect(state.photos).toBe(1)
    expect(state.visits).toEqual(["pending", "pending", "pending"])
    expect(state.commands).toBe(1)
    const incidentId = state.incidents[0][0]

    adminContext = await browser.newContext({ viewport: { width: 1280, height: 900 } })
    const admin = await adminContext.newPage()
    await login(admin, baseURL, management.manager_email, data.password)
    await admin.goto(`${baseURL}/admin/incidencias`)
    await admin.locator(`.ixReport[data-url*="/admin/incidencias/${incidentId}?"]`).click()
    const panel = admin.locator("#modal")
    await expect(panel.locator(".ixTitle h2")).toHaveText("Dirección incorrecta")
    await expect(panel.locator(".ixPhoto")).toHaveCount(1)
    await panel.getByRole("button", { name: "Añadir nota" }).click()
    await panel.locator('[name="decision[message]"]').fill("Confirmar el número 123 en la esquina y volver a intentar")
    await panel.getByRole("button", { name: "Guardar nota" }).click()
    await expect(panel.locator(".ixTimeline")).toContainText("Confirmar el número 123", { timeout: 30000 })
    await page.locator('[data-tab="inbox"][data-repartidor-target="nav"]').click()
    await expect(page.locator('[data-driver-workflow-target="inbox"]')).toContainText("Confirmar el número 123", { timeout: 30000 })
    await page.locator('[data-tab="route"][data-repartidor-target="nav"]').click()
    await page.getByRole("button", { name: "Iniciar vuelta" }).click()
    await expect(page.getByRole("button", { name: "Iniciar vuelta" })).toHaveCount(0)
    await page.locator('[data-tab="deliveries"][data-repartidor-target="nav"]').click()
    await page.locator(`.delivery-item[data-visit-id="${data.visit_ids[0]}"]`).click()
    const visit = page.locator(`#visit-${data.visit_ids[0]}`)
    await visit.locator('[name="visit[status]"]').selectOption("completed")
    await visit.locator('[name="visit[items][][delivered_quantity]"]').fill("20")
    await visit.getByLabel("Confirmo que los datos de esta visita son correctos.").check()
    await visit.getByRole("button", { name: "Guardar visita" }).click()
    await expect.poll(() => fixture("workflow_inspect", data.company_id).visits[0], { timeout: 45000 }).toBe("completed")
    const finished = fixture("workflow_inspect", data.company_id)
    expect(finished.incidents[0][1]).toBe("resolved")
    expect(finished.visits).toEqual(["completed", "pending", "pending"])
    expect(finished.events).toContain("note")
    await panel.getByRole("button", { name: "Cerrar" }).click()
    await admin.reload()
    await expect(admin.locator(`.ixReport[data-url*="/admin/incidencias/${incidentId}?"]`)).toContainText("Resuelta")
  } finally {
    await context?.close(); await adminContext?.close()
    fixture("cleanup", data.company_id)
    rmSync(profile, { recursive: true, force: true })
  }
})
