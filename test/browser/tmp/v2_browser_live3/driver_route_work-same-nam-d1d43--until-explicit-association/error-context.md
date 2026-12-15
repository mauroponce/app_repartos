# Instructions

- Following Playwright test failed.
- Explain why, be concise, respect Playwright best practices.
- Provide a snippet of code with the fix, if possible.

# Test info

- Name: driver_route_work.spec.js >> same-name imported profiles remain separate until explicit association
- Location: test/browser/driver_route_work.spec.js:33:1

# Error details

```
Error: expect(locator).toContainText(expected) failed

Locator: locator('.flash')
Expected substring: "Perfil"
Timeout: 5000ms
Error: element(s) not found

Call log:
  - Expect "toContainText" locator('.flash') with timeout 5000ms
  - waiting for locator('.flash')

```

```yaml
- complementary "Navegación principal":
  - link "RutaHoy, Planificar rutas":
    - /url: /admin/planificar-rutas
  - navigation "Secciones":
    - link "Planificar rutas":
      - /url: /admin/planificar-rutas
    - link "Seguimiento":
      - /url: /admin/operaciones
    - link "Clientes":
      - /url: /admin/clientes
    - link "Productos":
      - /url: /admin/productos
    - link "Repartidores":
      - /url: /admin/repartidores
    - link "Configuración":
      - /url: /admin/configuracion-empresa/edit
  - link "Primeros pasos":
    - /url: /admin/planificar-rutas#first-steps
  - button "Cambiar apariencia": Modo claro
  - group:
    - text: DW
    - strong: Driver Work Browser Test
    - text: Administración
- button "Abrir menú"
- main:
  - dialog "María Repartidora":
    - heading "María Repartidora" [level=1]
    - paragraph: Driver Work Browser Test
    - link "Cerrar detalle":
      - /url: /admin/repartidores
    - text: Activo
    - term: Email de acceso
    - definition: pwa-test-single-route-driver-2ebf58868160@example.test
    - term: Teléfono
    - definition: Sin informar
    - term: Repartos asociados
    - definition: "0"
    - strong: Acceso desde el celular
    - paragraph: Compartí la contraseña por separado.
    - button "Copiar mensaje"
    - group:
      - text: Vincular perfil de una planilla
      - paragraph: Confirmá solo si corresponde a María Repartidora (pwa-test-single-route-driver-2ebf58868160@example.test). El vínculo se usará para sugerir pedidos futuros; no reasigna rutas ni publica.
      - strong: "María Repartidora · perfil #21"
      - text: 2 pedidos libres del 15/12
      - button "Vincular con María Repartidora"
      - strong: "María Repartidora · perfil #22"
      - text: 1 pedidos libres del 15/12
      - button "Vincular con María Repartidora"
    - paragraph:
      - link "Volver a Planificar rutas →":
        - /url: /admin/planificar-rutas?date=2026-12-15&driver_id=618
    - heading "Últimos repartos" [level=2]
    - paragraph: Todavía no tiene repartos asociados.
    - link "Volver a repartidores":
      - /url: /admin/repartidores
    - link "Editar repartidor":
      - /url: /admin/repartidores/618/editar
    - button "Eliminar repartidor"
    - paragraph: Si tiene repartos asociados, cambiá su estado a inactivo desde la edición para conservar el historial.
```

# Test source

```ts
  1  | import { test, expect } from "./playwright_test.js"
  2  | import { fixture, login, available, refresh, save, review, publish } from "./planning_test_helpers.js"
  3  | const source = "single_route_fixtures"
  4  | 
  5  | test("driver work shares linked and explicit selections with the simultaneous map", async ({ page }) => {
  6  |   const data = fixture("create_driver_work", "", source)
  7  |   try {
  8  |     await page.setViewportSize({ width: 1366, height: 768 })
  9  |     await login(page, data.manager_email, data.password)
  10 |     await page.goto(`/admin/planificar-rutas?date=${data.date}&driver_id=${data.driver_id}`)
  11 |     await expect(page.locator(".planning-editor")).toBeVisible(); await expect(page.locator(".planning-map")).toBeVisible()
  12 |     await expect(page.locator(".planning-stop")).toHaveCount(1)
  13 |     await expect(page.locator(".planning-stop")).toContainText("2 pedidos en esta parada")
  14 |     await expect(page.locator("#planning-driver-work, .planning-steps")).toHaveCount(0)
  15 |     await available(page)
  16 |     await expect(page.locator(".planning-available-order input:checked")).toHaveCount(2)
  17 |     await page.locator(`[data-order-id="${data.unlinked_id}"] input`).check()
  18 |     await page.setViewportSize({ width: 390, height: 844 })
  19 |     await page.locator(".v2-planning .listTab button").click()
  20 |     await expect(page.locator(".planning-map")).toBeVisible()
  21 |     await page.locator(".planning-mobile-back").click()
  22 |     await expect(page.locator(".planning-available-order input:checked")).toHaveCount(3)
  23 |     await refresh(page)
  24 |     await expect(page.locator(".planning-available-order input:checked")).toHaveCount(3)
  25 |     await page.locator('[data-daily-planning-target="seeRoute"]').click()
  26 |     await expect(page.locator(".planning-stop")).toHaveCount(2)
  27 |     await review(page)
  28 |     await expect(page.locator("[data-review-counts]")).toContainText("2 paradas · 2 entregas · 1 visita")
  29 |     expect(fixture("inspect_run", data.company_id, source)).toMatchObject({ status: "draft", proposals: 0 })
  30 |   } finally { fixture("cleanup", data.company_id, source) }
  31 | })
  32 | 
  33 | test("same-name imported profiles remain separate until explicit association", async ({ page }) => {
  34 |   const data = fixture("create_driver_work_unlinked", "", source)
  35 |   try {
  36 |     await login(page, data.manager_email, data.password)
  37 |     await page.goto(`/admin/planificar-rutas?date=${data.date}&driver_id=${data.driver_id}`)
  38 |     await expect(page.locator(".planning-stop")).toHaveCount(0)
  39 |     await available(page)
  40 |     await expect(page.locator(".planning-available-order input:checked")).toHaveCount(0)
  41 |     await page.locator(`[data-order-id="${data.linked_ids[0]}"] input`).check()
  42 |     await page.locator('[data-daily-planning-target="seeRoute"]').click()
  43 |     await page.locator(".planning-stop .nameBtn").first().click()
  44 |     await page.getByRole("link", { name: /Revisar asociación de/ }).click()
  45 |     page.once("dialog", dialog => dialog.accept())
  46 |     await page.locator(`#driver-profile-${data.profile_id}`).getByRole("button", { name: /Vincular con/ }).click()
