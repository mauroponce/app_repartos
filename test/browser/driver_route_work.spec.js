import { test, expect } from "@playwright/test"
import { execFileSync } from "node:child_process"

const fixture = (action,id="") => {
  const command = process.env.PWA_TEST_SERVER === "1" ? ["bin/rails"] : ["docker","compose","exec","-T","web","bin/rails"]
  const output = execFileSync(command[0], [...command.slice(1),"runner","test/browser/single_route_fixtures.rb",action,String(id)], {encoding:"utf8",env:process.env.PWA_TEST_SERVER === "1" ? {...process.env,RAILS_ENV:"test"}:process.env})
  return output.trim() ? JSON.parse(output.trim().split("\n").at(-1)) : null
}

test("driver work keeps linked and explicit selections through map and saves missing locations in a draft", async ({page})=>{
  test.setTimeout(150000)
  const data = fixture("create_driver_work")
  try {
    await page.goto("/session/new")
    await page.locator('[name="email_address"]').fill(data.manager_email)
    await page.locator('[name="password"]').fill(data.password)
    await page.getByRole("button",{name:"Ingresar",exact:true}).click()
    await page.waitForURL(url=>url.pathname.startsWith("/admin"))
    await page.goto(`/admin/planificar-rutas?date=${data.date}&driver_id=${data.driver_id}`)
    const work = page.locator("#planning-driver-work")
    await expect(work).toBeVisible()
    await page.setViewportSize({width:1440,height:900})
    await page.getByRole("button",{name:"Modo claro"}).first().click()
    await expect(page.locator("html")).toHaveAttribute("data-theme","light")
    await page.setViewportSize({width:390,height:844})
    await expect(work.locator('input[name="order_ids[]"]:checked')).toHaveCount(2)
    await expect(work.locator("[data-driver-work-summary]")).toContainText("1 parada")
    await work.locator(`input[name="order_ids[]"][value="${data.unlinked_id}"]`).check()
    await expect(work.locator("[data-driver-work-summary]")).toContainText("2 paradas")
    await work.getByRole("button",{name:"Elegir estos pedidos en Mapa"}).click()
    await expect(page.locator(".daily-planning-map-panel")).toBeVisible()
    await expect(page.locator('#daily-planning-orders-list input[name="order_ids[]"]:checked')).toHaveCount(3)
    await expect(work.locator(`input[value="${data.unlinked_id}"]`)).toBeChecked()
    await work.getByRole("button",{name:"Optimizar ruta",exact:true}).click()
    await page.waitForURL(url=>url.searchParams.has("run_id"))
    await expect(page.locator(".daily-planning-run")).toHaveCount(1)
    await expect(page.locator(".flash")).toContainText("Borrador guardado")
    expect(fixture("inspect_run",data.company_id)).toMatchObject({status:"draft",proposals:0})
  } finally { fixture("cleanup",data.company_id) }
})
