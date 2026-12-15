import { chromium } from '@playwright/test'
import { mkdirSync, writeFileSync } from 'node:fs'
import { resolve, join } from 'node:path'

const base = process.env.V4_URL || 'http://127.0.0.1:3006'
const out = resolve(process.argv[2] || 'tmp/v4_browser')
mkdirSync(out, { recursive: true })
const browser = await chromium.launch()
const failures = []
const login = async (context, email) => {
  const page = await context.newPage()
  page.on('pageerror', error => failures.push(`${email}: ${error.message}`))
  await page.goto(`${base}/session/new`)
  await page.locator('input[name=email_address]').fill(email)
  await page.locator('input[name=password]').fill('Repartos-demo-2026')
  await page.getByRole('button', { name: /ingresar|entrar|iniciar sesión/i }).click()
  await page.waitForURL(url => !url.pathname.includes('/session'), { timeout: 10000 })
  await page.evaluate(() => window.RutaHoyTheme?.set('light'))
  return page
}
const data = []
try {
  const admin = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires', deviceScaleFactor: 1 })
  const driver = await browser.newContext({ viewport: { width: 390, height: 844 }, locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires', deviceScaleFactor: 1 })
  const a = await login(admin, 'v2.admin@repartos.test')
  const d = await login(driver, 'v2.driver.0@example.test')
  a.on('dialog', dialog => dialog.accept())
  for (const [page, name, widths, path] of [[a, 'admin', [[1440, 900], [1280, 800], [820, 768], [390, 844]], '/admin/incidencias'], [d, 'conductor', [[390, 844], [360, 740], [820, 768]], '/repartidor']]) {
    for (const [width, height] of widths) {
      await page.setViewportSize({ width, height })
      const response = await page.goto(`${base}${path}`, { waitUntil: 'domcontentloaded' })
      await page.evaluate(() => document.fonts.ready)
      await page.waitForTimeout(450)
      const file = `${name}-${width}x${height}.png`
      await page.screenshot({ path: join(out, file), fullPage: false })
      data.push({ file, status: response?.status(), title: await page.title(),
        geometry: await page.evaluate(() => Object.fromEntries((document.body.dataset.appSurface === 'driver' ? ['.v4-head', '.v4-hero', '.v4-next', '.v4-actions', '.bottom-nav'] : ['.side', '#head', '#directory', '.ixWrap', '.ixTabs', '.ixPane', '.ixFilters', '.ixRow.ixCols', '.ixReport']).map(selector => {
          const node = document.querySelector(selector), r = node?.getBoundingClientRect()
          return [selector, r ? { x: r.x, y: r.y, width: r.width, height: r.height } : null]
        }))) })
    }
  }
  await a.setViewportSize({ width: 1440, height: 900 })
  await a.goto(`${base}/admin/causas`)
  await a.screenshot({ path: join(out, 'admin-causes.png') })
  await a.goto(`${base}/admin/incidencias`)
  await a.getByRole('button', { name: 'Reportar', exact: true }).click()
  await a.locator('#modal[open]').waitFor()
  await a.screenshot({ path: join(out, 'admin-report-step1.png') })
  data.push({ file: 'admin-report-step1.png', geometry: await a.locator('#modal').evaluate(node => { const r = node.getBoundingClientRect(); return { modal: { x: r.x, y: r.y, width: r.width, height: r.height } } }) })
  const visits = a.locator('#modal [name="report[visit_id]"] option')
  const options = await visits.allTextContents()
  const stop = options.find(value => value.includes('Kiosco Central')) || options[1]
  if (stop) {
    await a.locator('#modal [name="report[visit_id]"]').selectOption({ label: stop })
    await a.locator('#modal').getByRole('button', { name: 'Continuar' }).click()
    await a.screenshot({ path: join(out, 'admin-report-step2.png') })
  }
  await a.locator('#modal').getByRole('button', { name: 'Cancelar' }).click()
  await a.goto(`${base}/admin/incidencias?q=__v4_sin_coincidencia__`)
  await a.screenshot({ path: join(out, 'admin-empty.png') })
  await a.goto(`${base}/admin/incidencias`)
  await a.getByRole('button', { name: 'Contraer menú' }).click()
  await a.screenshot({ path: join(out, 'admin-compact.png') })
  await a.getByRole('button', { name: 'Expandir menú' }).click()
  await a.evaluate(() => window.RutaHoyTheme?.set('dark'))
  await a.waitForTimeout(300)
  await a.screenshot({ path: join(out, 'admin-dark.png') })
  await a.evaluate(() => window.RutaHoyTheme?.set('light'))
  await d.setViewportSize({ width: 390, height: 844 })
  await d.goto(`${base}/repartidor`)
  await d.evaluate(() => window.RutaHoyTheme?.set('dark'))
  await d.waitForTimeout(300)
  await d.screenshot({ path: join(out, 'conductor-dark.png') })
  await d.evaluate(() => window.RutaHoyTheme?.set('light'))
  const report = d.locator('.v4-actions [data-outcome=partial]')
  if (await report.count()) {
    await d.setViewportSize({ width: 390, height: 844 })
    await d.goto(`${base}/repartidor`)
    await report.click()
    await d.screenshot({ path: join(out, 'conductor-partial.png') })
  }
} finally { await browser.close() }
writeFileSync(join(out, 'results.json'), JSON.stringify({ data, failures }, null, 2))
if (failures.length) { console.error(failures); process.exitCode = 1 }
