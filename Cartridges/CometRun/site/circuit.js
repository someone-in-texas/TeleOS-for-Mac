// Local rules shared by the browser, the console and the headless course tests.
// A flight holds plain data, including its RNG, so a checkpoint resumes the same run.
'use strict'
const Circuit = (() => {
  const worlds = [
    { id: 'canyon', name: 'Sunset Canyon', light: '#ff9964', rim: '#ff58ac', tint: '#782457', key: 50 },
    { id: 'polar', name: 'Aurora Fjord', light: '#60faff', rim: '#618dff', tint: '#145c9d', key: 55 },
    { id: 'neon', name: 'Voltage City', light: '#ff68ea', rim: '#9770ff', tint: '#6724a5', key: 53 },
    { id: 'bloom', name: 'Glow Gardens', light: '#8bffd3', rim: '#15f2e2', tint: '#086767', key: 57 },
    { id: 'eclipse', name: 'Black Sun', light: '#ffce60', rim: '#ff524d', tint: '#ab143d', key: 48 },
    {
      id: 'ember',
      sky: 'canyon',
      night: true,
      name: 'Ember Gorge',
      light: '#ffbd6f',
      rim: '#ff5345',
      tint: '#3b153d',
      key: 50
    },
    {
      id: 'midnight',
      sky: 'polar',
      night: true,
      name: 'Midnight Fjord',
      light: '#62fcff',
      rim: '#9c7dff',
      tint: '#132254',
      key: 55
    }
  ]
  // Finish with the first goal to unlock the next leg. The two challenge stars
  // can be collected on separate replays, including after the tour is complete.
  function leg(name, world, seconds, pattern, description, required, bonus, score) {
    return { name, world, seconds, pattern, description, goals: [required, bonus, ['score', score]] }
  }
  const tour = [
    leg(
      'First Light',
      0,
      90,
      'run',
      'Follow the gold line. Boost through red rocks to keep your streak alive.',
      ['rings', 4],
      ['chain', 10],
      16000
    ),
    leg(
      'Meteor Alley',
      0,
      105,
      'barrage',
      'Break rocks with boost. Cyan bolts reset your drive and send a pulse up the track.',
      ['smashes', 7],
      ['rings', 16],
      23500
    ),
    leg(
      'Firefly Pass',
      5,
      100,
      'fireflies',
      'Follow the lanterns through narrow rock arches. Watch for twin lines of crystals on the open stretches.',
      ['rings', 9],
      ['gems', 51],
      24000
    ),
    leg(
      'Ice Dance',
      1,
      110,
      'slalom',
      'Follow the sweep of the ice. A purple magnet pulls in crystals from nearby lanes.',
      ['gems', 32],
      ['chain', 21],
      26000
    ),
    leg(
      'Whiteout',
      1,
      120,
      'drift',
      'Glowing ice drifts across the fjord. Watch the shadows on the track as you turn.',
      ['rings', 12],
      ['smashes', 12],
      29000
    ),
    leg(
      'Moonwake',
      6,
      130,
      'icefall',
      'Chase the blue lights through the ice caves. Dodge drifting rocks and thread the gaps in the light gates.',
      ['gates', 8],
      ['chain', 23],
      36200
    ),
    leg(
      'Rush Hour',
      2,
      125,
      'gates',
      'Line up with the gaps in the pink fences. A well-timed boost breaks straight through.',
      ['gates', 10],
      ['chain', 24],
      34500
    ),
    leg(
      'High Voltage',
      2,
      135,
      'barrage',
      'Ride the lightning. Chain cyan bolts and smash through the asteroid belts.',
      ['smashes', 18],
      ['items', 24],
      37000
    ),
    leg(
      'Wild Honey',
      3,
      140,
      'harvest',
      'Trace the crystal trails. Pick up a pink star for invincibility and double points.',
      ['gems', 94],
      ['rings', 26],
      69000
    ),
    leg(
      'Afterglow',
      3,
      150,
      'drift',
      'A winding path through the vines. Keep collecting without a miss to build a chain.',
      ['chain', 12],
      ['items', 17],
      39500
    ),
    leg(
      'Solar Flare',
      4,
      155,
      'gates',
      'Steer through the openings or boost past the fire. Only clean passes count as gates.',
      ['gates', 16],
      ['smashes', 21],
      52000
    ),
    leg(
      'Event Horizon',
      4,
      165,
      'storm',
      'Watch for moving rocks between the gates. Green crosses patch a damaged hull.',
      ['rings', 33],
      ['chain', 38],
      61000
    ),
    leg(
      'Relay Run',
      0,
      210,
      'relay',
      'Carry a signal through all five worlds. Each jump brings a different course pattern.',
      ['items', 19],
      ['gems', 158],
      85000
    ),
    leg(
      'Starfall Cup',
      0,
      240,
      'final',
      'One continuous lap of the system. Bring the cup home before the sun goes dark.',
      ['score', 26500],
      ['chain', 52],
      105000
    )
  ]
  // The two new night flights follow the first two pairs of daytime courses.
  // Keep the original course seeds, difficulty and replay data with each name.
  const oldOrder = [0, 1, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13]
  const difficultyIndex = [0, 1, 1.5, 2, 3, 3.5, 4, 5, 6, 7, 8, 9, 10, 11]
  const labels = {
    rings: 'Rings',
    chain: 'Best chain',
    gems: 'Crystals',
    smashes: 'Obstacles smashed',
    items: 'Power-ups',
    gates: 'Clean gates',
    score: 'Points'
  }
  const parts = [
    { id: 'hull', name: 'Hull plating', copy: 'One more hit per level', stat: (n) => 5 + n + ' hull' },
    {
      id: 'drive',
      name: 'Boost drive',
      copy: 'Recharge faster after a boost',
      stat: (n) => (2.9 - 0.35 * n).toFixed(2) + ' s'
    },
    {
      id: 'field',
      name: 'Tractor field',
      copy: 'Wider pull for crystals and items',
      stat: (n) => '+' + n * 30 + '%'
    },
    {
      id: 'jets',
      name: 'Wing jets',
      copy: 'Faster turns and more steering power',
      stat: (n) => '+' + n * 10 + '%'
    }
  ]
  const prices = [45, 100, 175]
  const paints = [
    ['Solar', '#ff6814', 0],
    ['Glacier', '#00bcff', 3],
    ['Orchid', '#ee47b6', 7],
    ['Jade', '#03d690', 12],
    ['Nova', '#fed438', 20],
    ['Pulsar', '#966fff', 28],
    ['Starlight', '#f1faff', 36]
  ]
  const clamp = (x, a, b) => Math.max(a, Math.min(b, x))
  const time = (seconds) => Math.floor(seconds / 60) + '∶' + String(Math.floor(seconds) % 60).padStart(2, '0')
  const day = (date = new Date()) => date.getFullYear() * 10000 + (date.getMonth() + 1) * 100 + date.getDate()
  const slotKey = (i) => 'comet.pilot.1.' + (i + 1)
  const stock = { hull: 0, drive: 0, field: 0, jets: 0 }

  function pilot(name) {
    return {
      name,
      circuit: 2,
      credits: 0,
      paint: 0,
      parts: { ...stock },
      wins: [],
      best: [],
      ghosts: [],
      showGhost: true,
      endless: 0,
      seconds: 0,
      daily: null,
      flights: 0,
      live: null
    }
  }
  function readPilot(raw) {
    if (raw === null) return null
    const p = JSON.parse(raw)
    if (
      !p ||
      (p.circuit !== undefined && p.circuit !== 2) ||
      !p.name?.trim() ||
      !Array.isArray(p.wins) ||
      !Array.isArray(p.best) ||
      (p.ghosts != null &&
        (!Array.isArray(p.ghosts) ||
          p.ghosts.some(
            (g) =>
              g && (!Array.isArray(g.lanes) || !Array.isArray(g.scores) || g.scores.length !== g.lanes.length)
          ))) ||
      !Number.isSafeInteger(p.credits) ||
      p.credits < 0 ||
      !paints[p.paint] ||
      !parts.every((x) => [0, 1, 2, 3].includes(p.parts?.[x.id])) ||
      (p.live &&
        (p.live.kind !== 'tour' ||
          !tour[p.live.level] ||
          (!p.circuit && oldOrder[p.live.level] === undefined) ||
          !p.live.pilots?.[0] ||
          !worlds[p.live.world] ||
          !p.live.specs ||
          !Array.isArray(p.live.rows) ||
          !Number.isFinite(p.live.t)))
    )
      throw Error('Unreadable pilot file')
    p.ghosts ??= []
    p.showGhost ??= true
    if (!p.circuit) {
      // Copy sparse arrays slot-for-slot. A previous champion can replay the
      // Cup right away, but still gets to earn all six new stars on the map.
      p.openThrough = oldOrder[Math.min(oldOrder.length - 1, cleared(p))]
      for (const key of ['wins', 'best', 'ghosts']) {
        const old = p[key]
        p[key] = []
        oldOrder.forEach((slot, i) => {
          if (old[i] != null) p[key][slot] = old[i]
        })
      }
      if (p.live) {
        p.live.level = oldOrder[p.live.level]
        p.openThrough = Math.max(p.live.level, p.openThrough)
      }
      p.circuit = 2
    }
    return p
  }
  function stars(p) {
    return p.wins.reduce((n, v) => n + (v & 1) + ((v >> 1) & 1) + ((v >> 2) & 1), 0)
  }
  function cleared(p) {
    return p.wins.filter((x) => x & 1).length
  }
  function nextCourse(p) {
    const index = tour.findIndex((_, i) => !(p.wins[i] & 1))
    return index < 0 ? tour.length - 1 : index
  }
  function unlocked(p, level) {
    return level === 0 || level <= p.openThrough || !!((p.wins[level] | p.wins[level - 1]) & 1)
  }
  function steering(raw) {
    const amount = clamp((Math.abs(raw) - 0.085) / 0.815, 0, 1)
    return amount ? Math.sign(raw) * amount * (1.22 - 0.22 * amount) : 0
  }
  function buy(p, id) {
    const price = prices[p.parts[id]]
    if (!parts.some((x) => x.id === id) || !price || p.credits < price) return false
    p.credits -= price
    p.parts[id]++
    return true
  }
  function rand(r) {
    r.seed = (Math.imul(1664525, r.seed) + 1013904223) >>> 0
    return r.seed / 4294967296
  }
  function join(r, pad) {
    if (r.pilots.length >= 4 || (r.pilots.length && r.kind !== 'race') || r.pilots.some((p) => p.pad === pad))
      return
    const i = r.pilots.length
    r.pilots.push({
      i,
      pad,
      lane: [0, -0.44, 0.44, 0.77][i],
      speed: 0,
      shield: 0,
      reload: 0,
      stun: 0,
      invulnerable: 0,
      magnet: 0,
      star: 0,
      score: 0,
      streak: 0,
      chain: 0,
      rings: 0,
      gems: 0,
      smashes: 0,
      gates: 0,
      items: 0,
      hp: r.maxHP,
      hits: 0
    })
  }
  function create(kind, profile, { level = 0, world = 0, seconds = 60, pad = 0, date = day(), seed } = {}) {
    const stage = tour[level]
    const solo = kind === 'tour' || kind === 'endless'
    const spec = { ...(solo ? profile.parts : stock) }
    if (kind === 'tour') {
      if (!stage || !unlocked(profile, level)) throw Error('Course locked')
      world = stage.world
      seconds = stage.seconds
      const original = oldOrder.indexOf(level)
      seed = 1007 + (original >= 0 ? original : 12 + Number(world === 6)) * 421
    } else if (kind === 'daily') {
      seconds = 150
      world = date % worlds.length
      seed = date
    } else if (kind === 'endless') {
      seconds = 0
      seed ??= Math.floor(Math.random() * 4294967296)
      world = seed % worlds.length
    } else if (kind === 'race') {
      seed = 3019 + world
    } else throw Error('Invalid flight')
    const classic = kind === 'race' && world === 0 && seconds === 60
    const r = {
      kind,
      level,
      layout: 2,
      date,
      seed,
      seconds,
      world,
      startWorld: world,
      classic,
      sector: 0,
      t: 0,
      maxHP: 5 + spec.hull,
      specs: spec,
      paint: profile?.paint || 0,
      cooldown: 2.9 - 0.35 * spec.drive,
      wave: 0,
      next: 0.35,
      rows: [],
      pilots: [],
      finished: false,
      offset: 0
    }
    join(r, pad)
    if (kind === 'tour') r.trace = { lanes: [0], scores: [0] }
    return r
  }
  // Five samples per second. A four-minute route occupies under 15 KB in the
  // pilot file. Replays are spectators and never enter the collision loop.
  function ghost(r, profile) {
    if (r?.kind !== 'tour' || !profile?.showGhost) return null
    const best = profile.ghosts[r.level]
    if (!best) return null
    const frame = r.t * 5,
      i = Math.floor(frame)
    if (i >= best.lanes.length) return null
    const a = best.lanes[i],
      b = best.lanes[i + 1] ?? a
    return {
      lane: (a + (b - a) * (frame - i)) / 1000,
      speed: (b - a) / 200,
      delta: r.pilots[0].score - best.scores[i]
    }
  }
  function sectorLength(r) {
    if (r.kind === 'endless') return 40
    if (r.kind === 'daily' || (r.kind === 'tour' && difficultyIndex[r.level] >= 10)) return r.seconds / 5
    return Infinity
  }
  function difficulty(r) {
    if (r.kind === 'endless') return Math.min(1.4, 0.13 + r.t / 310)
    const base = r.kind === 'tour' ? 0.055 * difficultyIndex[r.level] : r.kind === 'daily' ? 0.26 : 0.1
    return base + (0.46 * r.t) / r.seconds
  }
  function pattern(r) {
    if (r.kind === 'tour' && difficultyIndex[r.level] < 10) return tour[r.level].pattern
    if (worlds[r.world].night) return r.world === 5 ? 'fireflies' : 'icefall'
    if (r.kind === 'endless')
      return ['run', 'slalom', 'drift', 'gates', 'harvest', 'barrage', 'storm'][r.pattern]
    return ['run', 'drift', 'gates', 'harvest', 'storm'][r.world]
  }
  function boost(r, p, signal) {
    if (p && p.reload <= 0 && p.stun <= 0 && !r.finished) {
      p.shield = 0.84
      p.reload = r.cooldown
      signal?.('boost', p)
    }
  }
  const factor = (p) => (1 + Math.min(3, Math.floor(p.streak / 5))) * (p.star > 0 ? 2 : 1)
  function add(row, type, lane, drift = 0) {
    row.objects.push({ type, base: lane, lane, drift, touched: 0 })
  }
  // Offset, sweep and return to centre. Every phrase has a short lead-in
  // so two successive patterns can be read and flown at the highest speed.
  const lines = [
    [0, 2, 4, 6, 6, 4, 1, -2, -5, -6, -6, -4, -2, 0, 0, 0],
    [0, -3, -5, -5, -3, 1, 5, 5, 2, -2, -4, -2, 2, 4, 3, 0],
    [0, 1, 2, 2, -1, -4, -6, -6, -6, -3, 0, 3, 6, 6, 3, 0],
    [0, 0, 0, 3, 5, 2, -2, -5, -2, 2, 5, 3, 0, 0, 0, 0],
    [0, -2, -4, -6, -4, -2, -4, -5, -2, 1, 4, 6, 4, 2, 1, 0]
  ]
  function racingLine(n, world) {
    const phrase = Math.floor(n / 16)
    const path = lines[(phrase + world * 3) % lines.length]
    return path[n % 16] * (phrase % 2 ? -0.124 : 0.124) || 0
  }
  function spawn(r) {
    const n = r.wave++,
      d = difficulty(r),
      style = pattern(r)
    const row = { z: 0, objects: [], collected: 0, index: n }
    r.rows.push(row)
    if (r.classic) {
      const lane = n < 9 ? Math.sin(n * 0.79) * 0.74 : racingLine(n - 9, 0)
      add(row, n % 4 === 0 ? 'ring' : 'crystal', lane)
      if (n > 0) add(row, 'rock', lane > 0 ? lane - 0.66 : lane + 0.66)
      if (n > 7) add(row, 'rock', lane > 0 ? -0.9 : 0.9)
      return
    }
    // A continuous racing line through each wave. The gate's apparent gap
    // and its collision limits share the same center and width.
    if (n % 12 === 0) r.offset = rand(r) * 0.32 - 0.16
    const winding = style === 'slalom' || style === 'drift'
    const bend = style === 'storm' ? 0.64 : winding ? 0.55 : 0.42
    const curve = Math.sin(n * bend + r.world * 0.85) * (winding ? 0.77 : 0.66)
    const choreographed = r.layout === 2 && (worlds[r.world].night || Math.floor(n / 16) % 3 !== 0)
    const lane = clamp(choreographed ? racingLine(n, r.world) : curve + r.offset, -0.83, 0.83)
    const gate =
      ((style === 'gates' || style === 'storm') && n % 6 === 3) || (style === 'icefall' && n % 8 === 4)
    const barrage = style === 'barrage' && n % 9 === 4
    const interval = style === 'harvest' ? 6 : 9
    let type = n % 4 === 0 ? 'ring' : 'crystal'
    if (n % interval === 2) {
      const cycle = ['magnet', 'bolt', 'repair', 'star', 'bolt', 'repair']
      type = cycle[Math.floor(n / interval) % cycle.length]
    }
    if (barrage) type = 'bolt'
    if (gate) {
      row.gap = clamp(lane, -0.69, 0.69)
      row.half = 0.31 - 0.045 * Math.min(1, d)
      add(row, 'ring', row.gap)
      return
    }
    add(row, type, lane)
    if (style === 'fireflies' && n % 16 >= 3 && n % 16 <= 12) {
      // Fork into two equally safe paths before the next lantern.
      if (Math.abs(lane) >= 0.23) {
        add(row, type === 'ring' ? 'ring' : 'crystal', -lane)
        if (Math.abs(lane) > 0.54) add(row, 'rock', 0)
        return
      }
    }
    const inTrail = style === 'harvest' && n % 5 < 3
    if (inTrail) {
      for (const dir of [-1, 1])
        if (Math.abs(lane + dir * 0.29) < 0.98) add(row, 'crystal', lane + dir * 0.29)
    }
    if (n < 3 || inTrail) return
    const drifting = style === 'drift' || style === 'storm' || style === 'icefall'
    const side = lane > 0 ? -1 : 1
    const space = drifting ? 0.73 : 0.57
    const obstacle = lane + side * space
    add(row, 'rock', obstacle, drifting ? 0.22 : 0)
    if ((d > 0.32 && rand(r) < 0.55) || style === 'barrage' || style === 'storm') {
      const second = lane - side * 0.52
      if (Math.abs(second) < 0.99) add(row, 'rock', second)
      else if (Math.abs(obstacle - side * 0.9) > 0.32) add(row, 'rock', side * 0.9)
    }
    if (style === 'barrage' && n % 9 === 5) row.objects[0].type = 'rock'
    if (style === 'harvest' && n % 15 === 4 && Math.abs(lane) < 0.5) add(row, 'star', -side * 0.9)
  }

  function impact(r, p, o, signal) {
    if (p.shield > 0 || p.star > 0) {
      p.smashes++
      const points = r.classic ? 30 : 70 * factor(p)
      p.score += points
      signal?.('smash', p, points)
    } else if (p.invulnerable <= 0) {
      p.stun = r.classic ? 0.38 : 0.22
      p.invulnerable = r.classic ? 0.38 : 1.2
      p.streak = 0
      p.hits++
      if (r.kind !== 'race') p.hp--
      p.score = Math.max(0, p.score - 35)
      signal?.('crash', p, -35)
    }
    if (o) o.touched |= 1 << p.i
  }
  function collect(r, row, p, o, signal) {
    o.touched |= 1 << p.i
    row.collected |= 1 << p.i
    const precise = o.type === 'ring' && Math.abs(o.lane - p.lane) < 0.058 && !r.classic
    let points = 60
    if (o.type === 'ring') {
      p.rings++
      points = precise ? 150 : 100
    } else if (o.type === 'crystal') {
      p.gems++
      points = 40
    } else {
      p.items++
      if (o.type === 'magnet') p.magnet = 7
      if (o.type === 'star') p.star = 4
      if (o.type === 'repair') {
        if (p.hp === r.maxHP || r.kind === 'race') points = 180
        else p.hp++
      }
      if (o.type === 'bolt') {
        p.reload = 0
        // A short shockwave breaks obstacles ahead of this pilot only.
        for (const ahead of r.rows) {
          if (ahead.z < 0.53 || ahead.z > 1) continue
          for (const rock of ahead.objects)
            if (rock.type === 'rock' && !(rock.touched & (1 << p.i))) {
              rock.touched |= 1 << p.i
              p.smashes++
              points += 70
            }
        }
      }
    }
    if (!r.classic) {
      p.streak++
      p.chain = Math.max(p.chain, p.streak)
      points *= factor(p)
    }
    p.score += points
    signal?.(precise ? 'perfect' : o.type, p, points)
  }
  function step(r, dt, controls, signal) {
    r.t += dt
    if (r.seconds && r.t >= r.seconds) {
      r.t = r.seconds
      r.finished = true
      return
    }
    const sector = Math.floor(r.t / sectorLength(r))
    if (sector !== r.sector || r.pattern === undefined) {
      r.sector = sector
      if (r.kind === 'endless') {
        if (sector) r.world = (r.world + 1 + Math.floor(rand(r) * (worlds.length - 1))) % worlds.length
        r.pattern = sector === 0 ? 0 : 1 + Math.floor(rand(r) * 6)
      } else r.world = (r.startWorld + sector) % worlds.length
      r.pattern ??= 0
      if (sector) signal?.('sector', r.pilots[0])
    }
    const d = difficulty(r)
    const pace = r.classic ? 0.44 + 0.0045 * r.t : 0.47 + 0.31 * d
    r.distance = (r.distance ?? (r.t - dt) * pace) + dt * pace
    r.next -= dt
    if (r.next <= 0) {
      spawn(r)
      const style = pattern(r)
      r.next += r.classic
        ? 0.97 - r.t * 0.005
        : Math.max(0.42, (0.89 - d * 0.32) * (style === 'harvest' ? 0.83 : 1))
    }
    for (const p of r.pilots) {
      for (const k of ['stun', 'invulnerable', 'shield', 'reload', 'magnet', 'star'])
        p[k] = Math.max(0, p[k] - dt)
      const target = p.stun > 0 ? 0 : clamp(controls[p.i] || 0, -1, 1) * (1.96 + 0.196 * r.specs.jets)
      const response = (p.speed * target <= 0 ? 32 : 23) + 3 * r.specs.jets
      p.speed += (target - p.speed) * (1 - Math.exp(-response * dt))
      p.lane = clamp(p.lane + p.speed * dt, -1, 1)
      if (Math.abs(p.lane) === 1 && p.lane * p.speed > 0) p.speed = 0
    }
    for (const row of r.rows) {
      const last = row.z
      row.z += dt * pace
      for (const o of row.objects) {
        if (o.drift) o.lane = clamp(o.base + o.drift * Math.sin(row.z * 5 + row.index), -0.95, 0.95)
      }
      if (row.z < 0.966 || last > 1.034) continue
      for (const p of r.pilots) {
        const bit = 1 << p.i
        if (last < 1 && row.z >= 1 && row.gap !== undefined) {
          if (Math.abs(p.lane - row.gap) < row.half) {
            p.gates++
            signal?.('gate', p)
          } else {
            impact(r, p, null, signal)
            row.broken = (row.broken || 0) | bit
          }
        }
        for (const o of row.objects) {
          if (o.touched & bit || p.stun > 0) continue
          const dx = Math.abs(o.lane - p.lane)
          if (o.type === 'rock') {
            if (dx < 0.12) {
              if (p.shield > 0 || p.star > 0) row.collected |= bit
              impact(r, p, o, signal)
            }
          } else {
            const reach =
              o.type === 'ring'
                ? 0.16
                : r.classic
                  ? 0.12
                  : p.magnet > 0
                    ? 0.73
                    : 0.15 * (1 + 0.3 * r.specs.field)
            if (dx < reach) collect(r, row, p, o, signal)
          }
        }
        if (row.z > 1.034 && !(row.collected & bit)) p.streak = 0
        if (p.hp <= 0) r.finished = true
      }
    }
    while (r.rows.length && r.rows[0].z > 1.23) r.rows.shift()
    if (r.trace && r.trace.lanes.length <= r.t * 5) {
      r.trace.lanes.push(Math.round(r.pilots[0].lane * 1000) || 0)
      r.trace.scores.push(r.pilots[0].score)
    }
  }
  function tick(r, dt, controls, signal) {
    while (dt > 0 && !r.finished) {
      const substep = Math.min(dt, 1 / 90)
      step(r, substep, controls, signal)
      dt -= substep
    }
  }
  function finish(r, profile) {
    if (r.award) return r.award
    const p = r.pilots[0]
    const award = { credits: 0, newBest: false, won: false, mask: 0, before: 0, paints: [], prior: 0 }
    r.finished = true
    if (r.kind === 'race') return award
    const oldStars = stars(profile)
    if (r.kind === 'tour') {
      const stage = tour[r.level]
      const reached = stage.goals.map(([stat, count]) => p[stat] >= count)
      award.won = p.hp > 0 && r.t >= r.seconds && reached[0]
      award.before = profile.wins[r.level] || 0
      if (award.won) {
        award.mask = 1 + (reached[1] ? 2 : 0) + (reached[2] ? 4 : 0)
        profile.wins[r.level] = award.mask | award.before
        award.credits += 15 * (stars(profile) - oldStars)
      }
      award.prior = profile.best[r.level] || 0
      if (p.score > award.prior && r.trace) profile.ghosts[r.level] = r.trace
      profile.best[r.level] = Math.max(p.score, award.prior)
      profile.live = null
    } else if (r.kind === 'endless') {
      award.prior = profile.endless
      profile.endless = Math.max(award.prior, p.score)
      profile.seconds = Math.max(profile.seconds, Math.floor(r.t))
    } else {
      award.prior = profile.daily?.day === r.date ? profile.daily.score : 0
      profile.daily = { day: r.date, score: Math.max(award.prior, p.score) }
    }
    award.credits += Math.floor(0.4 * p.gems + p.items + p.score / 1200)
    award.paints = paints
      .filter(([, , cost]) => cost > oldStars && cost <= stars(profile))
      .map(([name]) => name)
    award.newBest = p.score > award.prior
    profile.credits += award.credits
    profile.flights++
    r.award = award
    return award
  }
  return {
    worlds,
    tour,
    labels,
    parts,
    prices,
    paints,
    clamp,
    time,
    day,
    slotKey,
    pilot,
    readPilot,
    stars,
    cleared,
    nextCourse,
    unlocked,
    steering,
    buy,
    join,
    create,
    sectorLength,
    difficulty,
    pattern,
    boost,
    factor,
    tick,
    ghost,
    finish
  }
})()
if (typeof module !== 'undefined') module.exports = Circuit
