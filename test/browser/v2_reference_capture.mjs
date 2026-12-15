// Captura la referencia aprobada en un origen HTTP separado de Rails.
// node test/browser/v2_reference_capture.mjs [directorio de salida]
import { createServer } from 'node:http'
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { resolve, join } from 'node:path'
import { chromium } from '@playwright/test'

const source = resolve('test/reference/RutaHoy-Flota-y-Rutas-v2.html')
const bytes = readFileSync(source)
const sha = createHash('sha256').update(bytes).digest('hex')
if (sha !== '94d1fd543b97fe26073d66b3326be3dbe0f777cff94c7ca921a3a9c1c97448c2') {
  throw new Error('Falta la referencia v2 exacta; no se puede capturar ni comparar.')
}

const out = resolve(process.argv[2] || 'tmp/v2-reference')
mkdirSync(out, { recursive: true })
const server = createServer((_req, res) => {
  res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' })
  res.end(bytes)
})
await new Promise(resolveServer => server.listen(0, '127.0.0.1', resolveServer))
const url = `http://127.0.0.1:${server.address().port}/`
const browser = await chromium.launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires', deviceScaleFactor: 1 })
const page = await context.newPage()
const records = []
const tileDir = join(out, 'tiles')
const tileResponses = []
page.on('response', response => {
  const path = new URL(response.url()).pathname
  if (!response.url().startsWith('https://tile.openstreetmap.org/') || !/^\/\d+\/\d+\/\d+\.png$/.test(path)) return
  tileResponses.push((async () => {
    if (!response.ok()) throw new Error(`Tesela OSM ${path}: HTTP ${response.status()}`)
    const file = join(tileDir, ...path.slice(1).split('/'))
    mkdirSync(resolve(file, '..'), { recursive: true })
    writeFileSync(file, await response.body())
  })())
})

async function capture(name, selector = null) {
  await page.evaluate(() => document.fonts.ready)
  if (['organizar-planificar', 'seguir-seguimiento'].includes(name)) {
    await page.waitForFunction(() => [...document.querySelectorAll('#world .leaflet-tile')].length > 0 &&
      [...document.querySelectorAll('#world .leaflet-tile')].every(tile => tile.complete && tile.naturalWidth > 0), undefined, { timeout: 15000 })
    await Promise.all(tileResponses)
  }
  await page.waitForTimeout(250)
  const dimensions = await page.evaluate(() => {
    const box = selector => {
      const node = document.querySelector(selector)
      if (!node) return null
      const r = node.getBoundingClientRect(), s = getComputedStyle(node)
      return { x: r.x, y: r.y, width: r.width, height: r.height,
        display: s.display, overflow: s.overflow, background: s.backgroundColor,
        fontFamily: s.fontFamily, fontSize: s.fontSize }
    }
    return Object.fromEntries(['.side', '#head', '#directory', '#leftArea', '#world', '#modal'].map(selector => [selector, box(selector)]))
  })
  const file = `${name}.png`
  if (selector) await page.locator(selector).screenshot({ path: join(out, file) })
  else await page.screenshot({ path: join(out, file), fullPage: true })
  records.push({ name, file, title: await page.locator('#head h1').textContent(), dimensions })
}

try {
  await page.goto(url, { waitUntil: 'domcontentloaded' })
  await capture('organizar-vehiculos')
  await page.locator('#head [data-a="vehicle"]').click()
  await page.locator('#modal[open]').waitFor()
  await capture('vehiculo-alta')
  await page.locator('#modal [data-a="close"]').first().click()
  for (const [module, pages] of [
    ['Organizar', [['assign', 'organizar-asignaciones'], ['people', 'organizar-conductores'], ['weekly', 'organizar-rutas-semanales'], ['plan', 'organizar-planificar']]],
    ['Programar', [['clients', 'programar-clientes'], ['agenda', 'programar-entregas'], ['products', 'programar-productos']]],
    ['Seguir', [['follow', 'seguir-seguimiento'], ['sheets', 'seguir-hojas']]],
    ['Analizar', [['report', 'analizar-resumen'], ['usage', 'analizar-flota']]]
  ]) {
    await page.getByRole('button', { name: module, exact: true }).click()
    for (const [action, name] of pages) {
      await page.locator(`#nav [data-a="${action}"]`).click()
      await capture(name)
      if (action === 'plan') {
        await page.locator('#driver').selectOption('d0')
        const sprinter = await page.locator('#vSelect option').evaluateAll(options => options.find(option => option.textContent.includes('Sprinter')).value)
        await page.locator('#vSelect').selectOption(sprinter)
        await page.locator('[data-a="selectAll"]').click()
        await page.locator('[data-a="seeRoute"]').click()
        await capture('planificar-armada')
        await page.locator('.cardStop [data-a^="stop:"]').first().click()
        await capture('planificar-menu-parada', '#modal')
        await page.locator('#modal [data-a^="quantity:"]').first().click()
        await capture('planificar-paquetes', '#modal')
        await page.locator('#modal [data-a="close"]').first().click()
      }
      if (action === 'people') {
        await page.locator('#head [data-a="driver"]').click()
        await page.locator('#modal[open]').waitFor()
        await capture('conductor-alta')
        await page.locator('#modal [data-a="close"]').first().click()
      }
      if (action === 'products') {
        await page.locator('#head [data-a="product"]').click()
        await page.locator('#modal[open]').waitFor()
        await capture('producto-alta')
        await page.locator('#modal [data-a="close"]').first().click()
      }
      if (action === 'clients') {
        await page.locator('#dirList [data-a^="order:"]').first().click()
        await page.locator('#modal[open]').waitFor()
        await capture('pedido-alta')
        await page.locator('#modal [data-a="close"]').first().click()
        await page.locator('#head [data-a="client"]').click()
        await page.locator('#modal[open]').waitFor()
        await capture('cliente-alta')
        await page.locator('#modal [data-a="close"]').first().click()
      }
    }
  }
  await page.locator('#sidefoot [data-a="settings"]').click()
  await capture('configuracion')
  writeFileSync(join(out, 'manifest.json'), JSON.stringify({ referenceSha256: sha, origin: url, records }, null, 2) + '\n')
  const items = records.map(r => `<article><h2>${r.title}</h2><a href="${r.file}"><img src="${r.file}" alt="${r.name}"></a><p>${r.name}</p></article>`).join('\n')
  writeFileSync(join(out, 'index.html'), `<!doctype html><html lang="es"><meta charset="utf-8"><title>RutaHoy v2 · referencia</title><style>body{font:16px system-ui;margin:24px;background:#eef2f7;color:#17233b}main{display:grid;grid-template-columns:repeat(auto-fit,minmax(300px,1fr));gap:20px}article{background:white;padding:15px;border-radius:12px}img{width:100%;border:1px solid #ddd}h2{font-size:18px}</style><h1>Referencia v2 aprobada</h1><p>SHA-256: ${sha}</p><main>${items}</main></html>`)
  console.log(`${records.length} secciones capturadas en ${out}/index.html`)
} finally {
  await browser.close()
  await new Promise(resolveServer => server.close(resolveServer))
}
