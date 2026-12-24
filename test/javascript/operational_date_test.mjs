import assert from "node:assert/strict"
import { operationalDateIsCurrent } from "../../app/javascript/lib/operational_date.js"

const zone = "America/Argentina/Buenos_Aires"
assert.equal(operationalDateIsCurrent("2026-12-24", zone, Date.parse("2026-12-25T02:59:59Z")), true)
assert.equal(operationalDateIsCurrent("2026-12-24", zone, Date.parse("2026-12-25T03:00:00Z")), false)
assert.equal(operationalDateIsCurrent("2026-12-24", zone, Date.parse("2027-01-01T12:00:00Z")), false)
assert.equal(operationalDateIsCurrent("2026-12-24", "", Date.parse("2026-12-24T12:00:00Z")), false)
assert.equal(operationalDateIsCurrent("2026-12-24", "Zona inválida", Date.parse("2026-12-24T12:00:00Z")), false)
console.log("PASS: fecha operativa y zona horaria")
