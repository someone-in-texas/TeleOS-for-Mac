'use strict'

// Only this adapter touches pilot files. Quick Race and the menu preference
// have a separate lifetime and always stay on this device.
function pilotLibrary(C, api, storage) {
  const files = Array(6).fill(null)
  const rows = [], queues = [], failed = new Set()
  let managed = !!api, available = false, pending = null, final = null
  let refreshing = 0
  const clone = (value) => JSON.parse(JSON.stringify(value))
  const error = code => Object.assign(Error(code), { code })
  const check = (condition, code = 'STALE') => { if (!condition) throw error(code) }
  function legacy() {
    managed = false
    for (let i = 0; i < files.length; i++) {
      const raw = storage.getItem(C.slotKey(i))
      try { files[i] = C.readPilot(raw) }
      catch { files[i] = { damaged: true } }
    }
    available = true
  }
  async function load(live) {
    if (!managed) return legacy()
    check(api.version === 1 && api.model === 'independent' && api.capacity === 6 && api.schema === 1, 'UNSUPPORTED')
    let list
    try { list = await api.list() }
    catch (e) {
      // Only a deliberate Cancel in the host's first adoption dialog can
      // leave an existing legacy pilot store in charge.
      if (e.code === 'LEGACY') return legacy()
      throw e
    }
    check(list.length === 6)
    for (const [i, desc] of list.entries()) {
      check(desc.slot === i + 1)
      const row = rows[i] = { ...desc, id: null }
      if (desc.status === 'empty') continue
      files[i] = { damaged: true }
      if (desc.status !== 'ready') continue
      const { token, entry } = await api.read(i + 1)
      check(entry && token === row.token && entry.schema === 1)
      row.id = entry.saveId
      try { files[i] = C.readPilot(JSON.stringify(entry.payload)) }
      catch { row.status = 'damaged' }
    }
    available = true
    api.setCheckpointProvider(() => {
      // The simulation is still paused during token refresh. A second
      // immediate Home reuses the committed snapshot, never its old token.
      if (refreshing) return null
      const current = live()
      const item = current || pending
      if (!item || !available || failed.has(item.i)) return null
      final = proposal(item.i, item.pilot)
      return final
    })
  }
  function proposal(i, pilot) {
    const row = rows[i]
    check(row && ['empty','ready'].includes(row.status) && !failed.has(i))
    return { slot: i + 1, token: row.token, label: pilot.name, payload: clone(pilot) }
  }
  function enqueue(i, fn) {
    const next = (queues[i] || Promise.resolve()).then(() => {
      check(!failed.has(i))
      return fn()
    })
    queues[i] = next.catch(e => {
      if (e.code === 'STALE' || e.code === 'UNSUPPORTED') failed.add(i)
    })
    return next
  }
  async function write(i, pilot) {
    check(available, 'IO')
    const snapshot = clone(pilot)
    if (!managed) {
      storage.setItem(C.slotKey(i), JSON.stringify(snapshot))
      return
    }
    const item = pending = { i, pilot: snapshot }
    try {
      await enqueue(i, async () => {
        const ack = await api.write(proposal(i, snapshot))
        check(!rows[i].id || rows[i].id === ack.saveId)
        Object.assign(rows[i], { token: ack.token, id: ack.saveId, status: 'ready' })
      })
    } finally {
      if (item === pending) pending = null
    }
  }
  async function erase(i) {
    check(available, 'IO')
    if (!managed) storage.removeItem(C.slotKey(i))
    else await enqueue(i, async () => {
      check(rows[i].status === 'ready')
      const desc = await api.erase({ slot: i + 1, token: rows[i].token })
      check(desc.status === 'empty')
      rows[i] = { ...desc, id: null }
    })
    files[i] = null
  }
  async function resume() {
    if (!managed || !available) return
    refreshing++
    try {
      await refresh()
    } catch (e) {
      if (e.code !== 'BUSY' || !globalThis.TeleOS?.suspended) throw e
    } finally { refreshing-- }
  }
  async function refresh() {
    await Promise.all(queues)
    const list = await api.list()
    check(list.length === 6)
    for (const [i, desc] of list.entries()) {
      const row = rows[i]
      if (row.token === desc.token) continue
      try {
        check(final && final.slot === i + 1 && desc.status === 'ready')
        const { token, entry } = await api.read(i + 1)
        check(token === desc.token && entry && (!row.id || entry.saveId === row.id))
        const sorted = value => JSON.stringify(value, (_, v) => v && typeof v === 'object' && !Array.isArray(v)
          ? Object.fromEntries(Object.keys(v).sort().map(k => [k, v[k]])) : v)
        check(sorted(final.payload) === sorted(entry.payload))
        rows[i] = { ...desc, id: entry.saveId }
      } catch (e) {
        failed.add(i)
        throw e
      }
    }
    final = null
  }
  return Object.freeze({ files, load, write, erase, resume,
    get available() { return available }, get managed() { return managed } })
}
if (typeof module !== 'undefined') module.exports = pilotLibrary
