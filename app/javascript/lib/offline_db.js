const DB_NAME = "rutahoy_driver_pwa_v1"
const DB_VERSION = 1

let dbPromise = null

function openDB() {
  if (dbPromise) return dbPromise
  dbPromise = new Promise((resolve, reject) => {
    const req = indexedDB.open(DB_NAME, DB_VERSION)
    req.onupgradeneeded = () => {
      const db = req.result
      if (!db.objectStoreNames.contains("cache")) {
        db.createObjectStore("cache", { keyPath: "key" })
      }
      if (!db.objectStoreNames.contains("operations")) {
        db.createObjectStore("operations", { keyPath: "operation_id" })
      }
      if (!db.objectStoreNames.contains("evidences")) {
        db.createObjectStore("evidences", { keyPath: "evidence_uuid" })
      }
    }
    req.onsuccess = () => {
      const db = req.result
      db.onclose = () => { dbPromise = null }
      db.onversionchange = () => {
        db.close()
        dbPromise = null
      }
      resolve(db)
    }
    req.onerror = () => {
      dbPromise = null
      reject(req.error)
    }
  })
  return dbPromise
}

async function withStore(storeName, mode, fn) {
  const db = await openDB()
  return new Promise((resolve, reject) => {
    const tx = db.transaction(storeName, mode)
    const store = tx.objectStore(storeName)
    const result = fn(store)
    tx.oncomplete = () => resolve(result?.result ?? result)
    tx.onerror = () => reject(tx.error)
    tx.onabort = () => reject(tx.error || new Error("IndexedDB transaction aborted"))
  })
}

export const OfflineDB = {
  async saveSnapshot(dateKey, data) {
    return withStore("cache", "readwrite", (s) => s.put({ key: `today:${dateKey}`, data, saved_at: Date.now() }))
  },

  async loadSnapshot(dateKey) {
    const rec = await withStore("cache", "readonly", (s) => s.get(`today:${dateKey}`))
    return rec?.data || null
  },

  async enqueueOperation(op) {
    return withStore("operations", "readwrite", (s) => s.put(op))
  },

  async listOperations() {
    const all = await withStore("operations", "readonly", (s) => s.getAll())
    return (all || []).sort((a, b) => (a.created_at || 0) - (b.created_at || 0))
  },

  async removeOperation(operationId) {
    return withStore("operations", "readwrite", (s) => s.delete(operationId))
  },

  async enqueueEvidence(evidence) {
    return withStore("evidences", "readwrite", (s) => s.put(evidence))
  },

  async listEvidences() {
    const all = await withStore("evidences", "readonly", (s) => s.getAll())
    return (all || []).sort((a, b) => (a.created_at || 0) - (b.created_at || 0))
  },

  async removeEvidence(evidenceUuid) {
    return withStore("evidences", "readwrite", (s) => s.delete(evidenceUuid))
  }
}

export function generateUuid() {
  if (crypto?.randomUUID) return crypto.randomUUID()
  return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0
    return (c === "x" ? r : (r & 0x3) | 0x8).toString(16)
  })
}
