import { test, expect } from "./playwright_test.js"
import { execFileSync } from "node:child_process"
import { mkdirSync } from "node:fs"
import { refresh, save, publish, requestOptimization } from "./planning_test_helpers.js"
const captureDir = `${process.env.PWA_TEST_OUTPUT_DIR || "tmp"}/planning-redesign`
mkdirSync(captureDir, { recursive: true })

const fixture = (action,id="") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker","compose","exec","-T","web","bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1),"runner","test/browser/single_route_fixtures.rb",action,String(id)], {encoding:"utf8",env:process.env.PWA_TEST_SERVER === "1" ? {...process.env,RAILS_ENV:"test"}:process.env})
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}
async function login(page,email,password) {
  await page.goto("/session/new")
  await page.locator('[name="email_address"]').fill(email)
  await page.locator('[name="password"]').fill(password)
  await page.getByRole("button",{name:"Ingresar",exact:true}).click()
  await page.waitForURL(url=>url.pathname.startsWith("/admin")||url.pathname.startsWith("/repartidor"))
}
test("review a road proposal on mobile and download the confirmed order in the driver PWA", async ({page,browser})=>{
  test.setTimeout(180000)
  const data = fixture("create")
  let driverContext
  try {
    await login(page,data.manager_email,data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await requestOptimization(page)
    expect(fixture("inspect_run",data.company_id).status).toBe("draft")
    driverContext = await browser.newContext({viewport:{width:390,height:844}})
    const driver = await driverContext.newPage()
    await login(driver,data.driver_email,data.password)
    await driver.goto("/repartidor/api/v1/work")
    expect(JSON.parse(await driver.locator("body").innerText()).packages.map(row=>row.id)).not.toContain(data.run_id)
    fixture("calculate",data.company_id)
    await page.goto(`/admin/repartos/${data.run_id}`)
    await page.getByText("Propuestas de optimización").click()
    await page.getByRole("link",{name:/Propuesta #/}).first().click()
    await expect(page.getByRole("heading",{name:"Ruta propuesta",exact:true})).toBeVisible({timeout:60000})
    await expect(page.locator(".route-preview-map .leaflet-overlay-pane path")).toHaveCount(1)
    await expect(page.locator(".route-preview-map .leaflet-marker-icon")).toHaveCount(5)
    expect(await page.evaluate(()=>document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
    const preview = fixture("inspect",data.company_id)
    expect(preview.actual_ids).toEqual(data.original_ids)
    expect(preview.orders).toEqual(data.orders)
    expect(preview.items).toEqual(data.items)
    await page.screenshot({path:"tmp/ruta-optimizada-mobile.png",fullPage:true})
    page.once("dialog",dialog=>dialog.accept())
    await page.getByRole("button",{name:"Publicar ruta propuesta",exact:true}).click()
    await expect(page).toHaveURL(new RegExp(`/admin/repartos/${data.run_id}$`),{timeout:30000})
    const applied = fixture("inspect",data.company_id)
    expect(applied.status).toBe("applied")
    expect(fixture("inspect_run",data.company_id).status).toBe("assigned")
    expect(applied.actual_ids).toEqual(applied.proposed_ids)
    expect(applied.orders).toEqual(data.orders)
    expect(applied.items).toEqual(data.items)
    await driver.goto("/repartidor")
    await expect(driver.locator('[data-repartidor-target="syncStatus"]')).toContainText("Acceso offline preparado",{timeout:30000})
    const actualIds = await driver.locator(".delivery-item[data-visit-id]").evaluateAll(nodes=>nodes.map(node=>Number(node.dataset.visitId)))
    expect(actualIds).toEqual(applied.proposed_ids)
  } finally { await driverContext?.close(); fixture("cleanup",data.company_id) }
})

test("manual publication sends the original order to the driver without requesting optimization", async ({page,browser})=>{
  test.setTimeout(180000)
  const data = fixture("create")
  let driverContext
  try {
    await login(page,data.manager_email,data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await page.getByRole("button", { name: "Revisar orden manual", exact: true }).click()
    await expect(page.locator('[data-daily-planning-target="review"]')).toBeVisible()
    await publish(page)
    const published = fixture("inspect_run",data.company_id)
    expect(published).toMatchObject({status:"assigned",actual_ids:data.original_ids,proposals:0})
    await page.goto(`/admin/repartos/${data.run_id}`)
    await expect(page.getByRole("heading",{name:"Prueba de optimización vial",exact:true})).toBeVisible()
    expect(await page.evaluate(()=>document.documentElement.scrollWidth <= window.innerWidth)).toBe(true)
    await page.screenshot({path:"tmp/ruta-manual-mobile.png",fullPage:true})
    driverContext = await browser.newContext({viewport:{width:390,height:844}})
    const driver = await driverContext.newPage()
    await login(driver,data.driver_email,data.password)
    await expect(driver.locator('[data-repartidor-target="syncStatus"]')).toContainText("Acceso offline preparado",{timeout:30000})
    const ids = await driver.locator(".delivery-item[data-visit-id]").evaluateAll(nodes=>nodes.map(node=>Number(node.dataset.visitId)))
    expect(ids).toEqual(published.actual_ids)
  } finally { await driverContext?.close(); fixture("cleanup",data.company_id) }
})

test("optimizing saves the visible driver and departure before requesting the proposal", async ({page})=>{
  test.setTimeout(180000)
  const data = fixture("create")
  try {
    await login(page,data.manager_email,data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await page.locator("#planning-driver").selectOption(String(data.second_driver_id))
    await page.getByRole("button", { name: "Editar", exact: true }).click()
    await page.locator('[name="departure"]').fill("09:00")
    await page.getByRole("button", { name: "Aplicar opciones" }).click()
    await requestOptimization(page)
    expect(fixture("inspect_run",data.company_id)).toMatchObject({driver_id:data.second_driver_id,planning_departure:"09:00",proposals:1,status:"draft"})
    fixture("calculate",data.company_id)
    await refresh(page)
    if (await page.locator('[data-daily-planning-target="review"]').isHidden()) await page.locator('[data-daily-planning-target="primary"]').click()
    await expect(page.locator('[data-daily-planning-target="review"]')).toBeVisible()
    const result = fixture("inspect", data.company_id)
    const visibleIds = () => page.locator('.planning-stop').evaluateAll(rows => rows.flatMap(row => JSON.parse(row.dataset.orderIds)))
    const orderedIds = visitIds => visitIds.map(id => String(result.orders.find(order => order.visit_id === id).id))
    await expect(page.getByRole("button",{name:"Propuesta",exact:true})).toBeVisible()
    await page.getByRole("button",{name:"Orden actual",exact:true}).focus()
    await page.keyboard.press("Enter")
    await expect(page.locator('.planning-map .leaflet-overlay-pane path')).toHaveCount(1)
    const original = await visibleIds()
    expect(original).toEqual(orderedIds(result.actual_ids))
    await expect(page.locator('[data-review-notice]')).toContainText(`viaje ${Math.ceil(result.metrics.original.driving / 60)} min`)
    await page.getByRole("button",{name:"Propuesta",exact:true}).click()
    await expect(page.locator('.planning-map .leaflet-overlay-pane path')).toHaveCount(1)
    const proposed = await visibleIds()
    expect(proposed).toEqual(orderedIds(result.proposed_ids))
    expect(proposed).not.toEqual(original)
    const titles = await page.locator('.realPin:has(.markerBall.numbered)').evaluateAll(markers => markers.map(marker => marker.title))
    expect(titles).toEqual(result.proposed_ids.map((id, index) => `${index + 1}. ${result.orders.find(order => order.visit_id === id).customer_name}`))
    await expect(page.locator('[data-review-notice]')).toContainText(`viaje ${Math.ceil(result.metrics.proposed.driving / 60)} min`)
    await page.screenshot({ path: `${captureDir}/revision-propuesta-390-dark.png`, animations: "disabled" })
    await page.getByRole("button", { name: /Editar ruta/ }).click()
    await page.getByRole("button",{name:"Editar",exact:true}).click()
    await page.locator('[name="departure"]').fill("10:00")
    await page.getByRole("button",{name:"Aplicar opciones"}).click()
    await save(page)
    await expect(page.locator('[data-daily-planning-target="calculation"]')).toContainText("desactualizada")
    await expect(page.getByRole("button",{name:"Publicar ruta",exact:true})).toHaveCount(0)
    expect(fixture("inspect_run",data.company_id).status).toBe("draft")

  } finally { fixture("cleanup",data.company_id) }
})
