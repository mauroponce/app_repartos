import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'

const source = readFileSync('app/javascript/controllers/quick_stop_controller.js', 'utf8')
  .replace(/^import .*$/gm, '')
  .replace('export default class extends Controller', 'class QuickStop extends Controller') + '\nQuickStop'

function node() {
  const children = new Map()
  return { dataset: {}, value: '', textContent: '', hidden: false, disabled: false,
    querySelectorAll() { return [] },
    querySelector(selector) { if (!children.has(selector)) children.set(selector, node()); return children.get(selector) } }
}

function setup(fetchResponse) {
  const QuickStop = runInNewContext(source, { Controller: class {}, AbortController, URLSearchParams, fetch: fetchResponse })
  const controller = new QuickStop()
  for (const target of QuickStop.targets) controller[`${target}Target`] = node()
  controller.customerMode = true
  controller.customerIdTarget.value = '123'
  controller.dateTarget.value = '2026-12-14'
  controller.dayUrlValue = '/admin/quick-stop/day'
  controller.formState = () => JSON.stringify([
    controller.customerIdTarget.value, controller.dateTarget.value, controller.timingSelectTarget.value,
    ...['preferred_time', 'window_start', 'window_end'].map(field => controller.formTarget.querySelector(`[name='quick_stop[${field}]']`).value)
  ])
  controller.initialState = controller.formState()
  return controller
}

const response = data => ({ ok: true, json: async () => data })
const preferred = { state: 'existing', order_id: 7, revision: 'v1', items_revision: 'i1',
  time_preference: 'preferred', preferred_time: '10:30', window_start: null, window_end: null }

test('a suggested time is replaced by the next date, including window to none', async () => {
  let day = preferred
  const controller = setup(async () => response(day))
  await controller.dateChanged()
  assert.equal(controller.timingSelectTarget.value, 'preferred')
  assert.equal(controller.formTarget.querySelector("[name='quick_stop[preferred_time]']").value, '10:30')
  day = { state: 'scheduled', schedule_id: 8, revision: 'v2', items_revision: 'i2',
    time_preference: 'window', window_start: '08:00', window_end: '12:00' }
  controller.dateTarget.value = '2026-12-15'
  await controller.dateChanged()
  assert.equal(controller.timingSelectTarget.value, 'window')
  day = { state: 'new' }
  controller.dateTarget.value = '2026-12-16'
  await controller.dateChanged()
  assert.deepEqual([controller.timingSelectTarget.value,
    controller.formTarget.querySelector("[name='quick_stop[window_start]']").value,
    controller.formTarget.querySelector("[name='quick_stop[window_end]']").value], ['none', '', ''])
})

test('manual time survives a suggestion and a failed day lookup disables save', async () => {
  let day = preferred
  const controller = setup(async () => day === null ? { ok: false } : response(day))
  await controller.dateChanged()
  controller.timingEdited()
  controller.formTarget.querySelector("[name='quick_stop[preferred_time]']").value = '11:15'
  day = { state: 'new', time_preference: 'none' }
  controller.dateTarget.value = '2026-12-15'
  await controller.dateChanged()
  assert.equal(controller.formTarget.querySelector("[name='quick_stop[preferred_time]']").value, '11:15')
  day = null
  controller.dateTarget.value = '2026-12-16'
  await controller.dateChanged()
  assert.equal(controller.dayNoticeTarget.dataset.state, 'error')
  assert.equal(controller.saveTarget.disabled, true)
})

test('switching customer replaces an automatic suggestion for the same date', async () => {
  let day = preferred
  const controller = setup(async () => response(day))
  await controller.dateChanged()
  controller.customerIdTarget.value = '456'
  day = { state: 'new', time_preference: 'window', window_start: '09:00', window_end: '12:00' }
  await controller.refreshDay()
  assert.equal(controller.dayNoticeTarget.dataset.state, 'new')
  assert.equal(controller.timingSelectTarget.value, 'window')
  assert.equal(controller.formTarget.querySelector("[name='quick_stop[window_start]']").value, '09:00')
  assert.equal(controller.formTarget.querySelector("[name='quick_stop[preferred_time]']").value, '')
})

test('a late response from a previous date cannot overwrite the current date', async () => {
  const pending = []
  const controller = setup(() => new Promise(resolve => pending.push(resolve)))
  const first = controller.dateChanged()
  controller.dateTarget.value = '2026-12-15'
  const second = controller.dateChanged()
  pending[1](response({ state: 'new', time_preference: 'none' }))
  await second
  pending[0](response(preferred))
  await first
  assert.equal(controller.dayNoticeTarget.dataset.state, 'new')
  assert.equal(controller.timingSelectTarget.value, 'none')
})
