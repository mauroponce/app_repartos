import { chromium } from 'playwright-core';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';

const root = path.dirname(fileURLToPath(import.meta.url));
const browser = await chromium.launch({ headless: true, executablePath: process.env.CHROMIUM_PATH || '/usr/bin/google-chrome', args: ['--no-sandbox'] });
try {
  const page = await browser.newPage({ viewport: { width: 794, height: 1123 }, deviceScaleFactor: 1 });
  await page.goto(pathToFileURL(path.join(root, 'index.html')).href, { waitUntil: 'load' });
  await page.evaluate(() => document.fonts.load('12pt Inter'));
  const issues = await page.evaluate(() => ({
    count: document.querySelectorAll('.page').length,
    fontLoaded: document.fonts.check('12pt Inter'),
    missingImages: [...document.images].filter(image => !image.complete || image.naturalWidth === 0).map(image => image.getAttribute('src')),
    links: [...document.querySelectorAll('.closing-contact a')].map(link => link.href)
  }));
  if (issues.count !== 6 || !issues.fontLoaded || issues.missingImages.length ||
      !issues.links.includes('https://wa.me/541160347665') || !issues.links.includes('https://rutahoy.com/')) {
    throw new Error(`Documento incompleto: ${JSON.stringify(issues)}`);
  }
  await page.pdf({ path: path.join(root, 'RutaHoy_Agua_y_Soda.pdf'), preferCSSPageSize: true, printBackground: true, displayHeaderFooter: false, tagged: true });
  console.log('RutaHoy_Agua_y_Soda.pdf generado (6 páginas).');
} finally {
  await browser.close();
}
