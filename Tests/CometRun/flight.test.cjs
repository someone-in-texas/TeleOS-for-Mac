'use strict'
const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const site = path.join(__dirname, '../../Cartridges/CometRun/site')
const C = require(path.join(site, 'circuit.js'))
const S = require(path.join(site, 'skyway.js'))

test('warm large sprite sheets once without delaying input or losing the original on failure', async () => {
  const calls = []
  const draws = []
  class Image {
    complete = true
    naturalWidth = 768
    async decode() {
      calls.push(this.src)
      if (this.src.endsWith('items.webp')) throw Error('No decoder')
    }
  }
  const env = vm.createContext({
    Image,
    async createImageBitmap(pic) {
      if (pic.src.endsWith('debris.webp')) throw Error('No bitmap')
      return { width: pic.naturalWidth, name: pic.src }
    }
  })
  vm.runInContext(fs.readFileSync(path.join(site, 'fleet.js'), 'utf8'), env)
  const gradient = () => ({ addColorStop() {} })
  const fleet = env.flightFleet({
    createLinearGradient: gradient, createRadialGradient: gradient,
    save() {}, restore() {}, translate() {}, rotate() {},
    drawImage(...args) { draws.push(args) }
  }, {})
  const vapor = () => fleet.vapor(0, 0, 1, 3, 90, 1, 0)
  vapor()
  assert.ok(draws[0][0] instanceof Image)
  await new Promise((resolve) => setImmediate(resolve))
  vapor()
  assert.equal(draws[1][0].name, 'fleet/vapor.webp')
  assert.deepEqual(draws[0].slice(1), draws[1].slice(1))
  for (const name of ['items', 'debris', 'bank-0', 'display-0']) {
    assert.ok(fleet.load(name) instanceof Image)
  }
  assert.equal(fleet.load('magma').name, 'fleet/magma.webp')
  assert.deepEqual(calls.sort(), ['fleet/debris.webp', 'fleet/items.webp', 'fleet/magma.webp', 'fleet/vapor.webp'])
})

test('the first frame of a pre-distance checkpoint joins the next projected tile', () => {
  for (const r of [C.create('tour', C.pilot('Nova')), C.create('race', null)]) {
    r.t = 39
    r.next = 1
    const first = S.distance(r)
    assert.equal(r.distance, undefined)
    // The limit as the first step approaches zero should be continuous.
    const dt = 1e-7
    C.tick(r, dt, [0])
    assert.equal(S.distance(r), r.distance)
    assert.ok(r.distance > first && r.distance - first < dt)
  }
})

test('the illuminated panel and wing meet at the same distance, including a restored pass', () => {
  const r = C.create('tour', C.pilot('Nova'))
  for (const { id } of C.worlds) {
    const source = S.sunlight(id, 0, 0, false)
    const lane = 0.42
    r.distance = source.period * 13 + 1 + source.slope * lane
    const restored = JSON.parse(JSON.stringify(r))
    const sun = S.sunlight(id, 0, S.distance(restored), false)
    assert.ok(sun.at(lane, 1).energy > 0.99)
    assert.ok(sun.at(lane, 1 - source.m.width).energy < 0.15)
    assert.deepEqual(S.sunlight(id, 0, 0, true).at(lane, 1), S.sunlight(id, 0, 80, true).at(lane, 1))
  }
})

test('the nearest road slice covers the bottom corners even over a rise under boost', () => {
  for (let world = 0; world < C.worlds.length; world++) {
    for (let t = 0; t < 28; t += 0.1) {
      for (const power of [0, 1]) {
        const c = S.camera({ world, t }, true, power)
        const p = S.point(c, 1, 1, 0, S.depth)
        const dx = S.point(c, 1, 1, 1, S.depth).x - p.x
        // Check the complete silhouette above the deck at either gate end.
        for (const lane of [-1.04, 1.04]) {
          const far = S.point(c, 1440, 810, lane, S.depth)
          assert.ok(far.y - 128 * far.k > 810)
        }
        for (const x of [0, 1]) {
          const edge = S.point(c, 1, 1, (x - p.x) / dx, S.depth)
          assert.ok(edge.y >= 1)
        }
      }
    }
  }
})

