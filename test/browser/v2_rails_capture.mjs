// Captura pantallas Rails autenticadas con datos aislados de reconstrucción.
// V2_RAILS_URL=http://127.0.0.1:3008 node test/browser/v2_rails_capture.mjs
import { chromium } from '@playwright/test'
import { mkdirSync, writeFileSync, readFileSync } from 'node:fs'
import { resolve, join } from 'node:path'

const origin = process.env.V2_RAILS_URL || 'http://127.0.0.1:3008'
const out = resolve(process.argv[2] || 'tmp/v2-rails')
mkdirSync(out, { recursive: true })
const browser = await chromium.launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires', deviceScaleFactor: 1 })
const tileDir = join(resolve(process.env.V2_REFERENCE_DIR || 'tmp/v2-reference'), 'tiles')
const tileFailures = []
await context.route('https://tile.openstreetmap.org/**', async route => {
  const path = new URL(route.request().url()).pathname
  try {
    if (!/^\/\d+\/\d+\/\d+\.png$/.test(path)) throw new Error(`Tesela inesperada: ${path}`)
    await route.fulfill({ status: 200, contentType: 'image/png', body: readFileSync(join(tileDir, ...path.slice(1).split('/'))) })
  } catch (error) { tileFailures.push(`${path}: ${error.message}`); await route.abort() }
})
const page = await context.newPage()
const records = []
try {
  await page.goto(`${origin}/session/new`)
  await page.locator('input[name="email_address"]').fill(process.env.V2_ADMIN_EMAIL || 'v2.admin@repartos.test')
  await page.locator('input[name="password"]').fill(process.env.V2_ADMIN_PASSWORD || 'Repartos-demo-2026')
  await page.getByRole('button', { name: /ingresar|entrar|iniciar sesión/i }).click()
  await page.waitForURL(url => !url.pathname.includes('/session'), { timeout: 10000 })
  await page.evaluate(() => window.RutaHoyTheme.set('light'))
  for (const [name, route] of [
    ['organizar-vehiculos', '/admin/vehiculos'],
    ['organizar-conductores', '/admin/repartidores'],
    ['programar-clientes', '/admin/clientes'],
    ['programar-productos', '/admin/productos'],
    ['organizar-planificar', '/admin/planificar-rutas'],
    ['seguir-seguimiento', '/admin/operaciones'],
    ['programar-entregas', '/admin/agenda-v2'],
    ['organizar-asignaciones', '/admin/asignaciones-v2'],
    ['organizar-rutas-semanales', '/admin/rutas-semanales-v2'],
    ['seguir-hojas', '/admin/hojas-de-ruta-v2'],
    ['analizar-resumen', '/admin/resumen-del-dia-v2'],
    ['analizar-flota', '/admin/uso-de-flota-v2'],
    ['configuracion', '/admin/configuracion-empresa/edit']
  ]) {
    const response = await page.goto(`${origin}${route}?date=2026-12-14`, { waitUntil: 'domcontentloaded' })
    if (!response?.ok()) throw new Error(`${route}: HTTP ${response?.status()}`)
    const mapPage = ['organizar-planificar', 'seguir-seguimiento'].includes(name)
    if (await page.locator(mapPage ? '#world' : '#directory').count() === 0) throw new Error(`${route}: falta el área principal; URL final ${page.url()}`)
    if (mapPage) {
      await page.locator('#world .leaflet-pane').first().waitFor({ state: 'attached', timeout: 5000 })
      await page.waitForFunction(() => [...document.querySelectorAll('#world .leaflet-tile')].length > 0 &&
        [...document.querySelectorAll('#world .leaflet-tile')].every(tile => tile.complete && tile.naturalWidth > 0), undefined, { timeout: 15000 })
      if (tileFailures.length) throw new Error(`Faltan teselas de la referencia: ${tileFailures.join(', ')}`)
    }
    await page.evaluate(() => document.fonts.ready)
    await page.waitForTimeout(mapPage ? 700 : 250)
    const file = `${name}.png`
    const geometry = await page.evaluate(() => Object.fromEntries(['.side', '#head', '#directory', '#modal'].map(selector => {
      const rect = document.querySelector(selector)?.getBoundingClientRect()
      if (!rect) return [selector, null]
      return [selector, { x: rect.x, y: rect.y, width: rect.width, height: rect.height }]
    })))
    await page.screenshot({ path: join(out, file), fullPage: true })
    records.push({ name, file, title: await page.locator('#head h1').textContent(), geometry })
    if (name === 'organizar-planificar') {
      const capturePlanningDialog = async label => {
        await page.evaluate(() => document.fonts.ready)
        const file = `${label}.png`
        const geometry = await page.evaluate(() => Object.fromEntries(['.side', '#head', '#directory', '#modal'].map(selector => {
          const rect = document.querySelector(selector)?.getBoundingClientRect()
          return [selector, rect ? { x: rect.x, y: rect.y, width: rect.width, height: rect.height } : null]
        })))
        await page.locator('#modal').screenshot({ path: join(out, file) })
        records.push({ name: label, file, title: await page.locator('#head h1').textContent(), geometry })
      }
      await page.locator('#planning-driver').selectOption({ label: 'Camila Acosta · 08:00–17:00' })
      const sprinter = await page.locator('#planning-vehicle option').evaluateAll(options => options.find(option => option.textContent.includes('Sprinter')).value)
      await page.locator('#planning-vehicle').selectOption(sprinter)
      await page.locator('[data-action="daily-planning#selectVisible"]').click()
      await page.locator('[data-action="daily-planning#seeRoute"]').click()
      await page.evaluate(() => document.fonts.ready)
      await page.waitForTimeout(250)
      const preparedFile = 'planificar-armada.png'
      const preparedGeometry = await page.evaluate(() => Object.fromEntries(['.side', '#head', '#directory', '#leftArea', '#world', '#modal'].map(selector => {
        const rect = document.querySelector(selector)?.getBoundingClientRect()
        return [selector, rect ? { x: rect.x, y: rect.y, width: rect.width, height: rect.height } : null]
      })))
      await page.screenshot({ path: join(out, preparedFile), fullPage: true })
      records.push({ name: 'planificar-armada', file: preparedFile, title: await page.locator('#head h1').textContent(), geometry: preparedGeometry })
      await page.locator('.planning-stop [data-action="daily-planning#openStopMenu"]').first().click()
      await capturePlanningDialog('planificar-menu-parada')
      await page.locator('#modal [data-v2-stop-action="quantity"]').first().click()
      await capturePlanningDialog('planificar-paquetes')
      await page.locator('#modal [data-v2-stop-action="close"]').first().click()
    }
    if (name === 'organizar-vehiculos') {
      await page.locator('#head .primary').click()
      await page.locator('#modal[open]').waitFor()
      await page.evaluate(() => document.fonts.ready)
      const dialogFile = 'vehiculo-alta.png'
      const dialogGeometry = await page.evaluate(() => Object.fromEntries(['.side', '#head', '#directory', '#modal'].map(selector => {
        const rect = document.querySelector(selector).getBoundingClientRect()
        return [selector, { x: rect.x, y: rect.y, width: rect.width, height: rect.height }]
      })))
      await page.screenshot({ path: join(out, dialogFile), fullPage: true })
      records.push({ name: 'vehiculo-alta', file: dialogFile, title: await page.locator('#head h1').textContent(), geometry: dialogGeometry })
    }
    if (name === 'programar-clientes') {
      await page.locator('#directory a[href*="/pedido/nuevo"]').first().click()
      await page.locator('#modal[open]').waitFor()
      await page.locator('#orderForm[data-v2-ready="true"]').waitFor()
      await page.locator('#goodList .goodRow').first().waitFor()
      await page.evaluate(() => document.fonts.ready)
      const orderFile = 'pedido-alta.png'
      const orderGeometry = await page.evaluate(() => Object.fromEntries(['.side', '#head', '#directory', '#modal'].map(selector => {
        const rect = document.querySelector(selector).getBoundingClientRect()
        return [selector, { x: rect.x, y: rect.y, width: rect.width, height: rect.height }]
      })))
      await page.screenshot({ path: join(out, orderFile), fullPage: true })
      records.push({ name: 'pedido-alta', file: orderFile, title: await page.locator('#head h1').textContent(), geometry: orderGeometry })
      await page.goto(`${origin}/admin/clientes`)
      await page.locator('#head .primary').click()
      await page.locator('#modal[open]').waitFor()
      await page.waitForFunction(() => {
        const tiles = [...document.querySelectorAll('#mini .leaflet-tile')]
        return tiles.length > 0 && tiles.every(tile => tile.complete && tile.naturalWidth > 0)
      }, undefined, { timeout: 15000 })
      await page.evaluate(() => document.fonts.ready)
      await page.waitForTimeout(250)
      const dialogFile = 'cliente-alta.png'
      const dialogGeometry = await page.evaluate(() => Object.fromEntries(['.side', '#head', '#directory', '#modal'].map(selector => {
        const rect = document.querySelector(selector).getBoundingClientRect()
        return [selector, { x: rect.x, y: rect.y, width: rect.width, height: rect.height }]
      })))
      await page.screenshot({ path: join(out, dialogFile), fullPage: true })
      records.push({ name: 'cliente-alta', file: dialogFile, title: await page.locator('#head h1').textContent(), geometry: dialogGeometry })
    }
    if (name === 'programar-productos') {
      await page.locator('#head .primary').click()
      await page.locator('#modal[open]').waitFor()
      await page.evaluate(() => document.fonts.ready)
      const dialogFile = 'producto-alta.png'
      const dialogGeometry = await page.evaluate(() => Object.fromEntries(['.side', '#head', '#directory', '#modal'].map(selector => {
        const rect = document.querySelector(selector).getBoundingClientRect()
        return [selector, { x: rect.x, y: rect.y, width: rect.width, height: rect.height }]
      })))
      await page.screenshot({ path: join(out, dialogFile), fullPage: true })
      records.push({ name: 'producto-alta', file: dialogFile, title: await page.locator('#head h1').textContent(), geometry: dialogGeometry })
    }
    if (name === 'organizar-conductores') {
      await page.locator('#head .primary').click()
      await page.locator('#modal[open]').waitFor()
      await page.evaluate(() => document.fonts.ready)
      const dialogFile = 'conductor-alta.png'
      const dialogGeometry = await page.evaluate(() => Object.fromEntries(['.side', '#head', '#directory', '#modal'].map(selector => {
        const rect = document.querySelector(selector).getBoundingClientRect()
        return [selector, { x: rect.x, y: rect.y, width: rect.width, height: rect.height }]
      })))
      await page.screenshot({ path: join(out, dialogFile), fullPage: true })
      records.push({ name: 'conductor-alta', file: dialogFile, title: await page.locator('#head h1').textContent(), geometry: dialogGeometry })
    }
  }
  writeFileSync(join(out, 'manifest.json'), JSON.stringify({ origin, records }, null, 2) + '\n')
  console.log(`${records.length} pantallas Rails capturadas en ${out}`)
} finally {
  await browser.close()
}
