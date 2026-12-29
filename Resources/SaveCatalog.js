'use strict'

// One instance per host-selected profile. Every call runs inside a native
// transaction. Only the host invokes management commands. A cartridge sees
// the five operations in game(), after native session and origin checks.
function saveCatalog(host, codec, validator, planner) {
  const { check, keys, parse, canonical, hash, fingerprint, stamp, validateEntry, integer, display, bytes } = codec
  const registry = hash(['games', 1])
  const catalogKey = id => hash(['catalog', 1, id])
  const dataKey = (id, state) => hash(['content', id, state])
  const identity = () => {
    const value = host.uuid()
    check(codec.uuid(value), 'IO')
    return value
  }
  const encode = value => canonical(value, 64 * codec.MiB, 48, 4000000)
  function get(key) {
    const raw = host.read(key)
    if (raw == null) return null
    try {
      const obj = parse(raw, 64 * codec.MiB, 48, 4000000)
      keys(obj, 'data checksum')
      check(obj.checksum === host.sha(encode(obj.data)))
      return obj.data
    } catch { check(false, 'IO') }
  }
  function put(key, data) {
    const raw = encode({ data, checksum: host.sha(encode(data)) })
    check(host.write(key, raw) && host.read(key) === raw, 'IO')
  }
  function games() { return get(registry) || [] }
  function read(id) {
    const book = get(catalogKey(id))
    if (!book) {
      check(!games().includes(id), 'IO')
      return null
    }
    const seen = new Set()
    check(book.format === 1 && book.contract.id === id && games().includes(id) &&
      codec.uuid(book.generation) && book.slots.length >= book.contract.slots, 'IO')
    for (const [i,s] of book.slots.entries()) {
      check(codec.uuid(s.token) && ['ready','damaged','unsupported','empty'].includes(s.status), 'IO')
      check((s.status === 'ready') === !!s.record, 'IO')
      if (s.record) {
        check(s.record.slot === i + 1 && !seen.has(s.record.saveId), 'IO')
        seen.add(s.record.saveId)
      }
    }
    return book
  }
  function references(b) {
    return new Set([...b.slots, ...b.history].flatMap(s => s.record ? [s.record.state] : []))
  }
  function transaction(book, change) {
    const { id } = book.contract
    const prior = references(book)
    const operation = identity()
    const result = change(operation)
    book.generation = operation
    put(catalogKey(id), book)
    const current = references(book)
    for (const key of prior) {
      if (!current.has(key)) check(host.write(dataKey(id, key), null), 'IO')
    }
    return result
  }
  function compatible(b, c) {
    const old = b.contract
    return old.api === c.api && old.model === c.model && old.schema === c.schema && old.rules === c.rules
  }
  function ready(c, generation, allowWarning = false) {
    validator.contract(c)
    const b = read(c.id)
    check(b && compatible(b, c) && b.contract.source === c.source &&
      b.contract.slots === c.slots, 'UNSUPPORTED')
    check(generation === undefined || generation === b.generation, 'STALE')
    check(!b.warning || allowWarning, 'BUSY')
    return b
  }
  const newSlot = (status = 'empty') => ({ token: identity(), status })
  const descriptor = (s, i) => ({ slot: i + 1, status: s.status, token: s.token,
    label: s.record?.label ?? null, savedAt: s.record?.savedAt ?? null })
  const head = r => ({ saveId: r.saveId, state: r.state, base: r.base, lineage: r.lineage, revisionId: r.revisionId })
  function record(c, entry) {
    const summary = validator.validate(c, entry.payload, entry.slot)
    codec.exportable(c.id, c.model, entry)
    const state = fingerprint(c.id, entry)
    const { payload, ...meta } = entry
    const body = canonical(payload), key = dataKey(c.id, state)
    const old = host.read(key)
    if (old === null || old === undefined) check(host.write(key, body), 'IO')
    check(host.read(key) === body, 'IO')
    const players = c.model === 'shared' && Array.isArray(payload.players)
      ? payload.players.slice(0, 256).filter(p => p !== null).map((p,i) =>
        (display(p?.name, 64) ? p.name : 'Player ' + (i + 1)) +
        (integer(p?.score, 0, Number.MAX_SAFE_INTEGER) ? ' · ' + p.score + ' points' : '')) : []
    return { ...meta, state, summary, players, size: bytes(canonical(entry)), payloadBytes: bytes(body) }
  }
  function materialize(b, r) {
    const c = b.contract
    const { state, summary, players, size, payloadBytes, ...meta } = r
    const body = host.read(dataKey(c.id, state))
    check(body != null && bytes(body) === payloadBytes, 'IO')
    const entry = { ...meta, payload: parse(body, 8 * codec.MiB) }
    check(validateEntry(c.id, c.model, entry).state === state && bytes(canonical(entry)) === size, 'IO')
    validator.validate(c, entry.payload, entry.slot)
    return entry
  }
  function activate(b, r, sealed = head(r)) {
    check(!b.slots.some((s,i) => i + 1 !== r.slot && s.record?.saveId === r.saveId), 'STALE')
    const s = { ...newSlot('ready'), record: r, sealed }
    b.slots[r.slot - 1] = s
    return s
  }
  function archive(b, r, reason, pin = false) {
    materialize(b, r)
    const old = b.history.find(h => h.record.revisionId === r.revisionId)
    if (old) {
      old.sequence = ++b.sequence
      old.pinned ||= pin
      old.reasons = [...new Set([...old.reasons, reason])]
      old.record = r
    } else b.history.push({ record: r, pinned: pin, sequence: ++b.sequence, reasons: [reason] })
  }
  function expired(b) {
    const counts = new Map()
    return b.history.filter(h => !h.pinned).sort((a,b) => b.sequence - a.sequence).filter(h => {
      const id = h.record.saveId, count = (counts.get(id) || 0) + 1
      counts.set(id, count)
      return count > 10
    })
  }
  function prune(id, generation) {
    const b = read(id)
    check(b?.generation === generation, 'STALE')
    const remove = new Set(expired(b))
    if (remove.size) transaction(b, () => { b.history = b.history.filter(h => !remove.has(h)) })
    return remove.size
  }
  // Simulate retention using metadata only. Never prune during preview.
  function expiring(b, additions = [], unpin) {
    let sequence = b.sequence
    const items = new Map(b.history.map(h => [h.record.revisionId,
      { ...h, pinned: h.pinned && h.record.revisionId !== unpin }]))
    for (const { record, pinned } of additions) {
      const key = record.revisionId
      items.set(key, { record, pinned: pinned || items.get(key)?.pinned, sequence: ++sequence })
    }
    return expired({ history: [...items.values()] }).length
  }
  function space(b, extra) {
    const required = 2 * (bytes(encode(b)) + extra) + 1024 * 1024
    check(host.free() >= required, 'QUOTA')
  }

  // A receipt belongs to one installation, destination slot and ordered
  // set of keys. Keep the last row for older hosts and remember previously
  // accepted inputs even after a source switch, History cleanup or erasure.
  const scope = (c,i,names) => hash([c.source,i+1,names])
  const receipt = (origin,digest) => hash([origin,digest])
  function assess(c,b,inventory) {
    const prior = b && validator.groups(b.contract)
    return inventory.map((x,i) => {
      if (!x.key) return {...x,skip:true}
      const origin = scope(c,i,x.names || [x.key])
      const previous = b?.ledger?.[i]
      const keys = prior?.[i]
      const before = previous && (previous.scope || scope(b.contract,i,Array.isArray(keys) ? keys : keys?.keys || [previous.key]))
      const same = before === origin
      const current = same && previous.digest === x.digest
      const accepted = b?.adoptions?.[receipt(origin,x.digest)] || (current && previous.status)
      const known = accepted && (accepted === x.status || ['ready','adopted','deleted'].includes(accepted))
      const slot = b?.slots[i]
      // Games with an existing catalog may already have handled a transfer.
      // A game marker has no power to write, restore or erase an active save.
      const handled = x.status === 'deleted' || x.status === 'adopted'
      const matching = x.status === 'ready' && slot?.record?.state === fingerprint(c.id,{schema:c.schema,payload:x.payload})
      const changed = x.status === 'empty' ? same && !current :
        !known && !(b && (handled || matching && !previous))
      const copy = changed && x.status === 'ready' && !matching
      return {...x,origin,before,changed,copy,matching,skip:current && !!known && !!previous.scope}
    })
  }
  function review(c, values, inspected) {
    validator.contract(c)
    const b = read(c.id)
    check(!b || compatible(b, c), 'UNSUPPORTED')
    const inventory = assess(c,b,validator.inventory(c,values,inspected))
    const changed = inventory.filter(x => x.changed)
    const sourceChanged = !!b && b.contract.source !== c.source
    const readable = changed.filter(x => x.copy).length
    const blocked = inventory.filter(x => ['damaged','unsupported','adopted'].includes(x.status)).length
    const issues = { damaged: [], unsupported: [], recovered: [] }
    const name = i => validator.slotName(c,i+1) || 'File ' + (i+1)
    const sources = []
    inventory.forEach((x,i) => {
      if (!x.changed) return
      if (x.status === 'damaged' || x.status === 'unsupported') issues[x.status].push(name(i))
      if (x.status === 'ready' && inspected?.[i].states.includes('damaged')) issues.recovered.push(name(i))
      if (c.migration !== undefined) {
        const from = x.sourceKey ? x.sourceKey + ' (' + x.source + ')' : x.key
        const conflict = b?.slots[i]?.status
        const to = x.copy ? (b ? 'pinned History' : 'Save Data') :
          x.matching ? 'already saved' : x.status === 'empty' ? 'original removed' :
          x.status === 'deleted' ? 'previously deleted' : x.status === 'adopted' ? 'prior transfer reported, file protected' :
          x.status + (b ? '' : ', file protected')
        const keep = !b ? '' : conflict === 'ready' ? ', current save stays active' :
          conflict === 'empty' ? ', file stays empty' : ', current files unchanged'
        sources.push(from + ' → ' + name(i) + (x.label ? ' · ' + x.label : '') + ' · ' + to + keep)
      } else if (x.source) sources.push(inventory.length === 1 ? x.source : name(i) + ' · ' + x.source)
    })
    const automatic = c.migration === undefined && !b && c.schema === 1 && c.slots === inventory.length &&
      readable > 0 && readable === changed.length && !issues.recovered.length
    return { needsApproval: !!changed.length || sourceChanged, adopted: !!b, sourceChanged,
      warning: b?.warning || false, changed: changed.length, blocked, readable, issues, automatic, sources,
      managed:inventory.some(x => x.status === 'adopted' || x.status === 'deleted'),
      digest: hash([c,b?.generation ?? null,inventory.map(x =>
        [x.key,x.digest,x.marker ?? null,x.status,x.sourceKey ?? null,x.label ?? null,x.payload ? hash(x.payload) : null])]) }
  }
  function adopt(c, values, consent, inspected) {
    const preview = review(c, values, inspected)
    check(!preview.needsApproval || consent === preview.digest, 'CANCELLED')
    const prior = read(c.id)
    const inventory = assess(c,prior,validator.inventory(c, values, inspected))
    if (prior && !preview.needsApproval && inventory.every(x=>x.skip) && prior.contract.slots === c.slots &&
        prior.contract.version === c.version && prior.contract.title === c.title && prior.contract.migration === c.migration) return
    const b = prior || { format: 1, contract: c, slots: [], history: [], sequence: 0, retired: [],
      ledger: [], receipts: Object.create(null), warning: false, recovery: [] }
    space(b, inventory.reduce((n,i) => n + (i.copy ? bytes(canonical(i.payload)) : 0), 0))
    transaction(b, () => {
      if (!prior) put(registry, [...games(), c.id])
      b.contract = c
      b.adoptions ??= Object.create(null)
      b.ledger ??= []
      while (b.slots.length < c.slots) b.slots.push(newSlot())
      while (b.ledger.length < inventory.length) b.ledger.push(null)
      inventory.forEach(({key,digest,status,label,payload,sourceKey,origin,before,skip,copy}, i) => {
        if (skip) return
        const old = b.ledger[i]
        if (old) {
          b.adoptions[receipt(before,old.digest)] = old.status
          b.recovery.push(old)
        }
        const token = receipt(origin,digest)
        const ledger = {key,digest,status,scope:origin}
        if (sourceKey) ledger.source = sourceKey
        b.ledger[i] = ledger
        b.adoptions[token] = status
        if (!copy) {
          if (!prior && !['empty','deleted'].includes(status)) {
            b.slots[i] = newSlot(status === 'adopted' ? 'unsupported' : status)
          }
          return
        }
        const saveId = ledger.saveId = identity()
        const entry = stamp(c.id, c.model, { saveId, slot: i + 1, schema: c.schema, payload,
          label, savedAt: null, gameVersion: null })
        const r = record(c, entry)
        if (prior) archive(b, r, 'Changed legacy copy', true)
        else activate(b, r)
      })
    })
  }

  function game(c, request, confirmed = false) {
    const b = ready(c, undefined, true)
    const { method, slot, token } = request
    if (method === 'list') {
      keys(request, 'method')
      return b.slots.slice(0, c.slots).map(descriptor)
    }
    check(integer(slot, 1, c.slots))
    const current = b.slots[slot - 1]
    check(['empty','ready'].includes(current.status), 'UNSUPPORTED')
    if (method === 'read') {
      keys(request, 'method slot')
      return { token: current.token, entry: current.record ? materialize(b, current.record) : null }
    }
    check(current.token === token, 'STALE')
    if (method === 'erase') {
      keys(request, 'method slot token')
      check(confirmed, 'CANCELLED')
      check(current.record, 'STALE')
      return erase(b, slot)
    }
    check(method === 'write')
    keys(request, 'method slot token payload label')
    const { payload, label } = request
    check(label === null || display(label, 64))
    const saveId = current.record?.saveId || identity()
    const savedAt = host.now()
    const {labelField} = validator.presentation(c)
    const entry = stamp(c.id, c.model, { slot, saveId, savedAt,
      label: labelField ? payload[labelField] : label,
      gameVersion: display(c.version, 32) ? c.version : null, schema: c.schema, payload }, current.sealed)
    space(b, bytes(canonical(payload)))
    return transaction(b, () => {
      const saved = activate(b, record(c, entry), current.sealed ?? null)
      b.warning = false
      return { token: saved.token, saveId, savedAt }
    })
  }
  function erase(b, slot) {
    const item = b.slots[slot - 1]
    check(item?.record && item.status === 'ready', 'STALE')
    space(b, item.record.size)
    return transaction(b, () => {
      archive(b, item.record, 'Before deletion')
      b.retired.push(item.record.saveId)
      b.slots[slot - 1] = newSlot()
      return descriptor(b.slots[slot - 1], slot - 1)
    })
  }
  function warning(id, value = true) {
    const b = read(id)
    if (b && b.warning !== value) transaction(b, () => { b.warning = value })
  }

  function snapshot(id) {
    const b = read(id)
    if (!b) return null
    const sum = rows => rows.reduce((n,r) => n + (r.record?.size || 0), 0)
    return { id, title: b.contract.title, generation: b.generation, model: b.contract.model,
      capacity: b.contract.slots, version: b.contract.version, warning: b.warning,
      slots: b.slots.map(({ token, status, record }, i) => ({ slot: i + 1, token, status, record: record || null })),
      history: b.history.slice().sort((a,b) => b.sequence - a.sequence),
      activeBytes: sum(b.slots), historyBytes: sum(b.history), pinnedBytes: sum(b.history.filter(h => h.pinned)),
      cleanup: expired(b).length, damaged: b.slots.filter(s => !s.record && s.status !== 'empty').length }
  }
  // Capture only sealed heads. A failure publishing the file may leave a
  // seal, but cannot change a save, its slot, or its gameplay token.
  function exportRecords(id, generation, selection, emit) {
    const b = read(id)
    check(b && b.generation === generation && !b.warning, 'STALE')
    check(Array.isArray(selection) && selection.length > 0)
    const { model } = b.contract
    const seen = new Set(), sealing = []
    let group = [], length = 256
    function flush() {
      if (group.length) emit(codec.pack(id, model, group))
      group = []
      length = 256
    }
    for (const key of selection) {
      const s = typeof key === 'number' ? b.slots[key - 1] :
        b.history.find(h => h.record.revisionId === key)
      check(s?.record && !seen.has(s.record.revisionId), 'STALE')
      seen.add(s.record.revisionId)
      const n = s.record.size + 1
      if (group.length && (length + n > codec.packageLimit || group.length >= (model === 'shared' ? 1 : 32))) flush()
      const entry = materialize(b, s.record)
      if (group.length) {
        try { codec.pack(id, model, [...group, entry]) }
        catch { flush() } // value budget can overflow before the byte budget
      }
      group.push(entry)
      length += n
      if (typeof key === 'number' && s.sealed?.revisionId !== s.record.revisionId) {
        sealing.push(s)
      }
    }
    flush()
    if (sealing.length) transaction(b, () => { for (const s of sealing) s.sealed = head(s.record) })
  }
  function preview(c, packages, retain) {
    const b = ready(c)
    const rows = planner.candidates(c, packages, retain)
    return { digest: planner.digest(c, b, rows), generation: b.generation, rows: planner.plan(c, b, rows) }
  }

  function apply(c, prepared, choices, loadOriginal, confirmed) {
    check(confirmed && choices.length, 'CANCELLED')
    const b = ready(c, prepared.generation)
    check(planner.digest(c, b, prepared.rows) === prepared.digest, 'STALE')
    const selected = planner.selection(planner.plan(c, b, prepared.rows), choices)
    space(b, selected.reduce((n, x) => n + x.row.length + (x.row.current?.size || 0), 0))
    return transaction(b, operation => {
      const counts = { added: 0, updated: 0, archived: 0, skipped: prepared.rows.length - selected.length }
      for (const { row, action, slot, pin } of selected) {
        const original = loadOriginal(row.key)
        check(original.revisionId === row.key &&
          validateEntry(c.id, c.model, original).state === row.originalState, 'STALE')
        let { entry } = planner.normalize(c, original)
        check(entry.revisionId === row.revision && fingerprint(c.id, entry) === row.state, 'STALE')
        entry = { ...entry, label: row.label, savedAt: row.savedAt, gameVersion: row.gameVersion }
        if (action === 'archive') {
          archive(b, record(c, entry), 'Other branch', pin)
          counts.archived++
        } else {
          const outgoing = b.slots[slot - 1]
          if (action === 'add' || action === 'copy') {
            check(outgoing.status === 'empty', 'STALE')
            if (action === 'copy') entry = stamp(c.id, c.model, { ...entry, saveId: identity() })
            counts.added++
          } else {
            check(outgoing.record?.revisionId === row.current.revisionId, 'STALE')
            check(action === 'switch' ? c.model === 'shared' : outgoing.record.saveId === entry.saveId)
            archive(b, outgoing.record, action === 'switch' ? 'Before scorebook switch' : 'Before import')
            counts.updated++
          }
          activate(b, record(c, { ...entry, slot }))
        }
        if (!b.receipts[row.key]) {
          b.receipts[row.key] = { originalId: row.saveId, originalState: row.originalState,
            state: row.state, revision: row.revision, action, assigned: entry.saveId,
            resulting: entry.revisionId, operation }
        }
      }
      return { operation, counts }
    })
  }

  function manage(c, command, confirmed) {
    check(confirmed, 'CANCELLED')
    const { generation, action, slot, key } = command
    const b = ready(c, generation, action === 'acknowledge')
    if (action === 'acknowledge') return warning(c.id, false)
    if (action === 'erase') return erase(b, slot)
    if (action === 'snapshot') {
      const s = b.slots[slot - 1]
      check(s?.record, 'STALE')
      space(b, s.record.size)
      return transaction(b, () => {
        archive(b, s.record, 'Manual snapshot', !!command.pin)
        s.sealed = head(s.record)
      })
    }
    const h = b.history.find(h => h.record.revisionId === key)
    check(h, 'STALE')
    if (action === 'remove' || action === 'pin' || action === 'unpin') {
      return transaction(b, () => {
        if (action === 'remove') {
          check(!h.pinned, 'BUSY')
          b.history.splice(b.history.indexOf(h), 1)
        } else h.pinned = action === 'pin'
      })
    }
    check(integer(slot, 1, c.slots))
    const current = b.slots[slot - 1]
    let entry = materialize(b, h.record)
    check(validator.slotKind(c,slot) === validator.slotKind(c,entry.slot), 'STALE')
    const copy = action === 'copy'
    check(copy || action === 'restore' || action === 'switch')
    if (copy) {
      check(c.model === 'independent' && current.status === 'empty', 'STALE')
      entry = stamp(c.id, c.model, { ...entry, saveId: identity() })
    } else if (current.record?.saveId === entry.saveId) {
      if (current.record.state === h.record.state) return
      entry = stamp(c.id, c.model, entry, current.record)
    } else {
      check(current.status === 'empty' || (current.status === 'ready' && c.model === 'shared' && action === 'switch'),
        'STALE')
      if (b.retired.includes(entry.saveId)) entry = stamp(c.id, c.model, { ...entry, saveId: identity() })
    }
    space(b, h.record.size + (current.record?.size || 0))
    transaction(b, operation => {
      if (current.record) archive(b, current.record, 'Before restore')
      activate(b, record(c, { ...entry, slot }))
      b.recovery.push({ operation, source: key, action, resulting: entry.revisionId, assigned: entry.saveId })
    })
  }
  return Object.freeze({ games, read, ready, snapshot, review, adopt, game, warning, preview, apply,
    manage, prune, expired, expiring, exportRecords })
}
if (typeof module !== 'undefined') module.exports = saveCatalog
