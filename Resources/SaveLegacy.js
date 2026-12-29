'use strict'

// Frozen compatibility for packages shipped before declarations were
// available. Keep the original semantic checks on writes, imports and
// restores, including when an updated cartridge declares its sources.
// Do not register new games here. The migration path accepts data only.
function saveLegacy(codec) {
  const { check, keys, integer, object, owns, canonical, parse, display } = codec
  const splitstone = 'games.splitstone', soccer = 'games.soccer-breaker'
  const lantern = 'games.lantern-isles', sustain = 'games.sustain'
  const comet = 'teleos.comet-run'
  const courses = [[90,0],[105,0],[100,5],[110,1],[120,1],[130,6],[125,2],
    [135,2],[140,3],[150,3],[155,4],[165,4],[210,0],[240,0]]
  const oldOrder = [0,1,3,4,6,7,8,9,10,11,12,13]
  function validDay(n) {
    const d = String(n)
    const value = d.slice(0,4) + '-' + d.slice(4,6) + '-' + d.slice(6,8)
    return d.length === 8 && Number.isFinite(Date.parse(value)) && new Date(value).toISOString().startsWith(value)
  }
  const quantity = (n, noun) => n + ' ' + noun + (n === 1 ? '' : 's')
  function pilot(p) {
    check(display(p.name, 14) && p.name.length <= 14 && p.circuit === 2)
    check(!p.daily || validDay(p.daily.day))
    function replay(g) {
      if (g) check(g.lanes.length === g.scores.length && g.lanes.length <= 1201)
    }
    p.ghosts.forEach(replay)
    const r = p.live
    if (r) {
      const [duration, world] = courses[r.level]
      check(r.seconds === duration && r.t < duration && !r.finished && r.kind === 'tour' &&
        r.pilots.length === 1 && r.maxHP === r.specs.hull + 5 && r.pilots[0].hp <= r.maxHP &&
        r.startWorld === world && r.world === (world + r.sector) % 7 && validDay(r.date))
      check(!r.layout || r.layout === 2)
      check(r.rows.every(row => owns(row, 'gap') === owns(row, 'half')))
      replay(r.trace)
    }
    const stars = p.wins.reduce((n, v) => n + (v & 1) + ((v >> 1) & 1) + ((v >> 2) & 1), 0)
    return stars + '/42 stars · ' + quantity(p.credits,'credit') +
      (r ? ' · Course ' + (r.level + 1) + ' at ' + Math.floor(r.t) + 's' : '')
  }

  function migratePilot(text) {
    const p = parse(text, 8 * codec.MiB)
    check(object(p))
    if (owns(p, 'circuit')) check(p.circuit === 2, 'UNSUPPORTED')
    p.ghosts ??= []
    p.showGhost ??= true
    if (!owns(p, 'circuit')) {
      check(Array.isArray(p.wins))
      p.openThrough = oldOrder[Math.min(oldOrder.length - 1, p.wins.filter(mask => mask & 1).length)]
      for (const key of ['wins', 'best', 'ghosts']) {
        const old = p[key]
        check(Array.isArray(old) && old.length <= oldOrder.length)
        p[key] = []
        oldOrder.forEach((at, i) => { if (old[i] != null) p[key][at] = old[i] })
      }
      if (p.live) {
        check(integer(p.live.level, 0, 11))
        p.live.level = oldOrder[p.live.level]
        p.openThrough = Math.max(p.live.level, p.openThrough)
      }
      p.circuit = 2
    }
    return parse(canonical(p))
  }

  function unique(list) { check(new Set(list).size === list.length) }
  function campaign(p) {
    check(display(p.name,14) && p.reached.includes(p.node))
    for (const list of [p.reached,p.cleared,p.bars]) unique(list)
    check(!p.world || (p.world.id === p.node && p.world.rocks.every((r,i) => r.id === i)))
    check(p.party.every((member,i) => member.id === i && display(member.name,9)))
    for (const member of p.party) unique(member.perks)
    for (const key of Object.keys(p.lamps)) check(p.cleared.includes(key))
    for (const card of Object.values(p.club.cards)) check(card.history.length + card.redo.length <= 256 &&
      (!card.clean || (card.best > 0 && card.clean >= card.best)))
    return quantity(p.cleared.length,'room') + ' cleared · ' + p.xp + ' XP' + (p.route ? ' · ' + p.route : '')
  }

  // The two independent series cannot overwrite one another. The slot is
  // a placement hint, while the validated payload determines file type.
  function slotKind(c,n) {
    if (c.id !== lantern || (c.schema ?? c.c?.schema ?? 1) !== 1) return null
    return n >= 1 && n <= 3 ? 'journey' : n >= 4 && n <= 6 ? 'calendar' : 'invalid'
  }
  function slotName(c,n) {
    const role = slotKind(c,n)
    if (!role || role === 'invalid') return null
    return ['Willow','Alder','Birch'][(n-1)%3] + (role === 'calendar' ? ' Calendar' : ' Journey')
  }
  function calendar(p) {
    let previous = '', total = 0
    for (const day of p.days) {
      const stamp = day.date.split('-').join('')
      check(day.date > previous && /^\d{4}-\d\d-\d\d$/.test(day.date) && validDay(stamp))
      unique(day.activities)
      previous = day.date
      total += day.activities.length
    }
    return p.days.length + (p.days.length === 1 ? ' day' : ' days') + ' · ' + total +
      (total === 1 ? ' activity' : ' activities') + (previous ? ' · Latest ' + previous : '')
  }
  function journey(p) {
    unique(p.visited)
    unique(p.done)
    check(p.visited.includes(p.chapter) && p.done.every(k => p.visited.includes(k)))
    check(p.replay === null || (p.replay === p.chapter && p.done.includes(p.replay)))
    check(!p.visit || (p.mode === 'walk' && p.bookmark === null))
    return quantity(p.done.length,'chapter') + ' complete · ' + quantity(Object.keys(p.puzzles).length,'puzzle board')
  }

  function cassette(p) {
    const modes = [['walk','piano','scope','duet'],['walk','piano','scope','duet'],
      ['walk','piano','scope','duet'],['walk','piano','scope','duet','echo','coda','exit'],
      ['turn'],['wide','foot','chord','credits']]
    function walk(w) {
      const h = w.history, count = w.tapCount, done = w.taps.length === count
      const ordered = (a,limit) => a.every((v,i) => v <= limit && (!i || v >= a[i-1]))
      const end = w.t + .001
      check(w.pos.local < 256 && modes[w.part].includes(w.mode) &&
        w.age === (w.part === 5 ? (w.mode === 'wide' ? 3 : 0) : Math.min(3,w.part)))
      check(w.chapterT <= end && w.roomT <= end && (w.mode === 'coda' || w.modeT <= end))
      check(w.taps.length <= count && ordered(w.taps,end) && (!w.taps.length || w.tape) &&
        (!w.noteCount || done) && (!w.part || (done && w.noteCount)))
      check(h.knocks.length === (done ? count-1 : 0) &&
        h.knocks.every((v,i) => Math.abs(w.taps[i+1]-w.taps[i]-v) <= .001))
      check((h.kept === undefined || h.kept <= h.keys.length) && w.echoCount <= count &&
        (!w.echoPlan.length || w.echoPlan.length === count) && ordered(w.echoPlan,Infinity))
      check(w.draftKeys.length === (w.retaking === 'play' ? w.draft.length : 0) && ordered(w.draft,end))
      check(w.retaking ? w.mode === 'piano' && w.age === 0 && w.tape &&
        (w.retaking === 'play' ? done : w.draft.length <= 5) : !w.draft.length)
      check(w.selected < h.traces.length && w.heardMoments.every(i=>i<h.traces.length))
      check(h.traces.every(r=>!owns(r,'house') || r.house && r.kind === 'look' && r.place === 'ridge'))
      check(!w.onBench || (!w.inside && w.mode === 'walk'))
      check(!w.onBed || (w.inside === 'motel' && w.mode === 'walk'))
      check(w.mode !== 'scope' || w.inside === 'observatory')
      if (w.inside) {
        const x = w.pos.segment*256+w.pos.local
        check(x >= 24 && x <= 601 && w.part < 4 && (w.mode === 'walk' || w.mode === 'scope'))
      }
      if (w.sequenceTime !== -1) check(w.sequenceTime >= 0 && w.sequenceTime <= end &&
        !w.reached && w.opened && w.angle === 1 && (w.mode === 'turn' || w.mode === 'wide'))
    }
    walk(p.story)
    if (p.first) { walk(p.first); check(p.first.mode === 'credits') }
    // No chapter count, elapsed time or later story details in Settings.
    return p.first ? 'Current walk · First recording preserved' : 'Current walk'
  }

  // The shared book contains active references as well as immutable score
  // credits for people who have since left the club. Only the latter may
  // refer to retired IDs. The schema fixes the campaign and layout table.
  function scoreBook(book) {
    const players = new Map()
    const playerID = id => /^player[1-9][0-9]*$/.test(id) && Number(id.slice(6)) <= book.serial
    function each(rows, use) {
      let last = ''
      for (const {key,value} of rows) {
        check(key > last && /^[a-z0-9][a-z0-9.-]*$/.test(key) &&
          key !== 'constructor' && key !== 'prototype')
        last = key
        if (use) use(value,key)
      }
    }
    function safe(v) {
      if (typeof v === 'string') check(!v.includes('<'))
      if (v && typeof v === 'object') for (const key of Object.keys(v)) {
        check(!['__proto__','constructor','prototype'].includes(key))
        safe(v[key])
      }
    }
    function stamp(s) { check(validDay(s.date.replace(/-/g,''))) }
    function picture(r, image, layout) {
      if (!image) return
      const g = parse(image.model,codec.MiB)
      check(object(g) && canonical(g) === image.model && object(g.map) && object(g.ball))
      safe(g)
      const m = g.map, b = g.ball
      check(!g.trial && !g.level && g.done === null && typeof g.started === 'boolean' &&
        image.id === r.room && String(image.version) === layout[2] &&
        m.w === Number(layout[3]) && m.h === Number(layout[4]))
      for (const [i,k] of ['tiles','devices','hazards','items'].entries())
        check(Array.isArray(m[k]) && m[k].length === Number(layout[5+i]) && m[k].every(object))
      for (const k of ['elapsed','marks','keys','turns','failures','split','items','warps'])
        check(Number.isSafeInteger(g[k]) && g[k]>=0)
      check(['x','y','vx','vy','spin','angle'].every(k=>Number.isFinite(b[k])) &&
        b.x>=0 && b.x<=m.w*32 && b.y>=0 && b.y<=m.h*32 && integer(b.skin,1,64))
      if (b.held!=null) check(['up','down','left','right'].includes(b.held.dir) && integer(b.held.ticks,0))
      check(Array.isArray(g.weights) && g.weights.every(w=>object(w) &&
        ['x','y','vx','vy','angle','age'].every(k=>Number.isFinite(w[k]))))
      check(Array.isArray(g.ring) && g.ring.every(v=>typeof v==='string') &&
        (g.kit==null || typeof g.kit==='string'))
    }
    safe(book)
    for (const list of [book.rack.order,book.rack.pair,book.history]) unique(list)
    const standard = 'regulation cherry away custard grounds grape bubblegum tangerine mint walnut nickel midnight'.split(' ')
    check(standard.every((v,i)=>book.rack.order[i] === 'club.'+v))
    each(book.rack.hints)
    each(book.cabinet,c=>{
      unique(c.open); unique(c.clears)
      check(c.clears.every(k=>c.open.includes(k)))
    })
    const visits = new Set()
    for (const [i,p] of book.players.entries()) if (p) {
      check(p.slot===i && playerID(p.id) && !players.has(p.id) && display(p.name,32) && p.name.length<=32)
      players.set(p.id,i)
      for (const list of [p.shirts,p.earned,p.party.shirts,p.party.wins]) unique(list)
      check(p.ballIcon==null || book.rack.order.includes(p.ballIcon))
      each(p.arcade,t=>{ unique(t.improved); each(t.bests) })
      each(p.trips,(t,key)=>{
        unique(t.practice)
        each(t.bests,b=>{
          check(!b.sweep || (b.time!==null && b.marks===3000))
          check(!owns(b,'sweepTime') || (b.sweep && b.sweepTime>=b.time))
        })
        const r=t.run
        if (!r) return
        unique(r.cleared)
        const layout=r.layout.split('/')
        check(r.campaign===key && r.owner===p.id && layout.length===9 &&
          String(r.index)===layout[0] && r.room===layout[1] && !visits.has(r.runID))
        visits.add(r.runID)
        picture(r,r.snapshot,layout)
        picture(r,r.checkpoint,layout)
      })
    }
    each(book.boards,board=>each(board,entry=>{
      stamp(entry.first)
      if (entry.people) each(entry.people,(date,id)=>{ check(players.has(id)); stamp(date) })
    }))
    each(book.results,(sheet,key)=>{
      check(sheet.key===key && display(sheet.title,160))
      const used = new Set()
      for (const row of sheet.rows) {
        check(display(row.name,32) && row.name.length<=32)
        if (row.retired!==undefined) check(row.id===null && playerID(row.retired) && !players.has(row.retired))
        else if (row.id!==null) check(players.get(row.id)===row.slot)
        else check(row.slot===-1)
        const id=row.id??row.retired
        if (id) { check(!used.has(id)); used.add(id) }
      }
    })
    return players.size + '/12 players · ' + quantity(book.results.length,'record sheet')
  }

  function validate(c, payload, slot) {
    if (c.id === comet && c.schema === 1) return pilot(payload)
    if (c.id === splitstone && c.schema === 1) return campaign(payload)
    if (c.id === soccer && c.schema === 1) return scoreBook(payload)
    if (c.id === sustain && c.schema === 1) return cassette(payload)
    if (c.id === lantern && c.schema === 1) {
      const kind = owns(payload,'calendar') ? 'calendar' : 'journey'
      keys(payload,kind)
      check(slot === undefined || slotKind(c,slot) === kind)
      return kind === 'calendar' ? calendar(payload.calendar) : journey(payload.journey)
    }
    if (c.id === 'example.scorebook' && c.schema === 1) {
      const players = new Set(payload.players.map(p => p.id))
      check(players.size === payload.players.length && payload.rooms.every(room =>
        room.version === 1 && room.players.every(player => players.has(player))))
      check(payload.records.every(record => players.has(record.player)))
    }
  }

  // 3.0 and 3.0.1 shipped these recovery sets without manifest metadata.
  // They use exactly the same probe as declared sets. A declaration always
  // replaces this fallback, including for intentionally omitted slots.
  const volumes = ['willow','alder','birch']
  const original = new Map([
    [splitstone, Array.from({length:6}, (_,i) => {
      const key = 'splitstone.campaign.v2.' + (i+1)
      return {keys:[key,key+'.good'],versions:{version:2,curve:2}}
    })],
    [lantern, volumes.map(name => {
      const key = 'lantern-isles.' + name
      return {keys:[key,key+'.bak',key+'.tmp'],versions:{version:4,layout:1},wrapped:'payload'}
    }).concat(volumes.map((name,i) => ({
      keys:['lantern-isles.mindfulness.' + name],versions:{version:1},labels:[slotName({id:lantern},i+4)]
    })))],
    [soccer, [{keys:['games.soccer-breaker.book.0','games.soccer-breaker.book.1'],
      versions:{format:1},labels:['Book 1','Book 2']}]],
    [sustain, [{keys:['sustain.story','sustain.first'],versions:{version:2},
      labels:['Walk and cassette','Walk and cassette']}]]
  ])
  function sources(c) {
    const list = c.schema === 1 && original.get(c.id)
    if (!list) return null
    check(c.slots === list.length && c.model === (c.id === soccer ? 'shared' : 'independent'), 'UNSUPPORTED')
    return list.map(row => ({...row,maxBytes:8 * codec.MiB}))
  }

  // The original bundled pilot predates the document decoder API.
  function direct(c) {
    if (c.id !== comet || c.migration !== undefined) return []
    check(c.schema === 1 && c.slots === 6 && c.model === 'independent','UNSUPPORTED')
    return Array.from({length:6},(_,i) => 'comet.pilot.1.' + (i+1))
  }

  function directInventory(c,values,validate) {
    const names = direct(c)
    check(values.length === names.length)
    return values.map((raw, i) => {
      check(raw === null || typeof raw === 'string')
      const key = names[i]
      if (raw === null) return { key, digest: null, status: 'empty' }
      const digest = codec.rawDigest(raw)
      try {
        const payload = migratePilot(raw)
        validate(c, payload)
        return { key, digest, status: 'ready', payload, label: payload.name }
      } catch (error) {
        return { key, digest, status: error.code === 'UNSUPPORTED' ? 'unsupported' : 'damaged' }
      }
    })
  }
  function presentation(c,role) {
    if (c.id === comet) return {labelField:'name'}
    if (!slotName(c,1)) return {}
    return {
      counts:active => active.filter(s=>s.slot<=3).length+'/3 journeys · '+active.filter(s=>s.slot>3).length+'/3 calendars',
      adoption:'Mindfulness dates and activities are separate calendar files included in Back Up All Saves.',
      ...(role === 'calendar' ? {fixedLabel:'Mindfulness calendar',notice:'Includes mindfulness activities and dates.'} : {})
    }
  }
  return Object.freeze({ validate, sources, direct, directInventory, migratePilot, slotKind, slotName, presentation })
}
if (typeof module !== 'undefined') module.exports = saveLegacy
