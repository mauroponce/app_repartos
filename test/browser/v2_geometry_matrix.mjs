// Mide las dos superficies operativas en los doce tamaños exigidos por v2.
// V2_RAILS_URL=http://127.0.0.1:3010 node test/browser/v2_geometry_matrix.mjs
import { chromium } from '@playwright/test'
import { createServer } from 'node:http'
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { resolve, join } from 'node:path'

const reference = readFileSync(resolve('test/reference/RutaHoy-Flota-y-Rutas-v2.html'))
const sha = createHash('sha256').update(reference).digest('hex')
if (sha !== '94d1fd543b97fe26073d66b3326be3dbe0f777cff94c7ca921a3a9c1c97448c2') throw new Error('Falta el HTML v2 aprobado.')
const origin = process.env.V2_RAILS_URL || 'http://127.0.0.1:3010'
const output = resolve(process.argv[2] || 'tmp/v2-geometry-matrix')
mkdirSync(output, { recursive: true })
const sizes = [[1691, 929], [1440, 900], [1366, 768], [1280, 650], [1201, 800], [1200, 800],
  [1024, 768], [820, 768], [761, 800], [760, 800], [390, 844], [360, 740]]
const server = createServer((_request, response) => { response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' }); response.end(reference) })
await new Promise(done => server.listen(0, '127.0.0.1', done))
const browser = await chromium.launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires' })
await context.route('https://tile.openstreetmap.org/**', route => route.abort())
const source = await context.newPage(), rails = await context.newPage()
const rows = []
const readGeometry = page => page.evaluate(() => Object.fromEntries(['#app', '#head', '#stage', '#leftArea', '.geo', '#world', '.side'].map(selector => {
  const node = document.querySelector(selector)
  if (!node) return [selector, null]
  const rect = node.getBoundingClientRect()
  return [selector, { x: rect.x, y: rect.y, width: rect.width, height: rect.height, display: getComputedStyle(node).display }]
})))
try {
  await source.goto(`http://127.0.0.1:${server.address().port}/`)
  await rails.goto(`${origin}/session/new`)
  await rails.locator('input[name="email_address"]').fill(process.env.V2_ADMIN_EMAIL || 'v2.admin@repartos.test')
  await rails.locator('input[name="password"]').fill(process.env.V2_ADMIN_PASSWORD || 'Repartos-demo-2026')
  await rails.getByRole('button', { name: /ingresar|entrar|iniciar sesión/i }).click()
  await rails.waitForURL(url => !url.pathname.includes('/session'))
  for (const section of ['plan', 'follow']) {
    await source.setViewportSize({ width: 1440, height: 900 })
    await rails.setViewportSize({ width: 1440, height: 900 })
    await source.getByRole('button', { name: section === 'plan' ? 'Organizar' : 'Seguir', exact: true }).click()
    await source.locator(`#nav [data-a="${section}"]`).click()
    const route = section === 'plan' ? '/admin/planificar-rutas' : '/admin/operaciones'
    const response = await rails.goto(`${origin}${route}?date=2026-12-14`)
    if (!response?.ok()) throw new Error(`${route}: HTTP ${response?.status()}`)
    for (const [width, height] of sizes) {
      const viewport = { width, height }
      await source.setViewportSize(viewport)
      await rails.setViewportSize(viewport)
      await source.waitForTimeout(80)
      await rails.waitForTimeout(80)
      const original = await readGeometry(source), actual = await readGeometry(rails)
      const delta = Object.fromEntries(Object.keys(original).map(selector => [selector, original[selector] && actual[selector]
        ? Object.fromEntries(['x', 'y', 'width', 'height'].map(key => [key, Math.round((actual[selector][key] - original[selector][key]) * 100) / 100]))
        : { original: !!original[selector], actual: !!actual[selector] }]))
      rows.push({ section, viewport, original, actual, delta })
    }
  }
  writeFileSync(join(output, 'matrix.json'), JSON.stringify({ referenceSha256: sha, rows }, null, 2) + '\n')
  const nonzero = rows.filter(row => Object.values(row.delta).some(box => Object.values(box).some(value => typeof value === 'number' && Math.abs(value) > 0.25)))
  console.log(`${rows.length} tamaños medidos; ${nonzero.length} con geometría distinta. ${join(output, 'matrix.json')}`)
  if (nonzero.length) { console.log(nonzero.map(row => `${row.section} ${row.viewport.width}×${row.viewport.height}: ${JSON.stringify(row.delta)}`).join('\n')); process.exitCode = 1 }
} finally {
  await browser.close()
  await new Promise(done => server.close(done))
}
