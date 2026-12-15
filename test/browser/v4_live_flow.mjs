import { chromium } from '@playwright/test'
import { mkdirSync, writeFileSync } from 'node:fs'
import { resolve, join } from 'node:path'

const base = process.env.V4_URL || 'http://127.0.0.1:3006'
const out = resolve(process.argv[2] || 'tmp/v4_flow')
mkdirSync(out, { recursive: true })
const browser = await chromium.launch()
const errors = []
const signIn = async (context, email) => {
  const page = await context.newPage()
  page.on('pageerror', error => errors.push(`${email}: ${error.message}`))
  await page.goto(`${base}/session/new`)
  await page.locator('[name=email_address]').fill(email)
  await page.locator('[name=password]').fill('Repartos-demo-2026')
  await page.getByRole('button', { name: /ingresar|entrar|iniciar sesión/i }).click()
  await page.waitForURL(url => !url.pathname.includes('/session'), { timeout: 10000 })
  return page
}
try {
  const adminContext = await browser.newContext({ viewport: { width: 1440, height: 900 }, timezoneId: 'America/Argentina/Buenos_Aires' })
  const driverContext = await browser.newContext({ viewport: { width: 390, height: 844 }, timezoneId: 'America/Argentina/Buenos_Aires' })
  const admin = await signIn(adminContext, 'v2.admin@repartos.test')
  const driver = await signIn(driverContext, 'v2.driver.0@example.test')
  await admin.goto(`${base}/admin/incidencias`)
  let message = 'El reporte parcial ya estaba sincronizado en esta cuenta de prueba.'
  if (!await admin.locator('.ixReport', { hasText: 'Producto dañado' }).count()) {
    await driver.goto(`${base}/repartidor`)
    await driver.locator('.v4-actions [data-outcome=partial]').click()
    const report = driver.locator('.v4-report-open .v4-report-form')
    await report.locator('[name=cause_id]').selectOption({ label: 'Producto dañado' })
    await report.locator('[data-v4-item-id]').first().fill('2')
    await report.locator('[data-v4-item-id]').last().fill('3')
    await report.locator('[name=description]').fill('Envase abierto')
    await driver.screenshot({ path: join(out, 'driver-partial-filled.png') })
    await report.getByRole('button', { name: 'Guardar incidencia' }).click()
    await report.locator('[data-workflow-message]').waitFor({ state: 'visible' })
    message = await report.locator('[data-workflow-message]').textContent()
  }
  for (let i = 0; i < 15 && !await admin.locator('.ixReport', { hasText: 'Producto dañado' }).count(); i++) {
    await admin.waitForTimeout(1000)
    await admin.reload()
  }
  await admin.locator('.ixReport', { hasText: 'Producto dañado' }).waitFor({ timeout: 3000 })
  await admin.screenshot({ path: join(out, 'admin-received.png') })
  await admin.locator('.ixReport', { hasText: 'Producto dañado' }).first().click()
  await admin.locator('#modal[open]').waitFor()
  await admin.screenshot({ path: join(out, 'admin-detail.png') })
  if (await admin.locator('#modal').getByRole('button', { name: 'Tomar caso' }).count()) await admin.locator('#modal').getByRole('button', { name: 'Tomar caso' }).click()
  await admin.locator('#modal[open] .ixMeta', { hasText: 'En gestión' }).waitFor({ timeout: 10000 })
  await admin.screenshot({ path: join(out, 'admin-taken.png') })
  await admin.locator('#modal').getByRole('button', { name: 'Reintentar hoy' }).click()
  await admin.locator('#modal .ixRetryForm:not([hidden])').waitFor()
  await admin.locator('#modal [name="retry[departure]"]').fill('12:00')
  await admin.screenshot({ path: join(out, 'admin-retry-ready.png') })
  await admin.locator('#modal .ixRetryForm').getByRole('button', { name: 'Publicar reintento' }).click()
  await admin.locator('#modal[open]', { hasText: 'Ver reintento' }).waitFor({ timeout: 10000 })
  await admin.screenshot({ path: join(out, 'admin-retry-published.png') })
  writeFileSync(join(out, 'result.json'), JSON.stringify({ message, errors }, null, 2))
} finally { await browser.close() }
if (errors.length) { console.error(errors); process.exitCode = 1 }
