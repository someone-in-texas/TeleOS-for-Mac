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
  // The host validates the legacy JSON first. Let the game use its own
  // format-specific decoder, in its original origin, on detached copies.
  // No new API member, file access or cross-cartridge storage is exposed.
  async function inventory() {
    const get = key => {
      try { return localStorage.getItem(key) } catch { fail('IO') }
    }
    if (options.id === 'teleos.comet-run')
      return Array.from({length:6},(_,i) => get('comet.pilot.1.' + (i+1)))
    if (schema !== 1 || !['games.splitstone','games.lantern-isles',
      'games.soccer-breaker','games.sustain'].includes(options.id)) return []
    const groups = await exchange({method:'groups'})
    const values = groups.map(keys => keys.map(get))
    const states = await exchange({method:'probe',values})
    const results = states.map((row,i) => {
      if (row.includes('unsupported') || !row.includes('ok')) return null
      let result
      const copies = values[i].map((value,j) => row[j] === 'ok' ? value : null)
      const detail = Object.freeze({slot:i+1,copies:Object.freeze(copies),states:Object.freeze(row),
        propose(value) {
          if (result !== undefined) fail('INVALID')
          result = value
        }})
      window.dispatchEvent(new CustomEvent('teleos:saves-legacy-v1',{detail}))
      if (result == null) fail('UNSUPPORTED')
      return result
    })
    if (groups.some((keys,i) => keys.some((key,j) => get(key) !== values[i][j]))) fail('STALE')
    return results
  }
  async function start() {
    await exchange({ method: 'inventory', values: await inventory() })
    await exchange({ method: 'adopt', values: await inventory() })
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
