import { expect } from "@playwright/test"

export async function syncNow(page) {
  await page.locator(".v4-sync").click()
  const dialog = page.getByRole("dialog", { name: "Sincronización" })
  await expect(dialog).toBeVisible()
  await dialog.getByRole("button", { name: "Sincronizar ahora" }).click()
  await expect(dialog).toBeHidden()
}
