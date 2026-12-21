import { chromium } from 'playwright-core';
import { mkdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = path.dirname(fileURLToPath(import.meta.url));
const output = path.join(root, 'capturas');
const base = process.env.DEMO_URL || 'http://localhost:3101';
const date = process.env.DEMO_DATE || new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Argentina/Buenos_Aires', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
const adminEmail = process.env.DEMO_ADMIN_EMAIL;
const adminPassword = process.env.DEMO_ADMIN_PASSWORD;
const driverEmail = process.env.DEMO_DRIVER_EMAIL || 'chofer2@demo.rutahoy.test';
const driverPassword = process.env.DEMO_DRIVER_PASSWORD;

if (!adminEmail || !adminPassword || !driverPassword) {
  throw new Error('Definí DEMO_ADMIN_EMAIL, DEMO_ADMIN_PASSWORD y DEMO_DRIVER_PASSWORD del entorno aislado.');
}

await mkdir(output, { recursive: true });
const browser = await chromium.launch({ headless: true, executablePath: process.env.CHROMIUM_PATH || '/usr/bin/google-chrome', args: ['--no-sandbox'] });

async function login(page, email, password) {
  await page.goto(`${base}/ingresar`);
  await page.getByLabel('Correo electrónico').fill(email);
  await page.getByLabel('Contraseña').fill(password);
  await Promise.all([page.waitForURL(url => !url.pathname.includes('ingresar')), page.getByRole('button', { name: 'Ingresar' }).click()]);
}

async function shot(page, name) {
  await page.screenshot({ path: path.join(output, `${name}.jpg`), type: 'jpeg', quality: 86, animations: 'disabled' });
  console.log(`${name}.jpg`);
}

try {
  const admin = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1.5, locale: 'es-AR', colorScheme: 'light' });
  const page = await admin.newPage();
  await login(page, adminEmail, adminPassword);
  await page.goto(`${base}/admin/planificar?date=${date}&tab=all`);
  await page.getByRole('heading', { name: 'Planificar rutas' }).waitFor();
  await page.waitForFunction(() => document.querySelectorAll('.rh-pin').length >= 150, null, { timeout: 30000 });
  await page.waitForTimeout(1200);
  await shot(page, 'planificacion');
  await page.goto(`${base}/admin/seguimiento?date=${date}&view=table`);
  await page.getByRole('heading', { name: 'Seguimiento en vivo' }).waitFor();
  await shot(page, 'seguimiento');
  await page.goto(`${base}/admin/historial`);
  await page.getByRole('heading', { name: /Historial/ }).first().waitFor();
  await shot(page, 'historial');
  await page.getByRole('link', { name: 'Ver detalle' }).first().click();
  await page.waitForTimeout(1200);
  await shot(page, 'rendicion');
  await admin.close();

  const driver = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, locale: 'es-AR', colorScheme: 'light' });
  const mobile = await driver.newPage();
  await login(mobile, driverEmail, driverPassword);
  await mobile.goto(`${base}/repartidor/hoy?date=${date}`);
  await mobile.getByText('Martín').first().waitFor();
  await mobile.waitForTimeout(1500);
  await shot(mobile, 'repartidor');
  const closeButton = mobile.getByRole('button', { name: 'Cerrar parada' }).first();
  if (await closeButton.count()) {
    await closeButton.click();
    if (await mobile.locator('dialog[open]').count()) {
      await mobile.locator('[data-driver-pwa-target="paymentMethod"]').selectOption('cash');
      await shot(mobile, 'cierre');
    }
  }
  await driver.close();
} finally {
  await browser.close();
}
