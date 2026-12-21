// Ejecutar con Chrome headless en puerto 9222 y un servidor HTTP local en 8765.
const endpoint = "http://127.0.0.1:9222"
const page = await fetch(`${endpoint}/json/new?${encodeURIComponent("http://127.0.0.1:8765/test/javascript/offline_db_browser_test.html")}`, { method: "PUT" }).then((r) => r.json())
const socket = new WebSocket(page.webSocketDebuggerUrl)
await new Promise((resolve, reject) => {
  socket.onopen = resolve
  socket.onerror = reject
})

let id = 0
const pending = new Map()
socket.onmessage = (event) => {
  const message = JSON.parse(event.data)
  if (pending.has(message.id)) {
    pending.get(message.id)(message)
    pending.delete(message.id)
  }
}
function evaluate(expression) {
  return new Promise((resolve) => {
    const requestId = ++id
    pending.set(requestId, resolve)
    socket.send(JSON.stringify({ id: requestId, method: "Runtime.evaluate", params: { expression, returnByValue: true } }))
  })
}

let result = ""
for (let attempt = 0; attempt < 100; attempt++) {
  result = (await evaluate("document.querySelector('#result')?.textContent")).result?.result?.value || ""
  if (result.startsWith("PASS:") || result.startsWith("FAIL:")) break
  await new Promise((resolve) => setTimeout(resolve, 100))
}
socket.close()
console.log(result)
if (!result.startsWith("PASS:")) process.exitCode = 1
