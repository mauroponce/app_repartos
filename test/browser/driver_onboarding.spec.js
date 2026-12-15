import { test, expect } from "./playwright_test.js"
import { fixture, login } from "./planning_test_helpers.js"

test("cinco conductores se crean en el formulario v2 con color y turnos", async ({ page }) => {
  test.setTimeout(180000)
  const account = fixture("create"), manager = fixture("operations", account.company_id)
  const names = ["Ana Suárez", "Bruno Paz", "Camila Ríos", "Diego Luna", "Elena Sol"]
  try {
    await login(page, manager.manager_email, account.password)
    await page.goto("/admin/repartidores")
    const before = await page.locator("tr[data-v2-row]").count()
    const add = page.getByRole("link", { name: "Agregar conductor" }).first()
    await add.click()
    await expect(page.getByRole("dialog", { name: "Agregar conductor" })).toBeVisible()
    await expect(page.getByRole("dialog", { name: "Agregar conductor" }).getByRole("button", { name: "Cerrar" })).toBeFocused()
    await page.keyboard.press("Escape")
    await expect(page).toHaveURL(/\/admin\/repartidores(?:\?date=\d{4}-\d{2}-\d{2})?$/)
    await expect(page.getByRole("dialog", { name: "Agregar conductor" })).toHaveCount(0)

    for (const [index, name] of names.entries()) {
      await page.setViewportSize({ width: index % 2 ? 390 : 1440, height: 844 })
      await page.goto("/admin/repartidores/nuevo")
      const form = page.getByRole("dialog", { name: "Agregar conductor" })
      await expect(form).toBeVisible()
      await form.getByLabel("Nombre y apellido").fill(name)
      await form.getByLabel("Correo electrónico (opcional)").fill(`driver-v2-${account.company_id}-${index}@example.test`)
      if (index === 0) {
        await form.locator('.colors label:has(input[aria-label="Verde"])').click()
        await form.getByRole("button", { name: "Días y horarios" }).first().click()
        await form.getByRole("checkbox", { name: "Sábado", exact: true }).check()
        await form.getByLabel("Entrada del sábado").fill("09:00")
        await form.getByLabel("Salida del sábado").fill("13:00")
        await form.getByRole("button", { name: "Datos generales" }).click()
      }
      await form.getByRole("button", { name: "Guardar conductor" }).click()
      await expect(page).toHaveURL(/\/admin\/repartidores$/)
      await expect(page.locator('#app > [role="status"]')).toContainText("Conductor guardado")
      await expect(page.locator("tr[data-v2-row]").filter({ hasText: name })).toBeVisible()
    }
    await expect(page.locator("tr[data-v2-row]")).toHaveCount(before + 5)
    await page.getByRole("searchbox", { name: "Buscar conductor" }).fill("Camila Ríos")
    await expect(page.locator("tr[data-v2-row]:visible")).toHaveCount(1)
    await page.getByRole("searchbox", { name: "Buscar conductor" }).fill("")
    await page.getByRole("link", { name: "Editar Ana Suárez" }).click()
    await expect(page.getByRole("dialog", { name: "Editar conductor" })).toBeVisible()
    await page.getByRole("button", { name: "Días y horarios" }).first().click()
    await expect(page.getByRole("checkbox", { name: "Sábado", exact: true })).toBeChecked()
    await expect(page.getByLabel("Entrada del sábado")).toHaveValue("09:00")
  } finally { fixture("cleanup", account.company_id) }
})
