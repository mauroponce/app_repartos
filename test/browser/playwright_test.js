import { test as base, expect, chromium } from "@playwright/test"

// Development browser runs share one Rails process and one loopback address.
// Isolate the real IP limiter by case so unrelated fixture accounts do not
// exhaust each other's allowance. Production rate limits stay unchanged.
const testIp = testId => {
  let hash = 2166136261
  for (const character of testId) {
    hash ^= character.charCodeAt(0)
    hash = Math.imul(hash, 16777619)
  }
  return `10.${(hash >>> 16) & 255}.${(hash >>> 8) & 255}.${hash & 255}`
}

const test = base.extend({
  context: async ({ context }, use, testInfo) => {
    if (process.env.PWA_TEST_SERVER !== "1") {
      await context.setExtraHTTPHeaders({ "X-Forwarded-For": testIp(testInfo.testId) })
    }
    await use(context)
  }
})

export { test, expect, chromium }
