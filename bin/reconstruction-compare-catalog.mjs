#!/usr/bin/env node
// Compare PostgreSQL catalogs collected by docs/reconstruccion/catalogo.sql.
// Names of isolated databases differ; every schema object must otherwise match.
import fs from 'node:fs'

const [migrated, loaded] = process.argv.slice(2)
if (!migrated || !loaded) {
  console.error('Uso: node bin/reconstruction-compare-catalog.mjs catalogo-migrado.json catalogo-cargado.json')
  process.exit(2)
}
const a = JSON.parse(fs.readFileSync(migrated, 'utf8'))
const b = JSON.parse(fs.readFileSync(loaded, 'utf8'))
let changed = false
for (const key of ['relations', 'columns', 'indexes', 'constraints', 'views', 'functions', 'triggers', 'extensions']) {
  const left = a[key].map(row => JSON.stringify(row))
  const right = b[key].map(row => JSON.stringify(row))
  const onlyMigrated = left.filter(row => !right.includes(row))
  const onlyLoaded = right.filter(row => !left.includes(row))
  console.log(`${key}: ${left.length} / ${right.length}${onlyMigrated.length || onlyLoaded.length ? ' DIFERENTE' : ' igual'}`)
  if (onlyMigrated.length || onlyLoaded.length) {
    changed = true
    console.error(JSON.stringify({ onlyMigrated, onlyLoaded }, null, 2))
  }
}
if (changed) process.exitCode = 1
