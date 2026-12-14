import { test, expect } from "./playwright_test.js"
import { mkdirSync } from "node:fs"
import { railsRunner } from "./rails_runner.js"

const fixture = (action, id = "") => railsRunner("test/browser/fixtures.rb", action, id)
const captureDir = `${process.env.PWA_TEST_OUTPUT_DIR || "tmp"}/driver-onboarding`

async function login(page, email, password) {
  await page.goto("/session/new")
  await page.getByLabel("Email", { exact: true }).fill(email)
  await page.getByLabel("Contraseña", { exact: true }).fill(password)
  await page.getByRole("button", { name: "Ingresar", exact: true }).click()
  await page.waitForURL(url => !url.pathname.endsWith("/session/new"))
}

test("alta breve, copia, cinco repartidores y acceso independiente", async ({ page, context, browser }) => {
  test.setTimeout(180000)
  mkdirSync(captureDir, { recursive: true })
  const account = fixture("create")
  const manager = fixture("operations", account.company_id)
  const password = account.password
  const names = ["Ana Suárez", "Bruno Paz", "Camila Ríos", "Diego Luna", "Elena Sol"]
  const email = index => `new-driver-${account.company_id}-${index}@example.test`
  const combinations = [
    { theme: "dark", width: 1440, height: 900, label: "desktop-dark" },
    { theme: "dark", width: 360, height: 740, label: "mobile-dark" },
    { theme: "light", width: 1440, height: 900, label: "desktop-light" },
    { theme: "light", width: 360, height: 740, label: "mobile-light" }
  ]
  try {
    await login(page, manager.manager_email, password)
    await context.grantPermissions(["clipboard-read", "clipboard-write"])
    await page.goto("/admin/repartidores")
    const newLink = page.getByRole("link", { name: "Agregar repartidor" }).first()
    await newLink.click()
    await expect(page.getByLabel("Nombre y apellido")).toBeFocused()
    await page.getByLabel("Contraseña inicial").fill("Temporal-2026-123")
    await page.keyboard.press("Escape")
    await expect(newLink).toBeFocused()
    await newLink.click()
    await expect(page.getByLabel("Contraseña inicial")).toBeEmpty()
    await page.getByRole("button", { name: "Mostrar contraseña" }).click()
    await expect(page.getByRole("button", { name: "Ocultar contraseña" })).toBeVisible()
    await page.getByRole("button", { name: "Ocultar contraseña" }).click()

    for (const [index, combination] of combinations.entries()) {
      await page.setViewportSize({ width: combination.width, height: combination.height })
      await page.evaluate(theme => window.RutaHoyTheme.set(theme), combination.theme)
      if (index) await page.goto("/admin/repartidores/nuevo")
      await expect(page.locator("html")).toHaveAttribute("data-theme", combination.theme)
      await expect(page.getByRole("dialog", { name: "Agregar repartidor" })).toBeVisible()
      await expect(page.getByLabel("Contraseña inicial")).toBeEmpty()
      await page.screenshot({ path: `${captureDir}/alta-${combination.label}.png` })
      await page.getByLabel("Nombre y apellido").fill(names[index])
      if (index !== 1) await page.getByLabel("Teléfono (opcional)").fill("+54 11 5555-1234")
      await page.getByLabel("Email de acceso").fill(email(index))
      await page.getByLabel("Contraseña inicial").fill(password)
      const create = page.getByRole("button", { name: "Crear repartidor" })
      if (index === 0) await create.dblclick()
      else await create.click()
      await expect(page).toHaveURL(/\/admin\/repartidores$/)
      await expect(page.getByRole("heading", { name: `Ya podés asignarle rutas a ${names[index]}.` })).toBeVisible()
      await page.screenshot({ path: `${captureDir}/exito-${combination.label}.png` })
      const notice = page.locator(".driver-created-notice")
      const message = await notice.getAttribute("data-clipboard-value-value")
      expect(message).toContain(email(index))
      expect(message).not.toContain(password)
      if (index === 0) {
        await notice.getByRole("button", { name: "Copiar mensaje" }).click()
        await expect(notice.getByRole("status")).toHaveText("Mensaje copiado")
        expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(message)
        const guest = await browser.newContext({ baseURL: new URL(page.url()).origin })
        const driverPage = await guest.newPage()
        try {
          const accessUrl = message.match(/https?:\/\/\S+\/repartidor/)?.[0]
          expect(accessUrl).toBeTruthy()
          await driverPage.goto(accessUrl)
          await expect(driverPage).toHaveURL(/\/session\/new$/)
          await driverPage.getByLabel("Email", { exact: true }).fill(email(index))
          await driverPage.getByLabel("Contraseña", { exact: true }).fill(password)
          await driverPage.getByRole("button", { name: "Ingresar", exact: true }).click()
          await expect(driverPage).toHaveURL(/\/repartidor$/)
        } finally {
          await guest.close()
        }
        await page.evaluate(() => Object.defineProperty(navigator, "clipboard", {
          configurable: true, value: { writeText: async () => { throw new Error("denied") } }
        }))
        await notice.getByRole("button", { name: "Copiar mensaje" }).click()
        await expect(notice.getByRole("status")).toContainText("copialo manualmente")
        await expect(notice.getByLabel("Mensaje para copiar manualmente")).toBeVisible()
        await expect(notice.getByLabel("Mensaje para copiar manualmente")).toHaveValue(message)
      }
      if (index === 1) await expect(page.getByText(names[index]).first()).toBeVisible()
    }

    await page.goto("/admin/repartidores/nuevo")
    await page.getByLabel("Nombre y apellido").fill(names[4])
    await page.getByLabel("Email de acceso").fill(email(4))
    await page.getByLabel("Contraseña inicial").fill(password)
    await page.getByRole("button", { name: "Crear repartidor" }).click()
    await expect(page.getByRole("heading", { name: `Ya podés asignarle rutas a ${names[4]}.` })).toBeVisible()
    await page.getByRole("button", { name: "Descartar aviso" }).click()
    await expect(page.locator(".driver-created-notice")).toHaveCount(0)
    await expect(page.getByRole("link", { name: "Agregar repartidor" }).first()).toBeVisible()

    const driverPath = await page.getByRole("link", { name: names[0], exact: true }).getAttribute("href")
    const editPath = `${driverPath}/editar`
    await page.goto(editPath)
    const passwordSection = page.getByText("Cambiar contraseña", { exact: true })
    await expect(page.locator("details.driver-password-section")).not.toHaveAttribute("open")
    await passwordSection.click()
    await page.getByLabel("Nueva contraseña").fill("Temporal-2026-123")
    await passwordSection.click()
    await passwordSection.click()
    await expect(page.getByLabel("Nueva contraseña")).toBeEmpty()
    await page.getByLabel("Teléfono (opcional)").fill("111 222")
    await page.getByRole("button", { name: "Guardar cambios" }).click()
    await expect(page).toHaveURL(new RegExp(`${driverPath}$`))
    await page.goto(editPath)
    await page.getByLabel("Estado").selectOption("inactive")
    await page.getByRole("button", { name: "Guardar cambios" }).click()
    await expect(page).toHaveURL(new RegExp(`${driverPath}$`))
    await page.goto("/admin/repartidores/nuevo")
    await page.getByLabel("Nombre y apellido").fill("No duplicar")
    await page.getByLabel("Email de acceso").fill(email(0))
    await page.getByLabel("Contraseña inicial").fill(password)
    await page.getByRole("button", { name: "Crear repartidor" }).click()
    await expect(page.getByText("Este email ya está en uso. Probá con otro")).toBeVisible()
    await expect(page.getByLabel("Contraseña inicial")).toBeEmpty()
    await expect(page.getByLabel("Email de acceso")).toBeFocused()
    await page.getByRole("link", { name: "Revisar ficha" }).click()
    await expect(page.getByRole("dialog", { name: "Editar repartidor" })).toBeVisible()
    await page.getByLabel("Estado").selectOption("active")
    await page.getByRole("button", { name: "Guardar cambios" }).click()
    await expect(page).toHaveURL(new RegExp(`${driverPath}$`))
  } finally {
    fixture("cleanup", account.company_id)
  }
})