> 47 |     await expect(page.locator(".flash")).toContainText("Perfil")
     |                                          ^ Error: expect(locator).toContainText(expected) failed
  48 |     await page.getByRole("link", { name: /Volver a Planificar rutas/ }).click()
  49 |     // A restored manual preparation is retained; the newly linked work can be added explicitly.
  50 |     await available(page)
  51 |     await expect(page.locator(`[data-order-id="${data.linked_ids[0]}"] input`)).toBeChecked()
  52 |     await expect(page.locator(`[data-order-id="${data.unlinked_id}"] input`)).not.toBeChecked()
  53 |     await page.locator(".planning-picker-filters summary").click()
  54 |     await page.locator('[data-daily-planning-target="linkFilter"]').selectOption("linked")
  55 |     await expect(page.locator(".planning-available-order")).toHaveCount(2)
  56 |   } finally { fixture("cleanup", data.company_id, source) }
  57 | })
  58 | 
  59 | test("first journey creates a manual visit and publishes only after review", async ({ page }) => {
  60 |   const data = fixture("create_first_journey", "", source)
  61 |   try {
  62 |     await login(page, data.manager_email, data.password)
  63 |     await page.goto("/admin/planificar-rutas")
  64 |     await expect(page.locator(".planning-onboarding")).toContainText("Agregar repartidor")
  65 |     await page.locator(".planning-onboarding").getByRole("link", { name: /Agregar repartidor/ }).click()
  66 |     await page.getByLabel("Nombre y apellido").fill("Ana Primera")
  67 |     await page.getByRole("button", { name: "Guardar conductor" }).click()
  68 |     await expect(page).toHaveURL(/\/admin\/planificar-rutas/)
  69 |     await expect(page.locator(".planning-onboarding")).toContainText("Agregar cliente")
  70 |     await page.locator(".planning-onboarding").getByRole("link", { name: /Agregar cliente/ }).click()
  71 |     const customerDialog = page.getByRole("dialog", { name: "Agregar cliente" })
  72 |     await customerDialog.getByLabel("Nombre del comercio").fill("Primer comercio")
  73 |     await customerDialog.getByLabel("Calle y altura").fill("Calle Falsa 123")
  74 |     await customerDialog.getByLabel("Localidad").fill("Adrogué")
  75 |     await customerDialog.getByRole("button", { name: "Guardar cliente" }).click()
  76 |     await expect(page.locator(".planning-onboarding")).toContainText("1 cliente")
  77 |     await page.getByRole("button", { name: "Agregar parada" }).first().click()
  78 |     const quick = page.locator("dialog#orderModal")
  79 |     await expect(quick).toBeVisible()
  80 |     await quick.getByRole("combobox", { name: "Cliente" }).fill("Primer comercio")
  81 |     await quick.getByRole("option", { name: /Primer comercio/ }).click()
  82 |     await quick.getByLabel("Tipo de parada").selectOption("visit")
  83 |     await quick.getByRole("button", { name: /Guardar para el/ }).click()
  84 |     await expect(quick).toBeHidden()
  85 |     await expect(page.locator(".planning-stop")).toContainText("Visita")
  86 |     const driverId = await page.locator("#planning-driver option").filter({ hasText: "Ana Primera" }).getAttribute("value")
  87 |     await page.locator("#planning-driver").selectOption(driverId)
  88 |     await review(page)
  89 |     await expect(page.locator(".planning-published")).toBeHidden()
  90 |     await publish(page)
  91 |     await page.locator(".planning-published").getByRole("link", { name: /Ver seguimiento/ }).click()
  92 |     await expect(page).toHaveURL(/\/admin\/operaciones\?date=.*run_id=/)
  93 |     await expect(page.locator(".operations-run")).toHaveCount(1)
  94 |   } finally { fixture("cleanup", data.company_id, source) }
  95 | })
  96 | 
```