test('racing poses sight down the track with both nozzles on their rendered mounts', () => {
  const data = ['ports', 'trim'].map((name) => fs.readFileSync(path.join(site, 'fleet', name + '.js'), 'utf8'))
  const [ports, poses] = vm.runInNewContext(data.join('\n') + '\n;[CometPorts, CometTrim.poses]')
  assert.equal(poses.length, 26)
  assert.equal(ports.length, poses.length)
  for (const [i, [a, b, c, d, e, f]] of poses.entries()) {
    if (i < 25) assert.ok(-e > 0.14 && -e < 0.18, 'foreshortened flight axis')
    const port = ports[i]
    for (const [j, x] of [[0, -0.214], [2, 0.214]]) {
      // Model-space turbine centers in scripts/comet-models.py.
      assert.ok(Math.abs(x * a - 0.933 * b - 0.006 * c - port[j]) < 0.000006)
      assert.ok(Math.abs(x * d - 0.933 * e - 0.006 * f - port[j + 1]) < 0.000006)
    }
    assert.ok(Math.abs(port[4] + b) < 0.000006 && Math.abs(port[5] + e) < 0.000006)
  }
})

// Exercise the shipped renderer with unloaded artwork. Observe commands, not
// pixels. Browser and packaged checkpoints cover visual quality and timing.
function drawing(reduced) {
  const ops = []
  const saved = []
  const surface = {
    globalAlpha: 1,
    measureText: (s) => ({ width: s.length * 13 }),
    createLinearGradient: () => ({ addColorStop() {} }),
    createRadialGradient: () => ({ addColorStop() {} })
  }
  const ctx = new Proxy(surface, {
    get(target, name) {
      return target[name] ?? ((...args) => {
        if (name === 'save') saved.push(target.globalAlpha)
        if (name === 'restore') target.globalAlpha = saved.pop()
        if (name === 'fillRect' && target.fillStyle === '#5c0d36c9') ops.push(['gate', ...args, target.globalAlpha])
        if (name === 'stroke' && target.strokeStyle === '#fff2ef') ops.push(['rail', target.globalAlpha])
        if (name === 'fillText') ops.push([name, ...args, target.globalAlpha])
        if (['translate', 'ellipse', 'rotate', 'scale', 'lineTo', 'bezierCurveTo'].includes(name))
          ops.push([name, ...args])
      })
    }
  })
  const canvas = { getContext: () => ctx }
  const env = vm.createContext({
    Circuit: C, innerWidth: 1440, innerHeight: 810, devicePixelRatio: 1,
    Image: class {}, Path2D: class {}, document: { createElement: () => canvas },
    matchMedia: () => reduced, addEventListener() {}
  })
  for (const file of ['fleet/ports.js', 'fleet.js', 'landmarks.js', 'skyway.js', 'flight-view.js'])
    vm.runInContext(fs.readFileSync(path.join(site, file), 'utf8'), env, { filename: file })
  const fleet = env.flightFleet
  env.flightFleet = (...args) => {
    const f = fleet(...args)
    for (const name of ['object', 'ringFront', 'ship']) {
      const paint = f[name]
      f[name] = (...parameters) => {
        ops.push([name, ...parameters, ctx.globalAlpha])
        paint(...parameters)
      }
    }
    return f
  }
  const view = env.flightView(canvas)
  const frame = (r, page, t, ghost) => {
    ops.length = 0
    const before = JSON.stringify(r)
    view.draw(r, page, t, 1 / 60, 0, ghost)
    assert.equal(JSON.stringify(r), before)
    assert.equal(saved.length, 0)
    return ops.slice()
  }
  return { view, frame }
}

