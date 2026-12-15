import { chromium } from '@playwright/test'
import { mkdirSync, writeFileSync } from 'node:fs'
import { resolve, join } from 'node:path'

const base = process.env.V4_URL || 'http://127.0.0.1:3006'
const runId = process.env.V4_RETRY_RUN_ID
if (!runId) throw new Error('V4_RETRY_RUN_ID es obligatorio')
const out = resolve(process.argv[2] || 'tmp/v4_retry_completion')
mkdirSync(out, { recursive: true })
const browser = await chromium.launch()
const failures = []
try {
  const context = await browser.newContext({ viewport: { width: 390, height: 844 }, timezoneId: 'America/Argentina/Buenos_Aires' })
  const page = await context.newPage()
  page.on('pageerror', error => failures.push(error.message))
  await page.goto(`${base}/session/new`)
  await page.locator('[name=email_address]').fill('v2.driver.0@example.test')
  await page.locator('[name=password]').fill('Repartos-demo-2026')
  await page.getByRole('button', { name: /ingresar|entrar|iniciar sesión/i }).click()
  await page.waitForURL(url => !url.pathname.includes('/session'))
  await page.goto(`${base}/repartidor?run_id=${runId}`)
  await page.locator('.v4-next').waitFor()
  await page.screenshot({ path: join(out, 'retry-route.png') })
  if (await page.locator('.v4-start').count()) {
    await page.locator('.v4-start').click()
    await page.waitForTimeout(2500)
  }
  await page.locator('.v4-actions .v4-primary').click()
  await page.locator('dialog[id^=visit-][open]').waitFor()
  const dialog = page.locator('dialog[id^=visit-][open]')
  await dialog.locator('[name="visit[items][][delivered_quantity]"]').fill('3')
  await dialog.locator('input[type=checkbox][required]').check()
  await page.screenshot({ path: join(out, 'retry-success-confirmation.png') })
  await dialog.getByRole('button', { name: 'Guardar visita' }).click()
  await page.waitForTimeout(3500)
  writeFileSync(join(out, 'result.json'), JSON.stringify({ failures, url: page.url(), message: await page.locator('[data-repartidor-target=syncStatus]').textContent() }, null, 2))
} finally { await browser.close() }
if (failures.length) { console.error(failures); process.exitCode = 1 }
