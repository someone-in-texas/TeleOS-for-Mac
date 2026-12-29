'use strict'

// Compare every candidate with one frozen catalog, never with the results
// of earlier rows in a file. Inputs have already passed envelope checks.
function savePlanner(codec, validator, conversions = []) {
  const { check, canonical, parse, validateEntry, fingerprint, stamp, ancestry, hash } = codec
  function normalize(c, original) {
    let entry = original
    while (entry.schema < c.schema) {
      const step = conversions.find(s => s.id === c.id && s.from === entry.schema && s.to <= c.schema)
      check(step && step.to > step.from, 'UNSUPPORTED')
      const source = { ...c, schema: step.from, rules: step.before }
      validator.validate(source, entry.payload, entry.slot)
      const migrated = step.convert(parse(canonical(entry.payload)))
      const parent = { ...entry, state: fingerprint(c.id, entry) }
      entry = stamp(c.id, c.model, { ...entry, schema: step.to, payload: migrated }, parent)
      validator.validate({ ...c, schema: step.to, rules: step.after }, entry.payload, entry.slot)
      codec.exportable(c.id, c.model, entry)
    }
    check(entry.schema === c.schema, 'UNSUPPORTED')
    return { entry, summary: validator.validate(c, entry.payload, entry.slot) }
  }

  // Accept a stream of verified members so multi-cartridge backups need
  // never be materialized as a single string. Store only metadata in plans.
  function candidates(c, packages, retain) {
    const unique = new Map()
    for (const pkg of packages) {
      check(pkg.cartridgeId === c.id && pkg.model === c.model)
      for (const original of pkg.entries) {
        const key = original.revisionId
        const old = unique.get(key)
        if (old) {
          old.count++
          if (old.role !== validator.slotKind(c,original.slot)) old.disabled = 'Invalid file type'
          old.sources.push(pkg.sha256)
          if (old.sourceSlot !== original.slot) old.sourceSlot = null
          for (const field of ['label','savedAt','gameVersion']) {
            if (field === 'label' && validator.presentation(c).labelField && !old.disabled) continue
            if (old[field] !== original[field]) old[field] = null
          }
          continue
        }
        const { saveId, slot: sourceSlot, label, savedAt, gameVersion } = original
        const row = { key, saveId, sourceSlot, label, savedAt, gameVersion, count: 1, sources: [pkg.sha256],
          role: validator.slotKind(c,sourceSlot), originalState: fingerprint(c.id, original), originalSchema: original.schema }
        unique.set(key, row)
        try {
          const { entry, summary } = normalize(c, original)
          const { state, length, previous } = validateEntry(c.id, c.model, entry)
          Object.assign(row, { state, summary, length, revision: entry.revisionId, previous: [...previous] })
          const field = validator.presentation(c).labelField
          if (field) row.label = entry.payload[field]
        } catch (error) {
          row.disabled = error.code === 'UNSUPPORTED' ? 'Unsupported save version' : 'Invalid game data'
          continue
        }
        retain?.(original)
      }
    }
    return [...unique.values()].sort((a,b) => a.key < b.key ? -1 : a.key > b.key ? 1 : 0)
  }

  function plan(c, book, rows) {
    const shared = c.model === 'shared'
    const occupied = book.slots.flatMap((s, i) => s.record ? [{ ...s.record, slot: i + 1 }] : [])
    const empty = book.slots.flatMap((s, i) => i < c.slots && s.status === 'empty' ? [i + 1] : [])
    const local = new Map(occupied.map(r => [r.saveId, r]))
    const groups = new Map(), preferred = new Map()
    for (const r of rows) {
      if (r.disabled) continue
      if (!groups.has(r.saveId)) groups.set(r.saveId, [])
      groups.get(r.saveId).push(r)
      if (empty.includes(r.sourceSlot) && !local.has(r.saveId)) {
        preferred.set(r.sourceSlot, (preferred.get(r.sourceSlot) || 0) + 1)
      }
    }
    const tips = new Map()
    for (const [id, series] of groups) {
      const parents = new Set(series.flatMap(r => r.previous))
      tips.set(id, series.filter(r => !parents.has(r.revision)))
    }
    return rows.map(r => {
      const free = empty.filter(n => validator.slotKind(c,n) === (r.role ?? null))
      const current = local.get(r.saveId)
      const same = occupied.find(o => o.state === r.state)
      const receipt = book.receipts[r.key]
      const previousCopy = receipt && local.get(receipt.assigned)
      const result = (kind, actions = [], suggested = null, target = current) =>
        ({ ...r, current: target || null, kind, actions, free, suggested })
      if (r.disabled) return result(r.disabled)
      if (r.role && ((current && validator.slotKind(c,current.slot) !== r.role) ||
          groups.get(r.saveId).some(x => x.role !== r.role) ||
          book.history.some(h => h.record.saveId === r.saveId && validator.slotKind(c,h.record.slot) !== r.role)))
        return result('Different file type')
      if (current?.state === r.state || previousCopy?.state === r.state) {
        return result('Already here', [], null, current || previousCopy)
      }
      const archived = book.history.some(h => h.record.revisionId === r.revision)
      if (receipt || archived) return result('Previously imported', archived ? [] : ['archive'])
      const copy = !shared && free.length ? ['copy'] : []
      if (book.retired.includes(r.saveId)) return result('Retired save', [...copy,'archive'])
      const heads = tips.get(r.saveId)
      if (!heads.includes(r)) return result('Earlier in this selection', ['archive'])
      const contested = heads.length > 1
      if (current) {
        if (current.slot > c.slots || book.slots[current.slot - 1].status !== 'ready') {
          return result('Protected file', ['archive'])
        }
        const ancestors = ancestry(c.id, c.model, current, current.state)
        if (ancestors.has(r.revision) || ancestors.has(r.key)) return result('Older version', ['archive'])
        if (r.previous.includes(current.revisionId)) {
          return result(contested ? 'Choose a branch' : 'Update existing save',
            ['advance', 'archive', ...copy], contested ? null : { action: 'advance', slot: current.slot })
        }
        if (r.previous.some(parent => ancestors.has(parent))) {
          return result('Different progress', ['archive', ...copy, 'incoming'])
        }
        return result('Cannot verify continuation', ['archive', ...copy])
      }
      if (shared && occupied.length) return result('Keep current scorebook', ['archive','switch'], null, occupied[0])
      if (!free.length) return result('No empty files', ['archive'])
      if (same && !shared) return result('Same progress, different save', ['add','archive'], null, same)
      const sameName = r.label && occupied.some(o => o.label === r.label)
      const chosen = !contested && !sameName && preferred.get(r.sourceSlot) === 1
      return result(contested ? 'Choose a branch' : chosen ? 'Add save' : 'Choose empty file',
        ['add','archive'], chosen ? { action: 'add', slot: r.sourceSlot } : null)
    })
  }
  function selection(plan, choices) {
    const used = new Set(), identities = new Set(), selected = new Set()
    const lookup = new Map(plan.map(row => [row.key,row]))
    return choices.map(({ key, action, slot, pin }) => {
      const row = lookup.get(key)
      check(row && !selected.has(key) && row.actions.includes(action), 'STALE')
      selected.add(key)
      if (action !== 'archive') {
        check(!used.has(slot) && !identities.has(row.saveId), 'STALE')
        if (action === 'add' || action === 'copy') check(row.free.includes(slot), 'STALE')
        else check(slot === row.current?.slot, 'STALE')
        used.add(slot)
        identities.add(row.saveId)
      }
      return { row, action, slot, pin: pin === true }
    })
  }
  const digest = (c, book, rows) => hash([c.id, c.model, c.schema, c.slots, c.source, hash(c.rules),
    book.generation, rows.map(r => [r.key, r.sources.slice().sort()])])
  return Object.freeze({ normalize, candidates, plan, selection, digest })
}
if (typeof module !== 'undefined') module.exports = savePlanner