test('the title places both trails through the hoop with the ship-side rim in front', () => {
  const { frame } = drawing({ matches: false })
  const [lx, ly, rx, ry, dx, dy] = vm.runInNewContext(
    fs.readFileSync(path.join(site, 'fleet/ports.js'), 'utf8') + '\n;CometPorts[25]'
  )
  for (const t of [0, 1.6, 4.7]) {
    const ops = frame(null, 'title', t)
    const back = ops.findIndex(([op, type]) => op === 'object' && type === 'ring')
    const front = ops.findIndex(([op]) => op === 'ringFront')
    const trails = ops.slice(back, front).filter(([op]) => op === 'bezierCurveTo')
    assert.equal(trails.length, 2)
    const size = ops.find(([op]) => op === 'ship')[4]
    const transform = ops.slice(back - 3, back)
    assert.deepEqual(ops.slice(front - 3, front), transform)
    const [[, x, y], [, rotation], [, sx, sy]] = transform
    // The local lower lip faces the nose. Both jet axes run well inside
    // the aperture, with visible trail on either side of each crossing.
    assert.ok(Math.sin(rotation) < -0.95 && sy < sx)
    for (const [px, py] of [[lx, ly], [rx, ry]]) {
      const vx = x / size - px, vy = y / size - py
      const axis = Math.hypot(dx, dy)
      assert.ok(Math.abs(vx * dy - vy * dx) / axis < 0.1)
      const distance = (vx * dx + vy * dy) / axis
      assert.ok(distance > 0.32 && distance < 0.55)
    }
  }
})

test('Reduce Motion freezes menus, scenery, ghost roll and all four hover heights', () => {
  const reduced = { matches: true }
  const { frame } = drawing(reduced)
  for (const page of ['title', 'hangar']) assert.deepEqual(frame(null, page, 1), frame(null, page, 4))
  const r = C.create('race', null, { world: 6 })
  for (const pad of [1, 2, 3]) C.join(r, pad)
  r.pilots.forEach((p) => { p.speed = 1.5 })
  const ghost = { lane: -0.9, speed: -1.7 }
  frame(r, 'flight', 0, ghost) // warm the current landscape
  const still = frame(r, 'flight', 1, ghost)
  assert.deepEqual(still, frame(r, 'flight', 2, { ...ghost, speed: 1.7 }))
  for (const { lane } of r.pilots) {
    const x = 1440 * (0.5 + 0.417 * lane)
    assert.ok(still.some(([op, a, b]) => op === 'translate' && a === x && b === 810 * 0.795))
  }
  reduced.matches = false
  assert.notDeepEqual(still, frame(r, 'flight', 3, ghost))
})

test('a perfect-pass glint follows the touched ring and expires without changing the model', () => {
  const { view, frame } = drawing({ matches: false })
  const r = C.create('tour', C.pilot('Nova'))
  r.distance = 3
  r.rows = [{ index: 1, z: 0.98, objects: [{ lane: 0.04, type: 'ring', touched: 1 }] }]
  view.reset(r)
  const before = JSON.stringify(r)
  view.event('perfect', r.pilots[0], 150, r)
  assert.equal(JSON.stringify(r), before)
  r.t += 0.1
  r.distance += 0.05
  const follows = ([op, x, y]) => {
    const p = S.point(S.camera(r, true, 0), 1440, 810, 0.04, 1.03)
    return op === 'translate' && Math.abs(p.x - x) < 1e-6 && Math.abs(p.y - y) < 1e-6
  }
  const glint = frame(r, 'flight', 1)
  assert.ok(glint.some(follows))
  const caption = glint.find(([op, text]) => op === 'fillText' && text.includes('PERFECT'))
  assert.ok(caption[3] > 810 * 0.795 && caption[3] < 810)
  // The fastest flights can reach the old depth cutoff before the fade ends.
  r.t = 0.3
  r.distance = 3.27
  const rim = S.point(S.camera(r, true, 0), 1440, 810, 0.04, 1.25)
  const atRim = ([op, x, y]) => op === 'translate' && Math.hypot(x - rim.x, y - rim.y) < 1e-6
  assert.ok(frame(r, 'flight', 1).some(atRim))
  r.t += 0.3
  assert.ok(!frame(r, 'flight', 2).some(atRim))
})

