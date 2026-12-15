// Confirma que las comprobaciones visuales y funcionales detectan cuatro fallas
// deliberadas. Las perturbaciones viven solo en el DOM de este navegador.
import { chromium } from '@playwright/test'
import { createServer } from 'node:http'
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { resolve, join } from 'node:path'

const reference = readFileSync(resolve('test/reference/RutaHoy-Flota-y-Rutas-v2.html'))
const hash = createHash('sha256').update(reference).digest('hex')
if (hash !== '94d1fd543b97fe26073d66b3326be3dbe0f777cff94c7ca921a3a9c1c97448c2') throw Error('Falta el HTML v2 aprobado.')
const origin = process.env.V2_RAILS_URL || 'http://127.0.0.1:3010'
const output = resolve(process.argv[2] || 'tmp/v2-parity-negative')
mkdirSync(output, { recursive: true })
const server = createServer((_request, response) => { response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' }); response.end(reference) })
await new Promise(done => server.listen(0, '127.0.0.1', done))
const browser = await chromium.launch()
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires' })
await context.route('https://tile.openstreetmap.org/**', route => route.abort())
const source = await context.newPage(), rails = await context.newPage()
const records = []
const readPadding = page => page.locator('#leftArea .chooseHead').evaluate(node => getComputedStyle(node).paddingLeft)
const readOptions = (page, selector) => page.locator(selector).evaluate(node => [...node.options].map(option => option.textContent.trim()))
const checked = page => page.locator('#leftArea .pickRows input[type="checkbox"]:checked').count()
const marker = '#world .leaflet-marker-icon.leaflet-interactive'

async function samePadding() {
  const expected = await readPadding(source), actual = await readPadding(rails)
  if (expected !== actual) throw Error(`padding distinto: ${expected} / ${actual}`)
}
async function sameSelect() {
  const expected = await readOptions(source, '#driver'), actual = await readOptions(rails, '#planning-driver')
  if (JSON.stringify(expected) !== JSON.stringify(actual)) throw Error(`select distinto: ${JSON.stringify(expected)} / ${JSON.stringify(actual)}`)
}
async function respondsToMarker(page) {
  const before = await checked(page)
  await page.locator(marker).first().click()
  const after = await checked(page)
  if (after !== before + 1) throw Error(`marcador sin respuesta: selección ${before} → ${after}`)
}
async function modalPresent(page) {
  if (await page.locator('#modal[open]').count() !== 1) throw Error('modal ausente')
}
async function expectedFailure(name, fn, pattern) {
  try { await fn() } catch (error) {
    if (!pattern.test(error.message)) throw error
    records.push({ name, detected: error.message })
    return
  }
  throw Error(`${name}: la perturbación no fue detectada`)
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
  await rails.goto(`${origin}/admin/planificar-rutas?date=2026-12-14`)
  await source.locator(marker).first().waitFor()
  await rails.locator(marker).first().waitFor()

  await samePadding()
  await rails.locator('#leftArea .chooseHead').evaluate(node => { node.style.paddingLeft = `${parseFloat(getComputedStyle(node).paddingLeft) + 4}px` })
  await expectedFailure('padding +4 px', samePadding, /padding distinto/)
  await rails.locator('#leftArea .chooseHead').evaluate(node => { node.style.paddingLeft = '' })
  await samePadding()

  await sameSelect()
  await rails.locator('#planning-driver option').nth(1).evaluate(node => { node.textContent = 'Conductor distinto' })
  await expectedFailure('select distinto', sameSelect, /select distinto/)
  await rails.reload()
  await sameSelect()

  await respondsToMarker(source)
  await respondsToMarker(rails)
  await source.locator(marker).first().click()
  await rails.locator(marker).first().click()
  await rails.locator(marker).first().evaluate(node => node.addEventListener('click', event => event.stopImmediatePropagation(), true))
  await expectedFailure('marcador sin respuesta', () => respondsToMarker(rails), /marcador sin respuesta/)
  await rails.reload()
  await respondsToMarker(rails)

  await source.locator('#nav [data-a="vehicles"]').click()
  await rails.goto(`${origin}/admin/vehiculos`)
  await source.locator('#head [data-a="vehicle"]').click()
  await rails.locator('#head .primary').click()
  await rails.locator('#modal[open]').waitFor()
  await modalPresent(source)
  await modalPresent(rails)
  await rails.locator('#modal').evaluate(node => node.removeAttribute('open'))
  await expectedFailure('modal ausente', () => modalPresent(rails), /modal ausente/)
  await rails.goto(`${origin}/admin/vehiculos`)
  await rails.locator('#head .primary').click()
  await rails.locator('#modal[open]').waitFor()
  await modalPresent(rails)

  writeFileSync(join(output, 'summary.json'), JSON.stringify({ referenceSha256: hash, records, restored: true }, null, 2) + '\n')
  console.log(`${records.length} perturbaciones detectadas por su motivo y retiradas; controles base nuevamente verdes.`)
} finally {
  await browser.close()
  await new Promise(done => server.close(done))
}
