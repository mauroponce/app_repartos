import { test, expect } from './playwright_test.js'
import { fixture, login } from './planning_test_helpers.js'

test.use({ locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires' })

test('una omisión vieja no cancela la visita que otra sesión acaba de publicar', async ({ page, browser }) => {
  test.setTimeout(180000)
  const data = fixture('weekly_omit_concurrent')
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, data.email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&run_id=${data.run_id}`)
    await expect(page.locator('.planning-stop')).toHaveCount(1)
    await page.locator('.daily-planning').evaluate(element => {
      const controller = window.Stimulus.getControllerForElementAndIdentifier(element, 'daily-planning')
      clearInterval(controller.poll)
      clearTimeout(controller.refreshTimer)
      controller.scheduleRefresh = () => {}
    })
    const otherContext = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires' })
    try {
      const other = await otherContext.newPage()
      await login(other, data.email, data.password)
      await other.goto(`/admin/planificar-rutas?date=${data.date}&run_id=${data.run_id}`)
      await other.locator('[data-daily-planning-target="primary"]').click()
      await expect(other.locator('.planning-review')).toBeVisible()
      await other.getByRole('button', { name: 'Publicar ruta', exact: true }).click()
      await other.getByRole('button', { name: 'Confirmar publicación' }).click()
      await expect(other.locator('.planning-published')).toBeVisible({ timeout: 30000 })
      await page.locator('[data-action="daily-planning#openStopMenu"]').click()
      await page.locator(`[data-v2-stop-action="skip"][data-id="${data.weekly_id}"]`).click()
      await expect(page.locator('[data-daily-planning-target="actionError"]')).toContainText('Esta parada cambió. Revisá la ruta antes de omitirla')
      const persisted = fixture('weekly_omit_inspect', data.company_id)
      expect(persisted.weekly_status).toBe('pending')
      expect(persisted.weekly_run_id).toBe(data.run_id)
      expect(persisted.punctual_status).toBe('pending')
      expect(persisted.punctual_run_id).toBe(data.run_id)
      expect(persisted.run_status).toBe('assigned')
      expect(persisted.exceptions).toBe(0)
    } finally { await otherContext.close() }
  } finally { fixture('cleanup', data.company_id) }
})

test('una obligación inicialmente libre no se omite si otra sesión la asignó', async ({ page, browser }) => {
  test.setTimeout(180000)
  const data = fixture('weekly_omit_free')
  try {
    await page.setViewportSize({ width: 1440, height: 900 })
    await login(page, data.email, data.password)
    await page.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
    await expect(page.locator('.planning-stop')).toHaveCount(1)
    await page.locator('.daily-planning').evaluate(element => {
      const controller = window.Stimulus.getControllerForElementAndIdentifier(element, 'daily-planning')
      clearInterval(controller.poll)
      clearTimeout(controller.refreshTimer)
      controller.scheduleRefresh = () => {}
    })
    const otherContext = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: 'es-AR', timezoneId: 'America/Argentina/Buenos_Aires' })
    try {
      const other = await otherContext.newPage()
      await login(other, data.email, data.password)
      await other.goto(`/admin/planificar-rutas?date=${data.date}&new=1`)
      await expect(other.locator('.planning-stop')).toHaveCount(1)
      await other.locator('#planning-driver').selectOption({ label: 'Camila · Franco' })
      await other.getByRole('button', { name: 'Guardar borrador', exact: true }).click()
      await expect(other.locator('.planning-notice')).toContainText('Borrador guardado')
      await page.locator('[data-action="daily-planning#openStopMenu"]').click()
      await page.locator(`[data-v2-stop-action="skip"][data-id="${data.weekly_id}"]`).click()
      await expect(page.locator('[data-daily-planning-target="actionError"]')).toContainText('Esta parada cambió. Revisá la ruta antes de omitirla')
      const persisted = fixture('weekly_omit_free_inspect', data.company_id)
      expect(persisted.order_status).toBe('pending')
      expect(persisted.run_id).not.toBeNull()
      expect(persisted.run_status).toBe('draft')
      expect(persisted.exceptions).toBe(0)
    } finally { await otherContext.close() }
  } finally { fixture('cleanup', data.company_id) }
})