test('a missed gate and pickups pass the lower edge after the model drops the row', () => {
  const { view, frame } = drawing({ matches: true })
  const r = C.create('tour', C.pilot('Nova'))
  r.next = 5
  r.distance = 8
  const missed = ['ring', 'crystal', 'magnet', 'repair', 'bolt', 'star', 'rock']
  const objects = missed.map((type, i) => ({ type, lane: (i - 3) * 0.15, touched: 0 }))
  Object.assign(objects.at(-1), { base: 0.3, drift: 0.15 })
  objects.push({ type: 'crystal', lane: 0, touched: 1 })
  r.rows = [{ index: 6, gap: 0.2, half: 0.29, z: 1.22, objects }]
  const origin = r.distance - r.rows[0].z
  view.reset(r)
  const count = (ops, name) => ops.filter(([op]) => op === name)
  assert.equal(count(frame(r, 'flight', 0), 'object').length, missed.length)
  C.tick(r, 0.075, [0])
  assert.equal(r.rows.length, 0)
  const ops = frame(r, 'flight', r.t)
  const painted = count(ops, 'object')
  assert.deepEqual(painted.map((o) => o[1]), missed)
  assert.equal(count(ops, 'gate').length, 2)
  const z = r.distance - origin
  const lane = 0.3 + 0.15 * Math.sin(5 * z + 6)
  const pos = S.point(S.camera(r, false, 0), 1440, 810, lane, z)
  assert.ok(Math.abs(painted.at(-1)[2] - pos.x) < 1e-6)
  assert.ok(Math.abs(painted.at(-1)[3] - (pos.y - 36 * pos.k)) < 1e-6)
  assert.deepEqual(count(frame(r, 'paused', 4), 'object'), painted)
  // Step every frame until even the halo has gone under the bottom edge.
  while (r.distance - origin < S.depth) {
    C.tick(r, 1 / 60, [0])
    const p = S.point(S.camera(r, false, 0), 1440, 810, 0, r.distance - origin)
    const next = frame(r, 'flight', r.t)
    if (p.y - 123 * p.k <= 810) assert.equal(count(next, 'object').length, missed.length)
    if (p.y - 105 * p.k <= 810) assert.equal(count(next, 'gate').length, 2)
  }
  const end = frame(r, 'flight', r.t)
  assert.equal(count(end, 'object').length + count(end, 'gate').length, 0)
})

test('a clean Moonwake pass stays clean when the pilot turns across the departing fence', () => {
  const { frame, view } = drawing({ matches: false })
  const profile = C.pilot('Nova')
  profile.wins = Array(5).fill(1)
  const r = C.create('tour', profile, { level: 5 })
  const p = r.pilots[0]
  p.lane = 0.62
  p.streak = 4
  r.next = 2
  r.rows = [{
    index: 4, z: 0.954, gap: 0.62, half: 0.3, collected: 0,
    objects: [{ type: 'ring', lane: 0.62, touched: 0 }]
  }]
  view.reset(r)
  const events = []
  let ops
  for (let i = 0; i < 33; i++) {
    C.tick(r, 1 / 60, [p.gates && p.lane > 0.27 ? -1 : 0], (action, pilot, points) => {
      events.push(action)
      view.event(action, pilot, points, r)
    })
    ops = frame(r, 'flight', r.t)
  }
  assert.ok(p.lane < 0.32)
  assert.equal(r.rows.length, 0)
  assert.deepEqual(events, ['perfect', 'gate'])
  assert.deepEqual([p.gates, p.hits, p.hp, p.score], [1, 0, 5, 300])
  assert.equal(ops.filter(([op]) => op === 'gate').length, 2)
  const caption = ops.find(([op, text]) => op === 'fillText' && /PERFECT\s+\+300/.test(text))
  assert.equal(caption.at(-1), 1, 'keep the score legible over the fence')
})

