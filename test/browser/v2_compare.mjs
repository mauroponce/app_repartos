// Compara capturas HTTP de la referencia y de Rails, conservando evidencia.
// node test/browser/v2_compare.mjs [referencia] [rails] [salida]
import { PNG } from 'pngjs'
import pixelmatch from 'pixelmatch'
import { readFileSync, writeFileSync, mkdirSync, copyFileSync } from 'node:fs'
import { resolve, join } from 'node:path'

const [referenceDir, railsDir, outputDir] = process.argv.slice(2)
const reference = resolve(referenceDir || 'tmp/v2-reference')
const rails = resolve(railsDir || 'tmp/v2-rails')
const output = resolve(outputDir || 'tmp/v2-compare')
const originalManifest = JSON.parse(readFileSync(join(reference, 'manifest.json'), 'utf8'))
if (originalManifest.referenceSha256 !== '94d1fd543b97fe26073d66b3326be3dbe0f777cff94c7ca921a3a9c1c97448c2') {
  throw new Error('La referencia original no coincide con el HTML v2 aprobado.')
}
const railsManifest = JSON.parse(readFileSync(join(rails, 'manifest.json'), 'utf8'))
mkdirSync(output, { recursive: true })
const result = []
for (const actual of railsManifest.records) {
  const expected = originalManifest.records.find(item => item.name === actual.name)
  if (!expected) throw new Error(`Falta captura original de ${actual.name}`)
  const left = PNG.sync.read(readFileSync(join(reference, expected.file)))
  const right = PNG.sync.read(readFileSync(join(rails, actual.file)))
  if (left.width !== right.width || left.height !== right.height) {
    throw new Error(`${actual.name}: dimensiones diferentes ${left.width}×${left.height} / ${right.width}×${right.height}`)
  }
  const difference = new PNG({ width: left.width, height: left.height })
  const changedPixels = pixelmatch(left.data, right.data, difference.data, left.width, left.height,
    { threshold: 0, includeAA: true, alpha: 0.75, diffColor: [255, 0, 60] })
  const names = { original: `${actual.name}-original.png`, rails: `${actual.name}-rails.png`, diff: `${actual.name}-diff.png` }
  copyFileSync(join(reference, expected.file), join(output, names.original))
  copyFileSync(join(rails, actual.file), join(output, names.rails))
  writeFileSync(join(output, names.diff), PNG.sync.write(difference))
  const geometry = Object.fromEntries(Object.entries(actual.geometry).map(([selector, box]) => {
    const wanted = expected.dimensions[selector]
    if (!box || !wanted) return [selector, { actual: !!box, expected: !!wanted }]
    return [selector, Object.fromEntries(['x', 'y', 'width', 'height'].map(key => [key, box[key] - wanted[key]]))]
  }))
  result.push({ name: actual.name, changedPixels, totalPixels: left.width * left.height, names, geometry })
}
const encode = value => String(value).replace(/[&<>"']/g, character => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[character])
const cards = result.map(row => `<article><h2>${encode(row.name)}</h2><p>${row.changedPixels.toLocaleString('es-AR')} / ${row.totalPixels.toLocaleString('es-AR')} píxeles distintos</p><pre>${encode(JSON.stringify(row.geometry, null, 2))}</pre><div class="images">${['original', 'rails', 'diff'].map(kind => `<figure><a href="${row.names[kind]}"><img src="${row.names[kind]}" alt="${kind} ${encode(row.name)}"></a><figcaption>${kind}</figcaption></figure>`).join('')}</div></article>`).join('\n')
writeFileSync(join(output, 'index.html'), `<!doctype html><html lang="es"><meta charset="utf-8"><title>RutaHoy v2 · comparación</title><style>body{font:15px system-ui;margin:24px;background:#f0f3f9;color:#17233b}article{background:white;padding:18px;margin:18px 0;border-radius:12px}.images{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px}figure{margin:0}img{width:100%;border:1px solid #b8c5d7}pre{white-space:pre-wrap}@media(max-width:800px){.images{grid-template-columns:1fr}}</style><h1>Comparación v2</h1><p>Referencia SHA-256: ${originalManifest.referenceSha256}</p>${cards}</html>`)
writeFileSync(join(output, 'manifest.json'), JSON.stringify({ referenceSha256: originalManifest.referenceSha256, records: result }, null, 2) + '\n')
console.log(`${result.length} capturas: ${result.map(row => `${row.name}=${row.changedPixels}`).join(', ')}`)
if (result.some(row => row.changedPixels !== 0)) process.exitCode = 1
