'use strict'

// Validators are declarative. Compile a bounded tree of predicates, never
// paths, regular expressions or JavaScript supplied by an installed game.
function saveValidator(codec) {
  const { check, keys, bytes, integer, object, owns, canonical, parse, display, id } = codec
  const types = ['array','object','integer','number','string','boolean','null']
  const cache = new Map()
  function compile(text) {
    if (cache.has(text)) return cache.get(text)
    const schema = parse(text, 128 * 1024)
    let nodes = 0
    function build(s) {
      check(++nodes <= 4096 && object(s) && owns(s, 'type'))
      const nullable = Array.isArray(s.type)
      if (nullable) check(s.type.length === 2 && s.type.includes('null') && s.type[0] !== s.type[1])
      const type = nullable ? s.type.find(v => v !== 'null') : s.type
      check(types.includes(type))
      const allowed = ['type','const','enum']
      let accepts
      switch (type) {
        case 'object': {
          allowed.push('additionalProperties','properties','required')
          check(object(s.properties) && s.additionalProperties === false)
          const fields = new Map(Object.keys(s.properties).map(k => [k, build(s.properties[k])]))
          const required = s.required === undefined ? [] : s.required
          check(Array.isArray(required) && new Set(required).size === required.length &&
            required.every(k => fields.has(k)))
          accepts = x => object(x) && required.every(k => owns(x, k)) &&
            Object.keys(x).every(k => fields.has(k) && fields.get(k)(x[k]))
          break
        }
        case 'array': {
          allowed.push('items','minItems','maxItems')
          const item = build(s.items)
          const min = s.minItems === undefined ? 0 : s.minItems
          check(integer(min, 0) && integer(s.maxItems, min))
          accepts = x => Array.isArray(x) && integer(x.length, min, s.maxItems) && x.every(item)
          break
        }
        case 'string': {
          allowed.push('minLength','maxLength')
          const min = s.minLength === undefined ? 0 : s.minLength
          check(integer(min, 0) && integer(s.maxLength, min))
          // The codec already checks Unicode. Count scalar values only
          // when supplementary characters can occupy two code units.
          accepts = x => typeof x === 'string' && integer(
            /[\ud800-\udbff]/.test(x) ? [...x].length : x.length, min, s.maxLength)
          break
        }
        case 'number':
        case 'integer': {
          allowed.push('minimum','maximum')
          const min = s.minimum === undefined ? -Number.MAX_VALUE : s.minimum
          const max = s.maximum === undefined ? Number.MAX_VALUE : s.maximum
          check(Number.isFinite(min) && Number.isFinite(max) && min <= max)
          accepts = x => Number.isFinite(x) && x >= min && x <= max && (type === 'number' || Number.isSafeInteger(x))
          break
        }
        default: accepts = x => type === 'null' ? x === null : typeof x === 'boolean'
      }
      check(Object.keys(s).every(k => allowed.includes(k)))
      let choices = null
      if (owns(s, 'enum')) {
        check(Array.isArray(s.enum) && s.enum.length)
        choices = new Set(s.enum.map(v => canonical(v)))
        check(choices.size === s.enum.length)
      }
      const constant = owns(s, 'const') ? canonical(s.const) : undefined
      return x => ((nullable && x === null) || accepts(x)) &&
        (!choices || choices.has(canonical(x))) && (constant === undefined || canonical(x) === constant)
    }
    check(schema.type === 'object')
    const accepts = build(schema)
    if (cache.size >= 32) cache.delete(cache.keys().next().value)
    cache.set(text, accepts)
    return accepts
  }
  function contract(c) {
    check(object(c) && id(c.id) && c.api === 1 && ['independent','shared'].includes(c.model) &&
      integer(c.slots, 1, c.model === 'shared' ? 1 : 32) && integer(c.schema), 'UNSUPPORTED')
    compile(c.rules)
    if (c.migration !== undefined) migration(c.migration,c.slots)
    return c
  }

  const legacy = (typeof require === 'function' ? require('./SaveLegacy.js') : saveLegacy)(codec)
  const quantity = (n, noun) => n + ' ' + noun + (n === 1 ? '' : 's')
  function validate(c, payload, slot) {
    check(compile(c.rules)(payload))
    const summary = legacy.validate(c,payload,slot)
    if (summary !== undefined) return summary
    if (c.model === 'shared' && Array.isArray(payload.players)) {
      const unlocks = Array.isArray(payload.unlocks) ? ' · ' + quantity(payload.unlocks.length,'unlock') : ''
      return quantity(payload.players.length,'player') + unlocks
    }
    return 'Schema ' + c.schema + ' · ' + bytes(canonical(payload)) + ' bytes'
  }

  // An optional, bounded data declaration, independent of the payload
  // schema. Slot numbers are explicit so a cartridge can migrate a subset.
  function migration(text, slots) {
    check(integer(slots,1,32))
    const declaration = parse(text,32*1024,6,1024,128)
    keys(declaration,'version slots')
    check(declaration.version === 1,'UNSUPPORTED')
    check(Array.isArray(declaration.slots) && integer(declaration.slots.length,1,slots))
    const seen = new Set()
    const result = Array.from({length:slots}, () => ({keys:[]}))
    function literal(key) {
      check(typeof key === 'string' && /^[A-Za-z0-9_.:-]{1,128}$/.test(key) && !seen.has(key))
      seen.add(key)
    }
    const field = s => typeof s === 'string' && /^[A-Za-z_][A-Za-z0-9_]{0,31}$/.test(s)
    for (const row of declaration.slots) {
      check(object(row))
      keys(row,'slot keys maxBytes versions' + (owns(row,'wrapped') ? ' wrapped' : '') +
        (owns(row,'receipt') ? ' receipt' : '') + (owns(row,'labels') ? ' labels' : ''))
      check(integer(row.slot,1,slots) && !result[row.slot-1].keys.length)
      check(Array.isArray(row.keys) && integer(row.keys.length,1,4))
      row.keys.forEach(literal)
      if (owns(row,'labels')) check(Array.isArray(row.labels) && row.labels.length === row.keys.length &&
        row.labels.every(s => display(s,32)))
      if (owns(row,'receipt')) literal(row.receipt)
      if (owns(row,'wrapped')) check(field(row.wrapped))
      check(integer(row.maxBytes,1,8*codec.MiB))
      check(object(row.versions) && integer(Object.keys(row.versions).length,1,4))
      for (const name of Object.keys(row.versions)) check(field(name) && integer(row.versions[name],0))
      result[row.slot-1] = row
    }
    return result
  }
  function sources(c) {
    return c.migration === undefined ? legacy.sources(c) : migration(c.migration,c.slots)
  }
  function groups(c) {
    return sources(c)?.map(row => row.receipt ? {keys:row.keys,receipt:row.receipt} : row.keys) ?? null
  }

  // Scope and syntax come from the installed declaration, never from a
  // decoder. A future version in ANY copy protects the entire slot.
  function inspect(text, row) {
    if (text === null) return 'empty'
    check(typeof text === 'string')
    try {
      const raw = parse(text,row.maxBytes)
      function versions(doc) {
        check(object(doc))
        for (const field of Object.keys(row.versions)) {
          if (!owns(doc,field)) continue // Older formats can predate this field.
          check(Number.isSafeInteger(doc[field]) && doc[field] >= 0)
          check(doc[field] <= row.versions[field],'UNSUPPORTED')
        }
      }
      versions(raw)
      if (row.wrapped && owns(raw,row.wrapped)) versions(parse(raw[row.wrapped],row.maxBytes))
      return 'ok'
    } catch (e) { return e.code === 'UNSUPPORTED' ? 'unsupported' : 'damaged' }
  }
  function probe(c, values) {
    const list = sources(c)
    check(list && Array.isArray(values) && values.length === list.length)
    return list.map((row,i) => {
      const names = row.keys, input = values[i]
      check(Array.isArray(input) && input.length === names.length + (row.receipt ? 1 : 0))
      const raw = input.slice(0,names.length)
      const receipt = row.receipt ? input[names.length] : null
      check(receipt === null || typeof receipt === 'string' && bytes(receipt) <= 4096)
      const states = raw.map(text => inspect(text,row))
      const digest = raw.every(x => x === null) ? null :
        codec.hash(raw.map(x => x === null ? null : codec.rawDigest(x)))
      return {key:names[0] ?? null, names, digest, states, labels:row.labels,
        marker:receipt === null ? null : codec.rawDigest(receipt)}
    })
  }

  function proposals(c, inspected, values) {
    check(inspected && inspected.length === values.length)
    return inspected.map(({key,names,digest,states,labels,marker},i) => {
      const result = values[i]
      const base = {key,names,digest,marker}
      if (states.includes('unsupported') || !states.includes('ok')) {
        check(result === null)
        return {...base,status:states.includes('unsupported') ? 'unsupported' : digest ? 'damaged' : 'empty'}
      }
      if (object(result) && owns(result,'status')) {
        keys(result,'status')
        check(['damaged','unsupported'].includes(result.status) ||
          marker && ['adopted','deleted'].includes(result.status))
        return {...base,status:result.status}
      }
      keys(result,'index label payload')
      const {index,label,payload} = result
      check(integer(index,0,states.length-1) && states[index] === 'ok' && display(label,64))
      try {
        validate(c,payload,i+1)
        check(bytes(canonical(payload)) <= 8 * codec.MiB)
      } catch {
        return {...base,status:'damaged'}
      }
      const source = labels?.[index] || (index ? 'Backup ' + index : 'Primary')
      return {...base,status:'ready',label,payload,source,sourceKey:names[index]}
    })
  }

  function inventory(c, values, inspected) {
    check(Array.isArray(values))
    if (sources(c)) return proposals(c,inspected,values)
    return legacy.directInventory(c,values,validate)
  }

  return Object.freeze({ compile, contract, validate, inventory, migration, groups, probe,
    direct:legacy.direct, migratePilot:legacy.migratePilot, slotKind:legacy.slotKind,
    slotName:legacy.slotName, presentation:legacy.presentation })
}
if (typeof module !== 'undefined') module.exports = saveValidator