test('the fence crosses in front of both ships smoothly, below their pilot numbers', () => {
  const { frame } = drawing({ matches: true })
  const r = C.create('race', null, { world: 6 })
  C.join(r, 1)
  const row = { index: 4, gap: 0.3, half: 0.27, z: 1, objects: [] }
  r.rows = [row]
  let lastFront = 0, lastTotal = 1
  for (const z of [0.99, 1, 1.02, 1.045, 1.07, 1.1, 1.18]) {
    row.z = z
    r.distance = 3 + z
    const ops = frame(r, 'flight', 1)
    const ships = ops.findLastIndex(([op]) => op === 'ship')
    const badge = ops.findIndex(([op, text]) => op === 'fillText' && text === 'P1')
    assert.ok(ships >= 0 && badge > ships)
    assert.ok(!ops.slice(badge).some(([op]) => op === 'gate'))
    const firstRail = (list) => list.find(([op]) => op === 'rail')?.[1] ?? 0
    const back = firstRail(ops.slice(0, ships))
    const front = firstRail(ops.slice(ships))
    const total = front + back * (1 - front)
    if (z <= 1) assert.deepEqual([front, back], [0, 1])
    else if (z < 1.1) assert.ok(front > lastFront && front < 1 && back > 0)
    else {
      const panel = ops.slice(ships).find(([op]) => op === 'gate').at(-1)
      assert.ok(back === 0 && panel > 0 && panel < front && front < 1)
    }
    assert.ok(total <= lastTotal + 1e-6 && total > 0.6, 'steady rail brightness')
    lastFront = front
    lastTotal = total
  }
})

test('swerving behind missed prizes and rocks changes depth without a late pickup or hit', () => {
  const { view, frame } = drawing({ matches: true })
  for (const type of ['ring', 'crystal', 'magnet', 'repair', 'bolt', 'star', 'rock']) {
    const r = C.create('tour', C.pilot('Nova'))
    const p = r.pilots[0]
    p.lane = -0.19
    const item = { type, lane: 0, touched: 0 }
    const row = { index: 3, z: 0.95, objects: [item], collected: 0 }
    r.rows = [row]
    r.next = 2
    view.reset(r)
    let lastFront = 0, lastTotal = 1, overlap = false, steps = 0
    const events = []
    while (row.z < 1.18) {
      const steer = row.z > 1.04 && p.lane < 0 ? 1 : 0
      C.tick(r, 1 / 60, [steer], (action) => events.push(action))
      const ops = frame(r, 'flight', r.t)
      const ship = ops.findLastIndex(([op]) => op === 'ship')
      const draw = (list) => list.find(([op, kind]) => op === 'object' && kind === type)
      const back = draw(ops.slice(0, ship))
      const front = draw(ops.slice(ship + 1))
      const alpha = front?.at(-1) ?? 0
      const total = alpha + (back?.at(-1) ?? 0) * (1 - alpha)
      assert.ok(ship >= 0 && total > 0.3 && total <= lastTotal + 1e-6)
      assert.ok(alpha >= lastFront && alpha < 0.8)
      if (row.z <= 1.04) assert.deepEqual([alpha, total], [0, 1])
      if (front && back) {
        assert.deepEqual(front.slice(1, -1), back.slice(1, -1), 'aligned layers')
        steps++
      }
      if (front && !back && Math.abs(p.lane) < 0.1) overlap = true
      lastFront = alpha
      lastTotal = total
    }
    assert.ok(steps >= 5 && overlap, type)
    assert.deepEqual(events, [])
    assert.deepEqual([item.touched, p.hp, p.hits, p.score], [0, 5, 0, 0])
  }
})

test('a departing rock clears every pilot before their numbers are painted', () => {
  const { view, frame } = drawing({ matches: false })
  const r = C.create('race', null, { world: 6 })
  for (const pad of [1, 2, 3]) C.join(r, pad)
  r.rows = [{ index: 3, z: 1.15, objects: [{ type: 'rock', lane: 0.18, touched: 0 }] }]
  view.reset(r)
  const ops = frame(r, 'flight', 2)
  const near = ops.findIndex(([op, kind]) => op === 'object' && kind === 'rock')
  assert.ok(near > ops.findLastIndex(([op]) => op === 'ship'))
  const badges = ops.slice(near).filter(([op, text]) => op === 'fillText' && /^P[1-4]$/.test(text))
  assert.deepEqual(badges.map((op) => op.at(-1)), [1, 1, 1, 1])
})

