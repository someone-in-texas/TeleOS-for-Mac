'use strict'

// TeleOS save contract 1. The host supplies SHA-256 over UTF-8 bytes.
// This file runs in Node and in an isolated JavaScriptCore context, never a game.
function saveCodec(sha) {
  const MiB = 1024 * 1024
  const packageLimit = 16 * MiB
  const digest = value => typeof value === 'string' && /^[0-9a-f]{64}$/.test(value)
  const uuid = value => typeof value === 'string' &&
    /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(value)
  const id = value => typeof value === 'string' && value.length <= 120 &&
    value.split('.').every(label => /^[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label))
  const integer = (x, lo = 1, hi = 2147483647) => Number.isSafeInteger(x) && x >= lo && x <= hi
  const object = x => x !== null && typeof x === 'object' && !Array.isArray(x)
  const owns = (o, k) => Object.prototype.hasOwnProperty.call(o, k)
  function check(ok, code = 'INVALID') {
    if (!ok) throw Object.assign(new Error(code), { code })
  }
  function keys(value, fields) {
    const names = fields.split(' ')
    check(object(value) && Object.keys(value).length === names.length && names.every(k => owns(value, k)))
  }
  function bytes(s) {
    check(typeof s === 'string')
    // The usual case for game data is ASCII. Skip millions of individual
    // cross-code-unit checks in the interpreter for a full scorebook.
    if (s.length >= 128 && !/[^\x00-\x7f]/.test(s)) return s.length
    let size = 0
    for (let i = 0; i < s.length; i++) {
      const n = s.codePointAt(i)
      check(!(n >= 0xd800 && n <= 0xdfff || n >= 0xfdd0 && n <= 0xfdef || (n & 65535) >= 65534))
      if (n > 65535) { size += 4; i++ }
      else size += n < 128 ? 1 : n < 2048 ? 2 : 3
    }
    return size
  }
  function display(s, limit) {
    return typeof s === 'string' && s.length <= limit * 2 && !!s.trim() && [...s].length <= limit &&
      !/[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]/u.test(s) && bytes(s) > 0
  }
  // Native callers decode UTF-8 fatally without stripping BOMs. Decode a
  // complete key before admitting it to a map. Never run JSON.parse on the
  // enclosing dictionary, where a second spelling could shadow the first.
  function parse(text, limit = packageLimit, maxDepth = 32, maxValues = 2000000, maxString = MiB) {
    check(typeof text === 'string' && text.length <= limit && bytes(text) <= limit)
    let at = 0, count = 0
    const number = /-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/y
    const delimiter = /["\\]/g
    function space() {
      while (text[at] === ' ' || text[at] === '\n' || text[at] === '\r' || text[at] === '\t') at++
    }
    function string(max) {
      const start = at
      check(text[at++] === '"')
      for (;;) {
        delimiter.lastIndex = at
        const match = delimiter.exec(text)
        check(match)
        at = match.index
        check(at - start <= max * 6 + 1)
        if (text[at] === '"') break
        at += 2
      }
      check(at < text.length)
      const s = JSON.parse(text.slice(start, ++at))
      check(bytes(s) <= max)
      return s
    }
    function value(depth) {
      space()
      check(++count <= maxValues)
      const c = text[at]
      if (c === '"') return string(maxString)
      if (c === '[' || c === '{') {
        check(depth < maxDepth)
        const array = c === '[', end = array ? ']' : '}'
        const result = array ? [] : Object.create(null)
        at++
        space()
        if (text[at] === end) { at++; return result }
        while (true) {
          if (array) result.push(value(depth + 1))
          else {
            const key = string(256)
            check(!owns(result, key))
            space()
            check(text[at++] === ':')
            result[key] = value(depth + 1)
          }
          space()
          if (text[at] === end) { at++; return result }
          check(text[at++] === ',')
          space()
        }
      }
      for (const token of ['null', 'true', 'false']) {
        if (text.startsWith(token, at)) { at += token.length; return JSON.parse(token) }
      }
      number.lastIndex = at
      const token = number.exec(text)?.[0]
      check(token)
      at = number.lastIndex
      const n = Number(token)
      check(Number.isFinite(n) && (!Number.isInteger(n) || Number.isSafeInteger(n)))
      check(n !== 0 || !/[1-9]/.test(token.split(/[eE]/)[0]))
      return n
    }
    try {
      const out = value(0)
      space()
      check(at === text.length)
      return out
    } catch { check(false) }
  }

  // ECMA-262 provides shortest round-trip binary64 serialization and UTF-16
  // comparison. Writing sorted keys directly also preserves numeric-key order.
  function canonical(input, limit = packageLimit, maxDepth = 32, maxValues = 2000000, maxString = MiB) {
    let count = 0, size = 0
    function add(s) {
      size += bytes(s)
      check(size <= limit)
      return s
    }
    function emit(x, depth) {
      check(++count <= maxValues)
      if (x === null || typeof x === 'boolean') return add(JSON.stringify(x))
      if (typeof x === 'number') {
        check(Number.isFinite(x) && (!Number.isInteger(x) || Number.isSafeInteger(x)))
        return add(JSON.stringify(x))
      }
      if (typeof x === 'string') {
        check(x.length <= maxString && bytes(x) <= maxString)
        return add(JSON.stringify(x))
      }
      check(depth < maxDepth && typeof x === 'object')
      if (Array.isArray(x)) {
        check(x.length <= maxValues - count)
        const items = []
        add('[]')
        for (let i = 0; i < x.length; i++) {
          if (i) add(',')
          items.push(emit(owns(x, i) ? x[i] : null, depth + 1))
        }
        return '[' + items.join(',') + ']'
      }
      check(Object.getPrototypeOf(x) === null || Object.getPrototypeOf(x) === Object.prototype)
      const names = Object.keys(x).sort()
      check(names.length <= maxValues - count)
      add('{}')
      const items = names.map((k, i) => {
        if (i) add(',')
        check(bytes(k) <= 256)
        return add(JSON.stringify(k) + ':') + emit(x[k], depth + 1)
      })
      return '{' + items.join(',') + '}'
    }
    return emit(input, 0)
  }

  const hash = x => sha(canonical(x))
  const fingerprint = (game, entry) => hash([game, entry.schema, entry.payload])
  const revision = (game, model, save, parent, state) =>
    hash(['teleos.revision', 2, game, model, save, parent, state])
  function ancestry(game, model, entry, state) {
    const { base, lineage, saveId } = entry
    check(Array.isArray(lineage) && lineage.length <= 64 &&
      (base === null || lineage.length === 64 && digest(base)))
    let parent = base
    const previous = new Set()
    if (base) previous.add(base)
    for (const f of lineage) {
      check(digest(f))
      parent = revision(game, model, saveId, parent, f)
      check(!previous.has(parent))
      previous.add(parent)
    }
    const head = revision(game, model, saveId, parent, state)
    check(!previous.has(head) && entry.revisionId === head)
    return previous
  }
  function stamp(game, model, entry, parent) {
    const state = fingerprint(game, entry)
    let base = null, lineage = [], predecessor = null
    if (parent) {
      check(parent.saveId === entry.saveId)
      if (state === parent.state) {
        return { ...entry, base: parent.base, lineage: parent.lineage.slice(), revisionId: parent.revisionId }
      }
      base = parent.base
      lineage = [...parent.lineage, parent.state]
      if (lineage.length > 64) base = revision(game, model, entry.saveId, base, lineage.shift())
      predecessor = parent.revisionId
    }
    return { ...entry, base, lineage, revisionId: revision(game, model, entry.saveId, predecessor, state) }
  }
  function validateEntry(game, model, entry) {
    keys(entry, 'saveId slot label savedAt gameVersion schema base lineage payload revisionId')
    const { saveId, slot, label, savedAt, gameVersion, schema, payload } = entry
    check(uuid(saveId) && integer(slot, 1, model === 'shared' ? 1 : 32) && integer(schema))
    check((label === null || display(label, 64)) && (gameVersion === null || display(gameVersion, 32)))
    if (savedAt !== null) {
      check(typeof savedAt === 'string' && /^(?!0000)\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(savedAt) &&
        Number.isFinite(Date.parse(savedAt)) && new Date(savedAt).toISOString() === savedAt)
    }
    check(object(payload))
    const length = bytes(canonical(payload, 8 * MiB))
    const state = fingerprint(game, entry)
    return { state, length, previous: ancestry(game, model, entry, state) }
  }
  function signed(body, limit = packageLimit) {
    return canonical({ ...body, sha256: hash(body) }, limit)
  }
  function open(text) {
    const root = parse(text)
    keys(root, 'format version cartridgeId model entries sha256')
    const { format, version, cartridgeId, model, entries, sha256 } = root
    check(format === 'teleos.save' && version === 2, 'UNSUPPORTED')
    check(id(cartridgeId) && ['shared', 'independent'].includes(model))
    check(Array.isArray(entries) && integer(entries.length, 1, model === 'shared' ? 1 : 32))
    canonical(root)
    check(digest(sha256) && sha256 === hash({ format, version, cartridgeId, model, entries }))
    for (const entry of entries) validateEntry(cartridgeId, model, entry)
    return root
  }
  function pack(cartridgeId, model, selection) {
    const entries = selection.slice().sort((a, b) => a.slot - b.slot)
    const text = signed({ format: 'teleos.save', version: 2, cartridgeId, model, entries })
    open(text)
    return text
  }
  function exportable(game, model, entry) {
    validateEntry(game, model, entry)
    // Reserve the complete future ancestry and maximum display metadata.
    const worst = { ...entry, base: '0'.repeat(64), lineage: Array(64).fill('0'.repeat(64)),
      slot: 32, savedAt: '2000-01-01T00:00:00.000Z', label: '🌑'.repeat(64), gameVersion: '🌑'.repeat(32) }
    canonical({ format: 'teleos.save', version: 2, cartridgeId: game, model, entries: [worst], sha256: '0'.repeat(64) })
  }
  function index(text) {
    const parsed = parse(text, 256 * 1024)
    keys(parsed, 'format version members excluded sha256')
    const { format, version, members, excluded, sha256 } = parsed
    check(format === 'teleos.backup' && version === 1, 'UNSUPPORTED')
    check(Array.isArray(members) && integer(members.length, 1, 512) && Array.isArray(excluded))
    canonical(parsed, 256 * 1024)
    check(digest(sha256) && sha256 === hash({ format, version, members, excluded }))
    let total = bytes(text)
    for (const item of members) {
      keys(item, 'cartridgeId bytes sha256')
      check(id(item.cartridgeId) && integer(item.bytes, 1, packageLimit) && digest(item.sha256))
      total += item.bytes
    }
    check(total <= 2 * 1024 * MiB)
    for (const item of excluded) {
      keys(item, 'cartridgeId reason')
      check(id(item.cartridgeId) &&
        ['busy','unavailable','damaged','unsupported','game-managed','failed'].includes(item.reason))
    }
    return parsed
  }
  function backup(members, excluded) {
    const text = signed({ format: 'teleos.backup', version: 1, members, excluded }, 256 * 1024)
    index(text)
    return text
  }
  return Object.freeze({ check, keys, bytes, integer, object, owns, uuid, id, digest, display, parse, canonical,
    hash, fingerprint, revision, ancestry, stamp, validateEntry, pack, open, backup, index, exportable, signed,
    rawDigest: value => sha(value), MiB, packageLimit })
}
if (typeof module !== 'undefined') module.exports = saveCodec
