import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import vm from "node:vm"

const source = readFileSync(new URL("../../app/javascript/theme_boot.js", import.meta.url), "utf8")
const css = readFileSync(new URL("../../app/assets/stylesheets/cobalto.css", import.meta.url), "utf8")

function boot(saved = null, blocked = false) {
  const buttons = ["light", "dark"].map(value => ({ dataset: { themeChoice: value }, attributes: {}, setAttribute(name, text) { this.attributes[name] = text } }))
  const meta = [{ content: "" }]
  const documentEvents = new Map(), windowEvents = new Map()
  const document = {
    readyState: "complete", documentElement: { dataset: {}, style: {} },
    querySelectorAll(selector) { return selector === "[data-theme-choice]" ? buttons : selector.includes("theme-color") ? meta : [] },
    addEventListener(name, callback) { documentEvents.set(name, callback) }, dispatchEvent() {}
  }
  const window = { addEventListener(name, callback) { windowEvents.set(name, callback) } }
  const stored = []
  const localStorage = { getItem() { if (blocked) throw Error("blocked"); return saved }, setItem(key, value) { if (blocked) throw Error("blocked"); stored.push([key, value]) } }
  vm.runInNewContext(source, { document, window, localStorage, CustomEvent: class {}, queueMicrotask }, { filename: "theme_boot.js" })
  return { document, window, buttons, meta, stored, documentEvents, windowEvents }
}

test("first paint is dark and an invalid value falls back to dark", () => {
  for (const saved of [null, "automatic", "blue"]) {
    const state = boot(saved)
    assert.equal(state.document.documentElement.dataset.theme, "dark")
    assert.equal(state.document.documentElement.style.colorScheme, "dark")
    assert.equal(state.buttons[1].attributes["aria-pressed"], "true")
    assert.equal(state.meta[0].content, "#12151C")
  }
})

test("blocked storage retains the choice in memory and dynamic controls share it", () => {
  const state = boot(null, true)
  state.documentEvents.get("click")({ target: { closest: () => state.buttons[0] } })
  assert.equal(state.window.RutaHoyTheme.value, "light")
  assert.equal(state.document.documentElement.dataset.theme, "light")
  assert.equal(state.buttons[0].attributes["aria-pressed"], "true")
  assert.equal(state.meta[0].content, "#FFFFFF")
  state.documentEvents.get("turbo:render")()
  assert.equal(state.buttons[0].attributes["aria-pressed"], "true")
  assert.deepEqual(state.stored, [])
})

test("storage changes from another tab update the current mode", () => {
  const state = boot("light")
  state.windowEvents.get("storage")({ key: "rutahoy:theme:v1", newValue: "dark" })
  assert.equal(state.window.RutaHoyTheme.value, "dark")
  assert.equal(state.buttons[1].attributes["aria-pressed"], "true")
})

test("Cobalto text and essential control pairs meet contrast targets", () => {
  const dark = css.match(/:root,html\[data-theme="dark"\]\{([^}]+)\}/)[1]
  const light = css.match(/html\[data-theme="light"\]\{([^}]+)\}/)[1]
  const token = (block, name) => block.match(new RegExp(`--${name}:(#[0-9A-Fa-f]{6})`))[1]
  const luminance = hex => {
    const rgb = [1, 3, 5].map(index => parseInt(hex.slice(index, index + 2), 16) / 255)
    const linear = rgb.map(value => value <= .04045 ? value / 12.92 : ((value + .055) / 1.055) ** 2.4)
    return .2126 * linear[0] + .7152 * linear[1] + .0722 * linear[2]
  }
  const ratio = (a, b) => {
    const values = [luminance(a), luminance(b)].sort((x, y) => y - x)
    return (values[0] + .05) / (values[1] + .05)
  }
  for (const block of [dark, light]) {
    for (const [foreground, background] of [["text", "canvas"], ["text-secondary", "surface-secondary"], ["link", "selection"], ["on-primary", "primary"], ["success", "success-bg"], ["warning", "warning-bg"], ["danger", "danger-bg"]]) {
      assert.ok(ratio(token(block, foreground), token(block, background)) >= 4.5, `${foreground} on ${background}`)
    }
    assert.ok(ratio(token(block, "progress"), token(block, "stroke")) >= 3, "progress on track")
  }
})
