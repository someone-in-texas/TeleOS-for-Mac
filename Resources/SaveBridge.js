// Installed inside the document-start closure, in the game main frame only.
// Never expose the raw channel, the consent flow or the document nonce.
function saveBridge(options, post, unavailable) {
  'use strict'
  if (!options.saves) return null
  const { session, model, capacity, schema } = options.saves
  const encode = JSON.stringify, decode = JSON.parse
  const fail = code => { throw Object.assign(new Error(code), { code }) }
  let active = 0, provider = null, preparing = null, caughtUp = false
  function body(request) {
    // JSON.stringify normally turns nonfinite numbers into null and drops
    // undefined properties. Never acknowledge a write with those changes.
    let text
    try {
      text = encode({ session, request }, function checked(key, value) {
        if (value === undefined && Array.isArray(this) &&
            !Object.prototype.hasOwnProperty.call(this,key)) return null
        if (value === undefined || typeof value === 'function' || typeof value === 'symbol' ||
            typeof value === 'number' && !Number.isFinite(value)) fail('INVALID')
        return value
      })
    } catch { fail('INVALID') }
    if (typeof text !== 'string' || text.length > (['probe','inventory','adopt'].includes(request.method)
      ? 64 : 16) * 1024 * 1024) fail('QUOTA')
    return text
  }
  async function exchange(request) {
    if (unavailable() || active >= 8) fail('BUSY')
    const data = body(request)
    active++
    try {
      let response
      try { response = decode(await post(data)) } catch { fail('IO') }
      if (response.error) fail(response.error)
      return response.value
    } finally { active-- }
  }
  // Capture the native reader in the live game document. The channel
  // supplies literal keys only, never an origin, a path or a storage object.
  const readItem = typeof window !== 'undefined' && window.Storage?.prototype.getItem
  function get(key) {
    try { return readItem ? readItem.call(localStorage,key) : localStorage.getItem(key) }
    catch { fail('IO') }
  }
  function proposeCopy(slot, rows, states, hasReceipt) {
    if (states.includes('unsupported') || !states.includes('ok')) return null
    const copies = states.map((state,j) => state === 'ok' ? rows[j] : null)
    let result, called = false, invalid = false, open = true
    const detail = Object.freeze({slot, copies:Object.freeze(copies), states:Object.freeze(states),
      ...(hasReceipt ? {receipt:rows[states.length]} : {}),
      propose(value) {
        if (!open || called) { invalid = true; fail('INVALID') }
        called = true
        // Snapshot synchronously, before the decoder can mutate the value.
        try { result = decode(body({method:'inventory',values:[value]})).request.values[0] }
        catch { invalid = true }
      }})
    try { window.dispatchEvent(new CustomEvent('teleos:saves-legacy-v1',{detail})) }
    finally { open = false }
    if (invalid) fail('INVALID')
    if (result == null) fail('UNSUPPORTED')
    return result
  }
  async function inventory(method) {
    const groups = await exchange({method:'groups'})
    if (!groups.length) return exchange({method,values:[]})
    if (typeof groups[0] === 'string') return exchange({method,values:groups.map(get)})
    const keys = groups.map(row => Array.isArray(row) ? row : [...row.keys,row.receipt])
    const raw = keys.map(names => names.map(get))
    const states = await exchange({method:'probe',values:raw})
    const values = states.map((row,i) => proposeCopy(i+1,raw[i],row,!Array.isArray(groups[i])))
    if (keys.some((names,i) => names.some((key,j) => get(key) !== raw[i][j]))) fail('STALE')
    return exchange({method,values})
  }
  async function start() {
    await inventory('inventory')
    await inventory('adopt')
    caughtUp = true
  }
  function clean(method, value) {
    const expected = method === 'write' ? 'label payload slot token' : 'slot token'
    if (!value || Object.keys(value).sort().join(' ') !== expected) fail('INVALID')
    const out = { method, slot: value.slot, token: value.token }
    if (method === 'write') {
      out.label = value.label
      out.payload = value.payload
    }
    return out
  }
  async function send(request) {
    if (!caughtUp) await (preparing ||= start())
    return exchange(request)
  }
  const api = Object.freeze({
    version: 1, model, capacity, schema,
    list: () => send({ method: 'list' }),
    read: slot => send({ method: 'read', slot }),
    write: async value => send(clean('write', value)),
    erase: async value => send(clean('erase', value)),
    setCheckpointProvider(fn) {
      if (fn !== null && typeof fn !== 'function') fail('INVALID')
      provider = fn
    }
  })
  return { api, checkpoint() {
    if (!provider || !caughtUp) return null
    const value = provider()
    return value === null ? null : body(clean('write', value))
  } }
}
if (typeof module !== 'undefined') module.exports = saveBridge
