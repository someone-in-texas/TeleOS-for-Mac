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
  function adoptionPrompt(c, info) {
    const { damaged, unsupported, recovered } = info.issues
    const reason = []
    if (info.sourceChanged) reason.push('Only continue if you trust this replacement game. It can read your saves.')
    const names = rows => c.migration && rows.length > 4 ? rows.length + ' files' : rows.join(', ')
    if (damaged.length) reason.push(names(damaged) + ' may be damaged.')
    if (unsupported.length) reason.push(names(unsupported) +
      (unsupported.length === 1 ? ' uses' : ' use') + ' a format this version cannot read.')
    if (!info.adopted && info.blocked) reason.push(info.blocked === 1 ?
      'New saves cannot use that slot.' : 'New saves cannot use those slots.')
    if (recovered.length) reason.push('TeleOS could only read some copies of ' + names(recovered) + '.')
    if (info.adopted) {
      if (info.changed) reason.push('The original files changed. Your current saves will stay active.')
      if (info.readable) reason.push('Continue keeps the readable changes as pinned copies in History.')
    } else {
      if (info.readable) reason.push('Continue copies ' + info.readable +
        (info.readable === 1 ? ' readable file' : ' readable files') + ' into Save Data.')
      else reason.push('No files can be imported. Continue uses Save Data for new progress.')
      reason.push(info.managed ? 'Cancel leaves Save Data unchanged.' : 'Cancel keeps using the original files.')
    }
    const declared = c.migration !== undefined
    if (!declared && info.sources.length) reason.push(info.sources.join(' · ') + '.')
    const notice = validator.presentation(c).adoption
    if (notice) reason.push(notice)
    if (info.changed) reason.push('Original files stay in place. Older versions may show outdated progress.')
    const title = info.sourceChanged ? 'Review this installation' : 'Review saved progress'
    const summary = reason.join(' ')
    const prompt = { ask:'adopt', info, title, reason:summary, accept:'Continue' }
    if (declared && info.sources.length) {
      // Each native dialog needs to fit a small window. No intermediate
      // page grants consent or changes any data, even for 32 long keys.
      prompt.reason += '\n\n' + info.sources.join('\n')
      const pages = [summary]
      let rows = 0
      for (const line of info.sources) {
        const last = pages.length - 1
        if (rows >= 5 || pages[last].length + line.length + 2 > 640) {
          pages.push(line)
          rows = 1
        } else {
          pages[last] += (rows++ ? '\n' : '\n\n') + line
        }
      }
      if (pages.length > 1) prompt.pages = pages.map((reason,i) => ({
        title:title + ' (' + (i+1) + ' of ' + pages.length + ')',
        reason, accept:i+1 === pages.length ? 'Continue' : 'Next'
      }))
    }
    return prompt
  }
  function message(state, text, confirmed) {
    check(state.phase === 'live', 'BUSY')
    const request = input(state,text)
    const { c } = state
    if (request.method === 'groups' || request.method === 'probe') {
      check(!state.adopted && !state.legacy, 'UNSUPPORTED')
      if (request.method === 'groups') {
        keys(request,'method')
        return { value: validator.groups(c) ?? validator.direct(c) }
      }
      keys(request,'method values')
      delete state.inspected
      state.inspected = validator.probe(c,request.values)
      return { value:state.inspected.map(x => x.states) }
    }
    if (request.method === 'inventory' || request.method === 'adopt') {
      keys(request,'method values')
      check(!state.adopted && !state.legacy, 'STALE')
      const info = db.review(c,request.values,state.inspected)
      if (request.method === 'inventory') {
        delete state.consent
        if (info.needsApproval && !info.automatic && !confirmed) {
          state.review = info.digest
          state.managed = info.managed
          return adoptionPrompt(c,info)
        }
        if (state.review || info.needsApproval && !info.automatic) {
          check(confirmed && state.review === info.digest,'STALE')
        }
        delete state.review
        state.consent = info.digest
      } else {
        check(state.consent && info.digest === state.consent,'STALE')
        // The game can change on disk while a native review is open.
        if (c.migration !== undefined && info.needsApproval && host.currentSource)
          check(host.currentSource(),'STALE')
        db.adopt(c, request.values, state.consent, state.inspected)
        state.adopted = true
      }
      delete state.inspected
      if (state.adopted && info.automatic) return { value:true, imported:info.readable }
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
        delete state.review
        delete state.consent
        delete state.inspected
        if (command.legacy && !state.managed && !state.adopted && !db.read(state.id)) {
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
