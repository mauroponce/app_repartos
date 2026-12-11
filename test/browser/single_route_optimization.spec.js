import { test, expect } from "@playwright/test"
import { execFileSync } from "node:child_process"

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
test("review a road proposal on mobile, apply only positions and download the confirmed order in the driver PWA", async ({page,browser})=>{
  test.setTimeout(180000)
  const data = fixture("create")
  let driverContext
  try {
    await login(page,data.manager_email,data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}`)
    await page.getByRole("button",{name:"Hojas",exact:true}).click()
    const card = page.locator(`.daily-planning-run[data-run-id="${data.run_id}"]`)
    await expect(card).toBeVisible()
    const details = card.locator(".daily-planning-run-detail")
    if (!(await details.evaluate(element=>element.open))) await details.locator(":scope > summary").click()
    await card.getByRole("button",{name:"Optimizar orden",exact:true}).click()
    await expect(card.locator(".daily-planning-review")).toContainText("Calculando propuesta",{timeout:30000})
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
    await page.getByRole("button",{name:"Hojas",exact:true}).click()
    const card = page.locator(`.daily-planning-run[data-run-id="${data.run_id}"]`)
    await expect(card).toBeVisible()
    const details = card.locator(".daily-planning-run-detail")
    if (!(await details.evaluate(element=>element.open))) await details.locator(":scope > summary").click()
    await card.locator(".daily-planning-publication summary").click()
    page.once("dialog", dialog => dialog.accept())
    await card.getByRole("button",{name:"Publicar orden actual",exact:true}).click()
    await expect(card).toContainText("Asignado",{timeout:30000})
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
