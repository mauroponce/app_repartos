const DB_PREFIX = "rutahoy_driver_pwa_v2"
const DB_VERSION = 1

let dbPromise = null
let identity = null

function dbName() {
  if (!identity) throw new Error("Falta identificar la sesión del repartidor")
  return `${DB_PREFIX}_${identity.companyId}_${identity.userId}`
}

function openDB() {
  if (dbPromise) return dbPromise
  dbPromise = new Promise((resolve, reject) => {
    const req = indexedDB.open(dbName(), DB_VERSION)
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
  async legacyPendingCount() {
    return new Promise((resolve) => {
      const clearEmpty = (db) => {
        db.close()
        const deletion = indexedDB.deleteDatabase("rutahoy_driver_pwa_v1")
        deletion.onsuccess = () => resolve(0)
        deletion.onerror = () => resolve(1)
        deletion.onblocked = () => resolve(1)
      }
      const request = indexedDB.open("rutahoy_driver_pwa_v1")
      request.onerror = () => resolve(0)
      request.onsuccess = () => {
        const db = request.result
        const names = ["operations", "evidences"].filter((name) => db.objectStoreNames.contains(name))
        if (!names.length) { clearEmpty(db); return }
        const tx = db.transaction(names, "readonly")
        let count = 0
        names.forEach((name) => {
          const query = tx.objectStore(name).count()
          query.onsuccess = () => { count += query.result }
        })
        tx.oncomplete = () => {
          if (count === 0) clearEmpty(db)
          else { db.close(); resolve(count) }
        }
        tx.onerror = () => { db.close(); resolve(1) }
      }
    })
  },

  setIdentity(companyId, userId) {
    const next = { companyId: Number(companyId), userId: Number(userId) }
    if (!next.companyId || !next.userId) throw new Error("Identidad de repartidor inválida")
    if (identity && (identity.companyId !== next.companyId || identity.userId !== next.userId)) {
      throw new Error("Cambió la cuenta del repartidor: recargá la página")
    }
    identity = next
  },

  async clearIdentity() {
    const db = await openDB()
    await new Promise((resolve, reject) => {
      const tx = db.transaction(["cache", "operations", "evidences"], "readwrite")
      const operations = tx.objectStore("operations").count()
      const evidences = tx.objectStore("evidences").count()
      const clearIfEmpty = () => {
        if (operations.readyState !== "done" || evidences.readyState !== "done") return
        if (operations.result || evidences.result) tx.abort()
        else {
          const cursor = tx.objectStore("cache").openCursor()
          cursor.onsuccess = () => {
            const item = cursor.result
            if (!item) return
            if (!String(item.key).startsWith("evidence_archive:")) item.delete()
            item.continue()
          }
        }
      }
      operations.onsuccess = clearIfEmpty
      evidences.onsuccess = clearIfEmpty
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error || new Error("No se pudo cerrar la sesión"))
      tx.onabort = () => reject(new Error("Hay registros pendientes. Sincronizalos antes de cerrar sesión."))
    })
    await this.closeConnection()
    identity = null
  },

  async closeConnection() {
    const db = await dbPromise
    db?.close()
    dbPromise = null
  },

  async saveSnapshot(dateKey, data) {
    return withStore("cache", "readwrite", (s) => s.put({ key: `today:${dateKey}`, data, saved_at: Date.now() }))
  },

  async loadSnapshot(dateKey) {
    const rec = await withStore("cache", "readonly", (s) => s.get(`today:${dateKey}`))
    return rec?.data || null
  },

  async saveOpportunityCatalog(data) {
    return withStore("cache", "readwrite", (s) => s.put({ key: "opportunities", data, saved_at: Date.now() }))
  },

  async loadOpportunityCatalog() {
    const record = await withStore("cache", "readonly", (s) => s.get("opportunities"))
    return record?.data || null
  },

  async saveResolutions(resolutions) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction("cache", "readwrite")
      resolutions.forEach((resolution) => tx.objectStore("cache").put({ key: `resolution:${resolution.operation_id}`, data: resolution }))
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudieron guardar las resoluciones"))
    })
  },

  async listResolutions() {
    const records = await withStore("cache", "readonly", (s) => s.getAll(IDBKeyRange.bound("resolution:", "resolution:\uffff")))
    return (records || []).map((record) => record.data)
  },

  async saveFreshSnapshot(date, snapshot, mergeOperations, current) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction(["cache", "operations"], "readwrite")
      const query = tx.objectStore("operations").getAll()
      query.onsuccess = () => {
        if (!current()) return
        try {
          const merged = mergeOperations(snapshot, query.result)
          tx.objectStore("cache").put({ key: `today:${date}`, data: merged, saved_at: Date.now() })
        } catch (_error) { tx.abort() }
      }
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudo guardar la jornada"))
    })
  },

  async findOperationDate(op) {
    if (/^\d{4}-\d{2}-\d{2}$/.test(op.date || "")) return op.date
    const records = await withStore("cache", "readonly", (s) => s.getAll(IDBKeyRange.bound("today:", "today:\uffff")))
    const matches = (records || []).filter((record) => (record.data?.routes || []).some((route) =>
      op.action_type === "close_stop" ? (route.stops || []).some((stop) => Number(stop.id) === Number(op.payload?.stop_id)) :
        Number(route.id) === Number(op.payload?.delivery_route_id)))
    return matches.length === 1 ? matches[0].key.replace(/^today:/, "") : null
  },

  async commitSyncedSnapshot(date, snapshot, operationId, mergeOperations) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction(["cache", "operations"], "readwrite")
      const operations = tx.objectStore("operations")
      const query = operations.getAll()
      query.onsuccess = () => {
        try {
          const completed = new Set([operationId])
          let previousSize
          do {
            previousSize = completed.size
            query.result.filter((op) => op.sync_state === "superseded" && completed.has(op.superseded_by))
              .forEach((op) => completed.add(op.operation_id))
          } while (completed.size !== previousSize)
          const remaining = query.result.filter((op) => !completed.has(op.operation_id))
          const merged = mergeOperations(snapshot, remaining)
          tx.objectStore("cache").put({ key: `today:${date}`, data: merged, saved_at: Date.now() })
          completed.forEach((id) => operations.delete(id))
        } catch (_error) { tx.abort() }
      }
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudo guardar la confirmación de la jornada"))
    })
  },

  async enqueueOperation(op, updateSnapshot) {
    if (updateSnapshot) return this.enqueueClosure(op, [], null, updateSnapshot)
    return withStore("operations", "readwrite", (s) => s.add(op))
  },

  async resolveCreatedCustomer(operationId, customerId) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction(["operations", "cache"], "readwrite")
      const store = tx.objectStore("operations")
      const query = store.getAll()
      query.onsuccess = () => {
        query.result.forEach((op) => {
          if (op.payload?.customer_creation_operation_id !== operationId) return
          store.put({ ...op, payload: { ...op.payload, customer_id: customerId } })
        })
        const cached = tx.objectStore("cache").get("opportunities")
        cached.onsuccess = () => {
          if (!cached.result?.data) return
          const catalog = cached.result.data
          catalog.customers = (catalog.customers || []).map((item) => item.id === `local:${operationId}` ?
            { ...item, id: customerId } : item)
          tx.objectStore("cache").put(cached.result)
        }
      }
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudo vincular el cliente nuevo"))
    })
  },

  async resolveRejectedCustomer(operationId, customerId, replacementOperation = null) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction(["operations", "cache"], "readwrite")
      const store = tx.objectStore("operations")
      const original = store.get(operationId)
      original.onsuccess = () => {
        if (!original.result || original.result.sync_state !== "rejected") { tx.abort(); return }
        const query = store.getAll()
        query.onsuccess = () => {
          const nextId = replacementOperation?.operation_id
          query.result.forEach((op) => {
            if (op.payload?.customer_creation_operation_id !== operationId) return
            store.put({ ...op, payload: { ...op.payload,
              customer_id: nextId ? `local:${nextId}` : customerId,
              customer_creation_operation_id: nextId || null } })
          })
          if (replacementOperation) store.add(replacementOperation)
          store.delete(operationId)
          tx.objectStore("cache").put({ key: `customer_resolution:${operationId}`,
            data: { original: original.result, replacement_operation_id: nextId || null,
              existing_customer_id: customerId || null, resolved_at: new Date().toISOString() } })
        }
      }
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudo resolver el alta pendiente"))
    })
  },

  async archiveDiscardedCustomerDependents(operationId, reason) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction(["operations", "cache"], "readwrite")
      const operations = tx.objectStore("operations")
      const query = operations.getAll()
      query.onsuccess = () => {
        query.result.filter((op) => op.payload?.customer_creation_operation_id === operationId).forEach((op) => {
          tx.objectStore("cache").put({ key: `customer_dependent_archive:${op.operation_id}`,
            data: { original: op, parent_operation_id: operationId, resolution_reason: reason,
              resolved_at: new Date().toISOString() } })
          operations.delete(op.operation_id)
        })
      }
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudieron archivar las operaciones dependientes"))
    })
  },

  async listArchivedCustomerDependents() {
    const records = await withStore("cache", "readonly", (s) =>
      s.getAll(IDBKeyRange.bound("customer_dependent_archive:", "customer_dependent_archive:\uffff")))
    return (records || []).map((record) => record.data)
  },

  async enqueueClosure(op, evidences, revisingOperationId, updateSnapshot) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction(updateSnapshot ? ["operations", "evidences", "cache"] : ["operations", "evidences"], "readwrite")
      const operations = tx.objectStore("operations")
      const attachments = tx.objectStore("evidences")
      operations.add(op)
      evidences.forEach((evidence) => attachments.add(evidence))
      if (updateSnapshot) {
        const cache = tx.objectStore("cache")
        const saved = cache.get(`today:${op.date}`)
        saved.onsuccess = () => {
          try {
            if (!saved.result) throw new Error("No se encontró la jornada guardada")
            saved.result.data = updateSnapshot(saved.result.data, op)
            saved.result.saved_at = Date.now()
            cache.put(saved.result)
          } catch (_error) { tx.abort() }
        }
      }
      if (revisingOperationId) {
        const old = operations.get(revisingOperationId)
        old.onsuccess = () => {
          if (!old.result || old.result.sync_state !== "rejected") { tx.abort(); return }
          operations.put({ ...old.result, sync_state: "superseded", superseded_by: op.operation_id })
        }
        const cursor = attachments.openCursor()
        cursor.onsuccess = () => {
          const item = cursor.result
          if (!item) return
          if (item.value.operation_id === revisingOperationId) {
            item.update({ ...item.value, operation_id: op.operation_id, sync_state: undefined, error_message: undefined })
          }
          item.continue()
        }
      }
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudo guardar la revisión"))
    })
  },

  async listOperations() {
    const all = await withStore("operations", "readonly", (s) => s.getAll())
    return (all || []).sort((a, b) => (a.created_at || 0) - (b.created_at || 0))
  },

  async removeOperation(operationId) {
    return withStore("operations", "readwrite", (s) => s.delete(operationId))
  },

  async completeOperation(operationId) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction("operations", "readwrite")
      const store = tx.objectStore("operations")
      const query = store.getAll()
      query.onsuccess = () => {
        const completed = new Set([operationId])
        let size
        do {
          size = completed.size
          query.result.filter((op) => op.sync_state === "superseded" && completed.has(op.superseded_by))
            .forEach((op) => completed.add(op.operation_id))
        } while (size !== completed.size)
        completed.forEach((id) => store.delete(id))
      }
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudo confirmar la operación"))
    })
  },

  async rejectOperationWithSnapshot(op, message, date) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction(["cache", "operations"], "readwrite")
      tx.objectStore("operations").put({ ...op, sync_state: "rejected", error_message: message })
      if (date && op.action_type === "close_stop") {
        const cache = tx.objectStore("cache")
        const request = cache.get(`today:${date}`)
        request.onsuccess = () => {
          const record = request.result
          const stop = (record?.data?.routes || []).flatMap((route) => route.stops || [])
            .find((item) => Number(item.id) === Number(op.payload.stop_id))
          if (!stop) return
          stop.pending_sync = false
          stop.sync_error = message
          cache.put(record)
        }
      }
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudo guardar el rechazo"))
    })
  },

  async rejectOperation(op, message) {
    return withStore("operations", "readwrite", (s) => s.put({ ...op, sync_state: "rejected", error_message: message }))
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
  },

  async rejectEvidence(evidence, message) {
    return withStore("evidences", "readwrite", (s) => s.put({ ...evidence, sync_state: "rejected", error_message: message }))
  },

  async retryEvidence(evidenceUuid) {
    const evidence = (await this.listEvidences()).find((item) => item.evidence_uuid === evidenceUuid)
    if (!evidence || evidence.sync_state !== "rejected") throw new Error("La evidencia ya no requiere revisión")
    return this.enqueueEvidence({ ...evidence, signed_blob_id: undefined, sync_state: undefined, error_message: undefined })
  },

  async archiveRejectedEvidence(evidenceUuid, reason) {
    const db = await openDB()
    return new Promise((resolve, reject) => {
      const tx = db.transaction(["cache", "evidences"], "readwrite")
      const evidenceStore = tx.objectStore("evidences")
      const request = evidenceStore.get(evidenceUuid)
      request.onsuccess = () => {
        const evidence = request.result
        if (!evidence || evidence.sync_state !== "rejected") { tx.abort(); return }
        tx.objectStore("cache").put({ key: `evidence_archive:${evidenceUuid}`,
          data: { ...evidence, resolution_reason: reason, resolved_at: new Date().toISOString() } })
        evidenceStore.delete(evidenceUuid)
      }
      tx.oncomplete = resolve
      tx.onerror = () => reject(tx.error)
      tx.onabort = () => reject(tx.error || new Error("No se pudo archivar la evidencia"))
    })
  },

  async listArchivedEvidences() {
    const records = await withStore("cache", "readonly", (s) => s.getAll(IDBKeyRange.bound("evidence_archive:", "evidence_archive:\uffff")))
    return (records || []).map((record) => record.data)
  }
}

export function generateUuid() {
  if (crypto?.randomUUID) return crypto.randomUUID()
  return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0
    return (c === "x" ? r : (r & 0x3) | 0x8).toString(16)
  })
}
