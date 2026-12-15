# Instructions

- Following Playwright test failed.
- Explain why, be concise, respect Playwright best practices.
- Provide a snippet of code with the fix, if possible.

# Test info

- Name: operations.spec.js >> the v2 date dialog opens another day and browser back restores its routes
- Location: test/browser/operations.spec.js:37:1

# Error details

```
Error: expect(locator).toHaveAttribute(expected) failed

Locator:  locator('#operations-board')
Expected: "2026-12-15"
Received: "2026-12-16"
Timeout:  5000ms

Call log:
  - Expect "toHaveAttribute" locator('#operations-board') with timeout 5000ms
  - waiting for locator('#operations-board')
    13 × locator resolved to <div id="operations-board" data-snapshot-request="" data-updated-at="00:49:34" data-operations-target="board" data-snapshot-date="2026-12-16">…</div>
       - unexpected value "2026-12-16"

```

```yaml
- complementary:
  - img "RutaHoy"
  - button "Contraer menú"
  - navigation "Navegación principal":
    - text: Seguir
    - link "Seguimiento":
      - /url: /admin/operaciones?date=2026-12-16
    - link "Hojas de ruta":
      - /url: /admin/hojas-de-ruta-v2?date=2026-12-16
  - link "Configuración":
    - /url: /admin/configuracion-empresa/edit
  - button "Cambiar apariencia": Modo oscuro
  - text: PB PWA Browser Test Administración
- main:
  - navigation "Módulos":
    - link "Programar":
      - /url: /admin/clientes
    - link "Organizar":
      - /url: /admin/planificar-rutas?date=2026-12-16
    - link "Seguir":
      - /url: /admin/operaciones?date=2026-12-16
    - link "Analizar":
      - /url: /admin/resumen-del-dia-v2?date=2026-12-16
  - link "Configuración de empresa":
    - /url: /admin/configuracion-empresa/edit
  - heading "Seguimiento" [level=1]
  - link "Día anterior":
    - /url: /admin/operaciones?date=2026-12-15
  - button "Mié 16 dic"
  - link "Día siguiente":
    - /url: /admin/operaciones?date=2026-12-17
  - button "Rutas del día"
  - strong: 0 rutas publicadas
  - text: 0 paradas Datos confirmados
  - link "Próxima semana":
    - /url: /admin/operaciones?date=2026-12-23
  - region "Rutas publicadas de la jornada":
    - heading "Sin rutas publicadas" [level=2]
    - paragraph: Las hojas aparecerán acá después de publicarlas.
    - link "Planificar rutas":
      - /url: http://127.0.0.1:3006/admin/planificar-rutas?date=2026-12-15
  - region "Mapa de la jornada":
    - application "Mapa OpenStreetMap de rutas y paradas":
      - button "Acercar"
      - button "Alejar"
      - text: ©
      - link "OpenStreetMap":
        - /url: https://www.openstreetmap.org/copyright
    - button "Centrar mapa"
```

# Test source