test('joining just after a gate breaks cannot bring it back in front of the ship', () => {
  const { view, frame } = drawing({ matches: false })
  const r = C.create('race', null, { world: 6 })
  const row = { index: 4, gap: 0.68, half: 0.3, z: 0.998, collected: 0, objects: [] }
  r.rows = [row]
  r.next = 2
  view.reset(r)
  C.boost(r, r.pilots[0])
  C.tick(r, 1 / 60, [0])
  assert.equal(row.broken, 1)
  assert.equal(r.pilots[0].smashes, 1)
  const visible = () => frame(r, 'flight', r.t).some(([op]) => op === 'gate')
  assert.equal(visible(), false)
  C.join(r, 1)
  for (let i = 0; i < 45; i++) {
    C.tick(r, 1 / 60, [0, 0])
    assert.equal(visible(), false)
  }
})

test('resumed rows keep multiplayer masks and cannot follow the next run', () => {
  const { frame, view } = drawing({ matches: false })
  for (const broken of [1, 3]) {
    const r = C.create('race', null)
    C.join(r, 1)
    r.next = 2
    r.rows = [{
      index: 4, gap: 0.3, half: 0.27, broken, z: 1.229,
      objects: [{ type: 'ring', lane: 0.3, touched: 1 }]
    }]
    view.reset(r)
    C.tick(r, 0.04, [0, 0])
    assert.equal(r.rows.length, 0)
    const ops = frame(r, 'flight', r.t)
    assert.equal(ops.filter(([op]) => op === 'gate').length, broken === 3 ? 0 : 2)
    const rings = ops.filter(([op]) => op === 'object')
    assert.equal(rings.length, 1)
    assert.equal(rings[0].at(-1), 0.27)
    C.join(r, 2)
    const joined = frame(r, 'flight', r.t)
    assert.equal(joined.filter(([op]) => op === 'gate').length, broken === 3 ? 0 : 2)
    const next = C.create('race', null)
    view.reset(next)
    assert.ok(!frame(next, 'flight', 0).some(([op]) => op === 'object' || op === 'gate'))
  }
})

test('a drifting rock under Reduce Motion moves to its proper lane without spinning', () => {
  const { frame } = drawing({ matches: true })
  const r = C.create('race', null, { world: 6 })
  const rock = { type: 'rock', touched: 0, lane: 0.21, base: 0, drift: 0.22 }
  r.rows = [{ index: 3, z: 0.8, objects: [rock] }]
  const drawRock = () => frame(r, 'flight', 1).find(([op, kind]) => op === 'object' && kind === 'rock')
  const first = drawRock()
  rock.lane = -0.21
  const second = drawRock()
  assert.ok(second[2] < first[2])
  assert.equal(first[5], second[5])
})

test('four overlapping pilot badges stay together through the centreline', () => {
  const { frame } = drawing({ matches: true })
  const r = C.create('race', null)
  for (const pad of [1, 2, 3]) C.join(r, pad)
  function badges(dx) {
    for (const p of r.pilots) p.lane = dx / (1440 * 0.417)
    const ops = frame(r, 'flight', 1)
    const positions = []
    let x
    for (const [op, value] of ops) {
      if (op === 'translate') x = value
      if (op === 'fillText' && /^P[1-4]$/.test(value)) positions[Number(value[1]) - 1] = Math.round(x)
    }
    return positions
  }
  const left = badges(0)
  assert.equal(left.length, 4)
  assert.equal((left[0] + left[3]) / 2, 720)
  assert.ok(left.slice(1).every((x, i) => x - left[i] >= 44))
  assert.deepEqual(badges(1), left.map((x) => x + 1))
})
