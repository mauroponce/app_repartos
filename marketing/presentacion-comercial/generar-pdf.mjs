import { chromium } from 'playwright-core';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';

const root = path.dirname(fileURLToPath(import.meta.url));
const browser = await chromium.launch({ headless: true, executablePath: process.env.CHROMIUM_PATH || '/usr/bin/google-chrome', args: ['--no-sandbox'] });
try {
  const page = await browser.newPage({ viewport: { width: 794, height: 1123 }, deviceScaleFactor: 1 });
  await page.goto(pathToFileURL(path.join(root, 'index.html')).href, { waitUntil: 'load' });
  await page.evaluate(() => document.fonts.ready);
  const issues = await page.evaluate(() => {
    const pages = [...document.querySelectorAll('.page')];
    const missingImages = [...document.images].filter(image => !image.complete || image.naturalWidth === 0).map(image => image.getAttribute('src'));
    return { count: pages.length, missingImages };
  });
  if (issues.count !== 6 || issues.missingImages.length) throw new Error(`Documento incompleto: ${JSON.stringify(issues)}`);
  await page.pdf({ path: path.join(root, 'RutaHoy_Presentacion_Comercial.pdf'), preferCSSPageSize: true, printBackground: true, displayHeaderFooter: false, tagged: true });
  console.log('RutaHoy_Presentacion_Comercial.pdf generado (6 páginas).');
} finally {
  await browser.close();
}