```ts
  1   | import { test, expect } from "./playwright_test.js"
  2   | import { execFileSync } from "node:child_process"
  3   | import { createHash } from "node:crypto"
  4   | 
  5   | const fixture = (action, id = "") => {
  6   |   const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker", "compose", "exec", "-T", "web", "bin/rails"]
  7   |   const output = execFileSync(command[0], [...command.slice(1), "runner", "test/browser/fixtures.rb", action, String(id)], {
  8   |     encoding: "utf8", env: process.env.PWA_TEST_SERVER === "1" ? { ...process.env, RAILS_ENV: "test" } : process.env
  9   |   })
  10  |   return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
  11  | }
  12  | 
  13  | async function login(page, email, password) {
  14  |   const digest = createHash("sha256").update(email).digest()
  15  |   await page.route("**/session", route => route.continue({ headers: {
  16  |     ...route.request().headers(), "X-Forwarded-For": `198.18.${digest[0]}.${digest[1]}`
  17  |   } }))
  18  |   await page.goto("/session/new")
  19  |   await page.locator('[name="email_address"]').fill(email)
  20  |   await page.locator('[name="password"]').fill(password)
  21  |   await page.getByRole("button", { name: "Ingresar" }).click()
  22  |   await page.waitForURL(url => ["/admin", "/repartidor"].includes(url.pathname))
  23  | }
  24  | 
  25  | async function ready(page) {
  26  |   await expect(page.locator('[data-repartidor-target="syncStatus"]')).toContainText("Datos descargados", { timeout: 30000 })
  27  | }
  28  | 
  29  | async function forceSync(page) {
  30  |   await page.evaluate(async () => {
  31  |     const root = document.querySelector('[data-controller~="repartidor"]')
  32  |     const controller = window.Stimulus.getControllerForElementAndIdentifier(root, "repartidor")
  33  |     await controller.syncNow({ type: "click" })
  34  |   })
  35  | }
  36  | 
  37  | test("the v2 date dialog opens another day and browser back restores its routes", async ({ page }) => {
  38  |   await page.setViewportSize({ width: 1365, height: 900 })
  39  |   const data = fixture("create")
  40  |   const setup = fixture("operations", data.company_id)
  41  |   try {
  42  |     await login(page, setup.manager_email, data.password)
  43  |     await page.goto("/admin/operaciones")
  44  |     await expect(page.locator(".operations-run").first()).toBeVisible()
  45  |     const previousDate = await page.locator("#operations-board").getAttribute("data-snapshot-date")
  46  |     const nextDate = new Date(`${previousDate}T12:00:00Z`)
  47  |     nextDate.setUTCDate(nextDate.getUTCDate() + 1)
  48  |     await page.locator('[data-v2-action="calendar"]').click()
  49  |     await page.locator("#modal[open] input[type=date]").fill(nextDate.toISOString().slice(0, 10))
  50  |     await page.getByRole("button", { name: "Ir a la fecha" }).click()
  51  |     await expect(page.locator("#operations-board")).toHaveAttribute("data-snapshot-date", nextDate.toISOString().slice(0, 10))
  52  |     await expect(page.locator(".operations-run")).toHaveCount(0)
  53  |     await page.goBack()
  54  |     expect(new URL(page.url()).searchParams.get("date")).not.toBe(nextDate.toISOString().slice(0, 10))
> 55  |     await expect(page.locator("#operations-board")).toHaveAttribute("data-snapshot-date", previousDate)
      |                                                     ^ Error: expect(locator).toHaveAttribute(expected) failed
  56  |     await expect(page.locator(".operations-run").first()).toBeVisible()
  57  |   } finally {
  58  |     fixture("cleanup", data.company_id)
  59  |   }
  60  | })
  61  | 
  62  | test("a late Turbo stream from another day cannot replace the v2 date", async ({ page }) => {
  63  |   await page.setViewportSize({ width: 1365, height: 900 })
  64  |   const data = fixture("create")
  65  |   const setup = fixture("operations", data.company_id)
  66  |   try {
  67  |     await login(page, setup.manager_email, data.password)
  68  |     await page.goto("/admin/operaciones")
  69  |     const confirmed = await page.locator("#operations-board").getAttribute("data-snapshot-date")
  70  |     const next = new Date(`${confirmed}T12:00:00Z`)
  71  |     next.setUTCDate(next.getUTCDate() + 1)
  72  |     const response = await page.request.get(`/admin/operaciones/estado?date=${confirmed}`)
  73  |     expect(response.ok()).toBe(true)
  74  |     const lateBoard = (await response.text()).match(/<turbo-stream[^>]*target="operations-board"[^>]*>[\s\S]*?<\/turbo-stream>/)?.[0]
  75  |     expect(lateBoard).toBeTruthy()
  76  |     await page.getByRole("link", { name: "Día siguiente" }).click()
  77  |     await expect(page.locator("#operations-board")).toHaveAttribute("data-snapshot-date", next.toISOString().slice(0, 10))
  78  |     await page.evaluate(async html => {
  79  |       const imports = JSON.parse(document.querySelector('script[type="importmap"]').textContent).imports
  80  |       const { Turbo } = await import(imports["@hotwired/turbo-rails"])
  81  |       Turbo.renderStreamMessage(html)
  82  |     }, lateBoard)
  83  |     await expect(page.locator("#operations-board")).toHaveAttribute("data-snapshot-date", next.toISOString().slice(0, 10))
  84  |   } finally { fixture("cleanup", data.company_id) }
  85  | })
  86  | 
  87  | test("route list and detail work when Leaflet cannot start", async ({ page }) => {
  88  |   await page.setViewportSize({ width: 1365, height: 900 })
  89  |   const data = fixture("create")
  90  |   const setup = fixture("operations", data.company_id)
  91  |   try {
  92  |     await page.route("**/assets/leaflet-*.js", route => route.fulfill({ status: 503, body: "Map unavailable" }))
  93  |     await login(page, setup.manager_email, data.password)
  94  |     await page.goto("/admin/operaciones")
  95  |     await expect(page.locator('[data-operations-target="mapStatus"]')).toContainText("Mapa no disponible")
  96  |     await expect(page.locator(".operations-run-select").first()).toBeVisible()
  97  |     await page.locator(".operations-run-select").first().click()
  98  |     await expect(page.locator(".ops-route-name")).toBeVisible()
  99  |     await expect(page.locator(".ops-detail-stops li").first()).toBeVisible()
  100 |   } finally {
  101 |     fixture("cleanup", data.company_id)
  102 |   }
  103 | })
  104 | 
  105 | test("JSON failure has a different state from unavailable map tiles", async ({ page }) => {
  106 |   await page.setViewportSize({ width: 1365, height: 900 })
  107 |   const data = fixture("create")
  108 |   const setup = fixture("operations", data.company_id)
  109 |   try {
  110 |     await page.route("**/admin/operaciones/mapa?*", route => route.fulfill({ status: 503, body: "Unavailable" }))
  111 |     await login(page, setup.manager_email, data.password)
  112 |     await page.goto("/admin/operaciones")
  113 |     await expect(page.locator('[data-operations-target="mapStatus"]')).toContainText("No se pudieron obtener las paradas")
  114 |     await expect(page.locator(".operations-run-select").first()).toBeVisible()
  115 |   } finally { fixture("cleanup", data.company_id) }
  116 | })
  117 | 
  118 | test("tile failure leaves the route list usable", async ({ page }) => {
  119 |   await page.setViewportSize({ width: 1365, height: 900 })
  120 |   const data = fixture("create")
  121 |   const setup = fixture("operations", data.company_id)
  122 |   try {
  123 |     await page.route("https://tile.openstreetmap.org/**", route => route.abort())
  124 |     await login(page, setup.manager_email, data.password)
  125 |     await page.goto("/admin/operaciones")
  126 |     await expect(page.locator('[data-operations-target="mapStatus"]')).toContainText("teselas")
  127 |     await page.locator(".operations-run-select").first().click()
  128 |     await expect(page.locator(".ops-detail-stops li").first()).toBeVisible()
  129 |   } finally { fixture("cleanup", data.company_id) }
  130 | })
  131 | 
  132 | test("mobile follow-up opens the map and returns to published routes", async ({ page }) => {
  133 |   const data = fixture("create")
  134 |   const setup = fixture("operations", data.company_id)
  135 |   try {
  136 |     await page.route("https://tile.openstreetmap.org/**", route => route.abort())
  137 |     await login(page, setup.manager_email, data.password)
  138 |     await page.goto("/admin/operaciones")
  139 |     await expect(page.locator(".operations-run-select").first()).toBeVisible()
  140 |     await page.locator(".v2-follow .listTab button").click()
  141 |     await expect(page.locator(".operations-map-panel")).toBeVisible()
  142 |     await expect(page.locator(".operations-mobile-back")).toBeVisible()
  143 |     await page.locator(".operations-mobile-back").click()
  144 |     await expect(page.locator(".operations-run-select").first()).toBeVisible()
  145 |     await page.locator("[data-v2-follow-all]").click()
  146 |     await expect(page.locator("#modal[open]")).toContainText("Rutas del")
  147 |     await expect(page.locator("#modal[open] a.primary")).toHaveAttribute("href", /planificar-rutas.*date=/)
  148 |   } finally { fixture("cleanup", data.company_id) }
  149 | })
  150 | 
  151 | test("Turbo Streams update delivery counters and show driver GPS without polling", async ({ page, context, browser, baseURL }) => {
  152 |   test.setTimeout(150000)
  153 |   const data = fixture("create")
  154 |   fixture("start", data.company_id)
  155 |   const setup = fixture("operations", data.company_id)
```