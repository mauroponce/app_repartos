import { chromium } from 'playwright-core';
import { mkdir } from 'node:fs/promises';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';

const root = path.dirname(fileURLToPath(import.meta.url));
const output = path.join(root, 'agua-soda', 'imagenes');
const base = process.env.DEMO_URL || 'http://localhost:3101';
const date = process.env.DEMO_DATE || new Intl.DateTimeFormat('en-CA', {
  timeZone: 'America/Argentina/Buenos_Aires', year: 'numeric', month: '2-digit', day: '2-digit'
}).format(new Date());
const { DEMO_ADMIN_EMAIL: adminEmail, DEMO_ADMIN_PASSWORD: adminPassword, DEMO_DRIVER_PASSWORD: driverPassword } = process.env;
if (!adminEmail || !adminPassword || !driverPassword) {
  throw new Error('Definí las credenciales de la demo aislada en variables de entorno.');
}

await mkdir(output, { recursive: true });
const browser = await chromium.launch({ headless: true, executablePath: process.env.CHROMIUM_PATH || '/usr/bin/google-chrome', args: ['--no-sandbox'] });
async function login(page, email, password) {
  await page.goto(`${base}/ingresar`);
  await page.getByLabel('Correo electrónico').fill(email);
  await page.getByLabel('Contraseña').fill(password);
  await Promise.all([page.waitForURL(url => !url.pathname.includes('ingresar')), page.getByRole('button', { name: 'Ingresar' }).click()]);
}

try {
  const admin = await browser.newContext({ viewport: { width: 1280, height: 900 }, deviceScaleFactor: 1.5, locale: 'es-AR', colorScheme: 'light' });
  const page = await admin.newPage();
  await login(page, adminEmail, adminPassword);
  await page.goto(`${base}/admin/repartos?date=${date}`);
  await page.getByRole('heading', { name: 'Repartos', exact: true }).waitFor();
  await page.locator('.rh-control-route').filter({ hasText: 'Martín' }).waitFor();
  await page.locator('.rh-repartos-table').getByRole('columnheader', { name: 'Cobrado' }).waitFor();
  await page.screenshot({ path: path.join(output, 'admin-repartos.png'), clip: { x: 320, y: 230, width: 960, height: 580 }, animations: 'disabled' });
  console.log('admin-repartos.png');
  if (process.env.DEMO_REPORT_HTML) {
    const report = await admin.newPage();
    await report.setViewportSize({ width: 650, height: 420 });
    await report.goto(pathToFileURL(process.env.DEMO_REPORT_HTML).href);
    await report.screenshot({ path: path.join(output, 'informe-email.png'), clip: { x: 0, y: 0, width: 650, height: 340 }, animations: 'disabled' });
    console.log('informe-email.png');
    await report.close();
  }
  await admin.close();

  const driver = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, locale: 'es-AR', colorScheme: 'light' });
  const mobile = await driver.newPage();
  await login(mobile, 'chofer1@demo.rutahoy.test', driverPassword);
  await mobile.goto(`${base}/repartidor/hoy?date=${date}`);
  await mobile.locator('.driver-stop').first().waitFor({ timeout: 30000 });
  await mobile.screenshot({ path: path.join(output, 'repartidor-mobile.png'), animations: 'disabled' });
  console.log('repartidor-mobile.png');
  await driver.close();
} finally {
  await browser.close();
}
