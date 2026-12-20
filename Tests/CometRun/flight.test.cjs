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
        for (const x of [0, 1]) {
          const edge = S.point(c, 1, 1, (x - p.x) / dx, S.depth)
          assert.ok(edge.y >= 1)
        }
      }
    }
  }
})

// Exercise the shipped renderer with unloaded artwork. Observe commands, not
// pixels. Browser and packaged checkpoints cover visual quality and timing.
function drawing(reduced) {
  const ops = []
  const surface = {
    globalAlpha: 1,
    measureText: (s) => ({ width: s.length * 13 }),
    createLinearGradient: () => ({ addColorStop() {} }),
    createRadialGradient: () => ({ addColorStop() {} })
  }
  const ctx = new Proxy(surface, {
    get(target, name) {
      return target[name] ?? ((...args) => {
        if (['translate', 'ellipse', 'rotate', 'fillText', 'lineTo'].includes(name))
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
    const paint = f.object
    f.object = (...parameters) => {
      ops.push(['object', ...parameters])
      paint(...parameters)
    }
    return f
  }
  const view = env.flightView(canvas)
  const frame = (r, page, t, ghost) => {
    ops.length = 0
    const before = JSON.stringify(r)
    view.draw(r, page, t, 1 / 60, 0, ghost)
    assert.equal(JSON.stringify(r), before)
    return ops.slice()
  }
  return { view, frame }
}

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
  r.t += 0.3
  assert.ok(!frame(r, 'flight', 2).some(follows))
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
