// Captura Claro/Oscuro de las dos pantallas principales contra el HTML v2.
// Usa las teselas guardadas por v2_reference_capture.mjs.
import { chromium } from '@playwright/test'
import { createServer } from 'node:http'
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { resolve, join } from 'node:path'

const reference = readFileSync(resolve('test/reference/RutaHoy-Flota-y-Rutas-v2.html'))
const sha = createHash('sha256').update(reference).digest('hex')
if (sha !== '94d1fd543b97fe26073d66b3326be3dbe0f777cff94c7ca921a3a9c1c97448c2') throw Error('Falta el HTML v2 aprobado.')
const origin = process.env.V2_RAILS_URL || 'http://127.0.0.1:3010'
const out = resolve(process.argv[2] || 'tmp/v2-dark')
const referenceDir = join(out, 'reference'), railsDir = join(out, 'rails')
mkdirSync(referenceDir, { recursive: true }); mkdirSync(railsDir, { recursive: true })
const tileDir = join(resolve(process.env.V2_REFERENCE_DIR || 'tmp/v2-reference-tiles'), 'tiles')
const server = createServer((_request, response) => { response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' }); response.end(reference) })
await new Promise(done => server.listen(0, '127.0.0.1', done))
const browser = await chromium.launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires', deviceScaleFactor: 1 })
await context.route('https://tile.openstreetmap.org/**', async route => {
  const path = new URL(route.request().url()).pathname
  if (!/^\/\d+\/\d+\/\d+\.png$/.test(path)) throw Error(`Tesela inesperada ${path}`)
  await route.fulfill({ status: 200, contentType: 'image/png', body: readFileSync(join(tileDir, ...path.slice(1).split('/'))) })
})
const source = await context.newPage(), rails = await context.newPage()
const original = [], actual = []
const geometry = page => page.evaluate(() => Object.fromEntries(['.side', '#head', '#directory', '#modal', '#stage', '#leftArea',
  '.routeTop', '.planning-editor-head', '.chooseHead', '.pickRows', '.pickRows>*:first-child', '.actionsBottom', '.planning-editor-footer', '.planning-mobile-map'].map(selector => {
  const node = document.querySelector(selector)
  if (!node) return [selector, null]
  const box = node.getBoundingClientRect()
  return [selector, { x: box.x, y: box.y, width: box.width, height: box.height }]
})))
async function capture(name) {
  for (const [page, dir, records, kind] of [[source, referenceDir, original, 'dimensions'], [rails, railsDir, actual, 'geometry']]) {
    await page.evaluate(() => document.fonts.ready)
    if (await page.locator('#world').isVisible()) {
      await page.waitForFunction(() => [...document.querySelectorAll('#world .leaflet-tile')].length > 0 &&
        [...document.querySelectorAll('#world .leaflet-tile')].every(tile => tile.complete && tile.naturalWidth > 0), undefined, { timeout: 15000 })
    }
    await page.waitForTimeout(300)
    await page.screenshot({ path: join(dir, `${name}.png`), fullPage: true })
    records.push({ name, file: `${name}.png`, [kind]: await geometry(page) })
  }
}
try {
  await source.goto(`http://127.0.0.1:${server.address().port}/`)
  await source.getByRole('button', { name: 'Organizar', exact: true }).click()
  await source.locator('#nav [data-a="plan"]').click()
  await rails.goto(`${origin}/session/new`)
  await rails.locator('input[name="email_address"]').fill(process.env.V2_ADMIN_EMAIL || 'v2.admin@repartos.test')
  await rails.locator('input[name="password"]').fill(process.env.V2_ADMIN_PASSWORD || 'Repartos-demo-2026')
  await rails.getByRole('button', { name: /ingresar|entrar|iniciar sesión/i }).click()
  await rails.waitForURL(url => !url.pathname.includes('/session'))
  await rails.evaluate(() => window.RutaHoyTheme.set('light'))
  await rails.goto(`${origin}/admin/planificar-rutas?date=2026-12-14`)
  await source.locator('#sidefoot [data-a="theme"]').click()
  await rails.locator('#sidefoot [data-v2-action="theme"]').click()
  const colors = await Promise.all([source, rails].map(page => page.locator('.side').evaluate(node => getComputedStyle(node).backgroundColor)))
  if (colors[0] !== colors[1] || colors[0] === 'rgb(255, 255, 255)') throw Error(`Tema oscuro diferente: ${colors.join(' / ')}`)
  await capture('plan-dark-desktop')
  await source.setViewportSize({ width: 390, height: 844 })
  await rails.setViewportSize({ width: 390, height: 844 })
  await capture('plan-dark-mobile')
  await source.setViewportSize({ width: 1440, height: 900 })
  await rails.setViewportSize({ width: 1440, height: 900 })
  await source.getByRole('button', { name: 'Seguir', exact: true }).click()
  await source.locator('#nav [data-a="follow"]').click()
  await rails.goto(`${origin}/admin/operaciones?date=2026-12-14`)
  await capture('follow-dark-desktop')
  await source.setViewportSize({ width: 390, height: 844 })
  await rails.setViewportSize({ width: 390, height: 844 })
  await capture('follow-dark-mobile')
  writeFileSync(join(referenceDir, 'manifest.json'), JSON.stringify({ referenceSha256: sha, records: original }, null, 2) + '\n')
  writeFileSync(join(railsDir, 'manifest.json'), JSON.stringify({ records: actual }, null, 2) + '\n')
  console.log(`4 estados oscuros capturados en ${out}`)
} finally {
  await browser.close()
  await new Promise(done => server.close(done))
}
