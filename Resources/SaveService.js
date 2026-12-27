'use strict'

// Trusted host entry point. Each operation executes synchronously inside
// the native profile transaction. The renderer can only send "message".
function saveService(host) {
  const codec = (typeof require === 'function' ? require('./SaveCodec.js') : saveCodec)(host.sha)
  const validator = (typeof require === 'function' ? require('./SaveValidator.js') : saveValidator)(codec)
  const planner = (typeof require === 'function' ? require('./SavePlanner.js') : savePlanner)(codec, validator)
  const db = (typeof require === 'function' ? require('./SaveCatalog.js') : saveCatalog)(host,codec,validator,planner)
  const { check, parse, keys } = codec
  const sessions = new Map()
  const busy = id => [...sessions.values()].some(s => s.id === id)
  let desk
  function find(session) {
    const state = sessions.get(session)
    check(state, 'STALE')
    return state
  }
  function input(state, text) {
    const envelope = parse(text, 64 * codec.MiB, 36, 2000010, 8 * codec.MiB)
    keys(envelope, 'session request')
    check(envelope.session === state.session && state.c, 'STALE')
    const { request } = envelope
    check(codec.object(request))
    if (!['groups','probe','inventory','adopt'].includes(request.method)) {
      check(text.length <= codec.packageLimit && codec.bytes(text) <= codec.packageLimit)
      check(state.adopted,'BUSY')
    }
    return request
  }
  function write(state, request, final) {
    const { c, chains } = state
    const { slot, token } = request
    const chain = chains.get(slot)
    if (final && chain?.predecessors.includes(token)) request.token = chain.tip
    const ack = db.game(c,request)
    const predecessors = chain?.id === ack.saveId && chain.tip === request.token
      ? chain.predecessors.slice(-63) : []
    predecessors.push(request.token)
    chains.set(slot,{ id:ack.saveId, predecessors, tip:ack.token })
    return ack
  }
  function message(state, text, confirmed) {
    check(state.phase === 'live', 'BUSY')
    const request = input(state,text)
    const { c } = state
    if (request.method === 'groups' || request.method === 'probe') {
      check(!state.adopted && !state.legacy && validator.groups(c), 'UNSUPPORTED')
      if (request.method === 'groups') {
        keys(request,'method')
        return { value: validator.groups(c) }
      }
      keys(request,'method values')
      state.inspected = validator.probe(c,request.values)
      return { value:state.inspected.map(x => x.states) }
    }
    if (request.method === 'inventory' || request.method === 'adopt') {
      keys(request,'method values')
      check(!state.adopted && !state.legacy, 'STALE')
      const info = db.review(c,request.values,state.inspected)
      if (request.method === 'inventory') {
        if (info.needsApproval && !confirmed) {
          return { ask: 'adopt', info, title: info.adopted ? 'Review this installation' : 'Use Save Data?',
            reason: info.readable + ' readable · ' + info.blocked + ' protected · ' + info.changed + ' changed. ' +
              (info.sources.length ? info.sources.join(' · ') + '. ' : '') +
              (validator.slotKind(c,4) === 'calendar' ?
                'Mindfulness dates and activities are separate calendar files included in Back Up All Saves. ' : '') +
              (info.sourceChanged ? 'Only continue if you trust this replacement game. It can read your saves. ' : '') +
              (info.adopted ? 'Keep changes to old files as pinned copies in History. ' :
                'New progress will use Save Data. Cancel keeps the original files active. ') +
              'Original files stay in place. Older versions may show outdated progress.', accept:'Continue' }
        }
        state.consent = info.digest
      } else {
        check(state.consent && info.digest === state.consent,'STALE')
        db.adopt(c, request.values, state.consent, state.inspected)
        state.adopted = true
      }
      delete state.inspected
      return { value: true }
    }
    if (request.method === 'write') return { value:write(state, request,false) }
    if (request.method === 'erase') {
      keys(request,'method slot token')
      const current = db.game(c,{method:'list'})[request.slot - 1]
      check(current && current.token === request.token && current.status === 'ready','STALE')
      if (!confirmed) {
        const b = db.ready(c,undefined,true)
        const count = db.expiring(b,[{record:b.slots[request.slot - 1].record}])
        return { ask:'erase', title:c.model === 'shared' ? 'Remove the entire scorebook?' :
          'Remove File ' + String(request.slot).padStart(2,'0') + '?',
          reason:(current.label || c.title) + ' will leave play. Keep the last version in Save History. ' +
            (count ? count + ' old unpinned versions will expire.' : 'No other file will be removed.'),
          accept:'Remove' }
      }
    }
    const value = db.game(c,request,confirmed)
    if (request.method === 'erase') state.chains.delete(request.slot)
    return { value, cleanup:request.method === 'erase' ? state.id : null }
  }

  function run(command) {
    const { op, c, id, session } = command
    switch (op) {
      case 'validate': validator.compile(command.rules); return true
      case 'snapshot': return db.snapshot(id)
      case 'games': return db.games()
      case 'begin': {
        check(!busy(id) && !sessions.has(session), 'BUSY')
        check(codec.uuid(session),'INVALID')
        if (c) {
          validator.contract(c)
          check(c.id === id,'INVALID')
          const prev = db.read(id)
          if (prev) check(prev.contract.api === c.api && prev.contract.model === c.model &&
            prev.contract.rules === c.rules && prev.contract.schema === c.schema,'UNSUPPORTED')
        } else check(!db.read(id), 'DOWNGRADE')
        sessions.set(session,{ id,c,session,phase:'live',chains:new Map() })
        return true
      }
      case 'message': return message(find(session), command.text, command.confirmed === true)
      case 'cancel': {
        const state = find(session)
        if (command.legacy && !state.adopted && !db.read(state.id)) {
          state.legacy = true
          return { error:'LEGACY' }
        }
        return { error:'CANCELLED' }
      }
      case 'freeze': {
        const state = find(session)
        check(state.phase === 'live','BUSY')
        state.phase = 'draining'
        return !!state.c && !!state.adopted
      }
      case 'checkpoint': {
        const state = find(session)
        check(state.phase === 'draining','BUSY')
        state.phase = 'suspended'
        if (command.text != null) {
          const request = input(state,command.text)
          check(request.method === 'write')
          write(state, request,true)
        }
        return true
      }
      case 'failure': {
        const state = find(session)
        if (state.phase === 'draining') state.phase = 'suspended'
        if (state.adopted) db.warning(state.id)
        return true
      }
      case 'resume': {
        const state = find(session)
        check(state.phase === 'suspended','BUSY')
        state.chains.clear()
        state.phase = 'live'
        return true
      }
      case 'end': {
        const state = find(session)
        sessions.delete(session)
        if (command.crash && state.adopted) db.warning(state.id)
        return true
      }
      case 'prune': {
        const b = db.read(id)
        return b ? db.prune(id,command.generation || b.generation) : 0
      }
      case 'gallery': return (typeof require === 'function' ? require('./SaveGallery.js') : saveGallery)(codec,command)
      case 'desk': {
        if (!desk) desk = (typeof require === 'function' ? require('./SaveDesk.js') : saveDesk)(
          host,codec,validator,planner,db,busy)
        return desk(command)
      }
      default: check(false)
    }
  }
  return run
}
if (typeof module !== 'undefined') module.exports = saveService
