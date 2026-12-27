// Run with node --test. The test pilot uses only steering and boost inputs.
const { test } = require('node:test')
const assert = require('node:assert/strict')
const C = require('../../Cartridges/CometRun/site/circuit.js')
const skyway = require('../../Cartridges/CometRun/site/skyway.js')

function fly(r, until = r.seconds, hunt = 0) {
  const ship = r.pilots[0]
  let axis = 0,
    target
  while (!r.finished && r.t < until) {
    const row = r.rows.find((x) => x.z < 1.024 && !(x.collected & 1))
    if (row) {
      if (!target || !row.objects.includes(target)) {
        const rock = row.objects.find(
          (x) => x.type === 'rock' && !x.touched && Math.abs(ship.lane - x.lane) < 0.7
        )
        target = ship.smashes < hunt && ship.reload < 0.3 && rock ? rock : row.objects[0]
      }
      const delta = target.lane - ship.lane
      axis = C.clamp(delta * 7, -1, 1)
      if (row.z > 0.7 && (target.type === 'rock' || Math.abs(delta) > 0.44)) C.boost(r, ship)
    }
    C.tick(r, 1 / 30, [axis])
  }
}
test('all 14 courses can be three-starred from a stock ship, in order', () => {
  const pilot = C.pilot('Ivy')
  assert.throws(() => C.create('tour', pilot, { level: 1 }))
  for (const [level, stage] of C.tour.entries()) {
    for (const hunt of [0, 22]) {
      const r = C.create('tour', pilot, { level })
      fly(r, stage.seconds, hunt)
      const result = C.finish(r, pilot)
      const wallet = pilot.credits
      assert.equal(C.finish(r, pilot), result)
      assert.equal(pilot.credits, wallet)
      if (pilot.wins[level] === 7) break
    }
    assert.equal(pilot.wins[level], 7, stage.name)
  }
  assert.equal(C.stars(pilot), 42)
  assert.equal(C.cleared(pilot), 14)
})
test('checkpoints resume identical objects, score, timers and random sequence', () => {
  const p = C.pilot('Jun')
  const original = C.create('tour', p)
  fly(original, 40)
  p.live = original
  const copy = C.readPilot(JSON.stringify(p)).live
  fly(original)
  fly(copy)
  assert.deepEqual(copy, original)
  C.finish(original, p)
  assert.equal(p.live, null)
})
test('six independent files, no accidental overspending or stock-mode advantage', () => {
  const save = new Map()
  for (let i = 0; i < 6; i++) {
    const p = C.pilot('Pilot ' + i)
    p.credits = i * 100
    save.set(C.slotKey(i), JSON.stringify(p))
  }
  assert.equal(save.size, 6)
  assert.equal(C.readPilot(null), null)
  assert.throws(() => C.readPilot('{"name":"pilot"}'))
  const p = C.readPilot(save.get(C.slotKey(5)))
  for (const cost of C.prices) {
    const before = p.credits
    assert.equal(C.buy(p, 'drive'), true)
    assert.equal(p.credits, before - cost)
  }
  assert.equal(C.buy(p, 'drive'), false)
  assert.equal(C.buy(p, 'hull'), true)
  const q = C.readPilot(save.get(C.slotKey(0)))
  assert.equal(C.buy(q, 'drive'), false)
  assert.equal(q.name, 'Pilot 0')
  assert.ok(C.create('tour', p).cooldown < C.create('tour', q).cooldown)
  assert.ok(C.create('endless', p).maxHP > C.create('endless', q).maxHP)
  for (const kind of ['daily', 'race']) {
    assert.deepEqual(C.create(kind, p).specs, C.create(kind, q).specs)
  }
})
test('daily routes repeat across pilots, rotate by local date, keep the better result', () => {
  const p = C.pilot('G')
  const a = C.create('daily', p, { date: 20261216 }),
    b = C.create('daily', C.pilot('E'), { date: 20261216 })
  fly(a)
  fly(b)
  assert.deepEqual(a, b)
  assert.equal(a.t, 150)
  const next = C.create('daily', p, { date: 20261217 })
  assert.notEqual(next.startWorld, a.startWorld)
  C.finish(a, p)
  const retry = C.create('daily', p, { date: 20261216 })
  C.tick(retry, 60, [])
  C.finish(retry, p)
  assert.equal(p.daily.score, a.pilots[0].score)
})
test('endless changes sectors, outlasts the campaign finale and ends on hull loss', () => {
  const p = C.pilot('Zee')
  const r = C.create('endless', p, { seed: 27 })
  const initial = C.difficulty(r)
  fly(r, 280)
  assert.equal(r.finished, false)
  assert.ok(r.sector >= 7 && C.difficulty(r) > initial)
  C.tick(r, 180, [])
  assert.ok(r.finished && !r.pilots[0].hp)
  C.finish(r, p)
  assert.equal(p.endless, r.pilots[0].score)
  assert.ok(p.seconds >= 280)
})
test('drop-in stays in race mode, with the classic first ring and no hull limit', () => {
  const r = C.create('race', null)
  C.tick(r, 2.8, [])
  assert.equal(r.pilots[0].score, 100)
  for (let i = 0; i < 5; i++) C.join(r, i)
  assert.equal(r.pilots.length, 4)
  C.tick(r, 58, [])
  assert.equal(r.t, 60)
  const p = C.pilot('Sol')
  const solo = C.create('tour', p)
  C.join(solo, 1)
  assert.equal(solo.pilots.length, 1)
  C.tick(solo, 55, [])
  assert.equal(C.finish(solo, p).won, false)
  assert.equal(C.cleared(p), 0)
})
test('replays follow a saved best without changing physics or being replaced by a lower score', () => {
  const p = C.pilot('Orchid')
  const best = C.create('tour', p)
  fly(best)
  C.finish(best, p)
  const restored = C.readPilot(JSON.stringify(p))
  const flight = C.create('tour', restored)
  C.tick(flight, 5.01, [-1])
  const before = JSON.stringify(flight)
  const rival = C.ghost(flight, restored)
  assert.ok(rival && Math.abs(rival.lane) <= 1 && rival.delta < 0)
  assert.equal(JSON.stringify(flight), before)
  restored.showGhost = false
  assert.equal(C.ghost(flight, restored), null)
  C.finish(flight, restored)
  assert.deepEqual(restored.ghosts, p.ghosts)
  assert.equal(C.ghost(C.create('race', null), p), null)
})

test('long races share all seven skies but never spend credits or use solo upgrades', () => {
  for (let world = 0; world < C.worlds.length; world++) {
    const r = C.create('race', null, { world, seconds: 150 })
    C.join(r, 1)
    C.join(r, 2)
    C.join(r, 3)
    C.tick(r, 149, [0, 1, -1, 0.33])
    assert.equal(r.world, world)
    assert.equal(r.finished, false)
    assert.ok(r.pilots.every((p) => p.hp === 5 && p.hits > 0))
    C.tick(r, 2, [])
    assert.ok(r.finished)
    assert.equal(C.finish(r, null).credits, 0)
  }
})

test('version 2 pilots keep their routes, ghosts, unlocked Cup and current checkpoint', () => {
  const old = C.pilot('Fern')
  delete old.circuit
  old.credits = 123
  old.wins = Array(12).fill(7)
  old.best = old.wins.map((_, i) => 1000 + i)
  old.ghosts = old.wins.map((_, i) => ({ lanes: [20 + i], scores: [100 + i] }))
  old.live = C.create('tour', C.pilot('Fern'))
  Object.assign(old.live, { level: 10, seconds: 210, t: 42, sector: 1, world: 1 })
  delete old.live.layout
  const p = C.readPilot(JSON.stringify(old))
  assert.equal(p.credits, 123)
  assert.equal(C.stars(p), 36)
  assert.equal(C.nextCourse(p), 2)
  assert.equal(C.tour[p.live.level].name, 'Relay Run')
  assert.equal(C.sectorLength(p.live), 42)
  assert.equal(C.tour[13].name, 'Starfall Cup')
  assert.equal(p.best[13], 1011)
  assert.equal(p.ghosts[3].lanes[0], 22)
  assert.equal(p.wins[2], undefined)
  assert.equal(p.wins[5], undefined)
  assert.ok(C.unlocked(p, 13))
  const twice = C.readPilot(JSON.stringify(p))
  assert.equal(twice.live.level, 12)
  assert.equal(twice.ghosts[13].scores[0], 111)
  assert.equal(C.create('tour', twice, { level: 13 }).seed, 1007 + 421 * 11)
  p.wins[2] = 7
  assert.equal(C.nextCourse(p), 5)
  p.wins[5] = 7
  assert.equal(C.stars(p), 42)
  const newer = C.pilot('Ace')
  newer.wins = [1, 1]
  assert.throws(() => C.create('tour', newer, { level: 3 }), /locked/)
  assert.equal(C.create('tour', newer, { level: 2 }).world, 5)
})

test('both night races and both night campaigns have distinct, repeatable formations', () => {
  assert.equal(C.worlds.filter((w) => w.night).length, 2)
  const p = C.pilot('Kay')
  p.wins = Array(C.tour.length).fill(1)
  for (const level of [2, 5]) {
    const world = C.tour[level].world
    const r = C.create('race', null, { world })
    assert.ok(C.worlds[world].night)
    assert.equal(C.pattern(r), C.pattern(C.create('tour', p, { level })))
    let fork = 0,
      gates = 0,
      moving = 0
    for (let n = 0; n < 240; n++) {
      C.tick(r, 0.25, [0])
      if (r.rows.some((row) => row.objects.filter((o) => o.type !== 'rock').length > 1)) fork++
      if (r.rows.some((row) => row.gap !== undefined)) gates++
      if (r.rows.some((row) => row.objects.some((o) => o.drift))) moving++
    }
    assert.ok(level === 2 ? fork > 0 : gates > 0 && moving > 0)
    const repeat = C.create('race', null, { world })
    for (let n = 0; n < 240; n++) C.tick(repeat, 0.25, [0])
    assert.deepEqual(repeat, r)
  }
})

test('a light stick moves early, small drift stays quiet, and braking keeps taps precise', () => {
  for (const n of [-0.08, 0, 0.01, 0.085]) assert.equal(C.steering(n), 0)
  assert.ok(C.steering(0.13) > 0)
  assert.ok(C.steering(0.32) > 0.32)
  assert.equal(C.steering(-0.9), -1)
  const r = C.create('race', null)
  C.tick(r, 0.05, [1])
  assert.ok(r.pilots[0].speed > 1.25)
  C.tick(r, 0.075, [-1])
  assert.ok(r.pilots[0].speed < -1)
  C.tick(r, 0.15, [0])
  assert.ok(Math.abs(r.pilots[0].speed) < 0.02)
})

test('the ship, pointer and hit plane agree through every bend, climb and boost', () => {
  for (const [world] of C.worlds.entries()) {
    for (let t = 0; t <= 32; t += 0.31)
      for (const boost of [0, 0.5, 1]) {
        const c = skyway.camera({ t, world }, true, boost)
        for (const lane of [-1, -0.5, 0, 0.5, 1]) {
          let y = 0
          for (let i = 0; i < 65; i++) {
            const p = skyway.point(c, 1, 1, lane, i / 64)
            assert.ok(p.y > y && p.x > 0 && p.x < 1 && p.k > 0)
            y = p.y
          }
          const hit = skyway.point(c, 1, 1, lane, 1)
          assert.equal(hit.x, 0.5 + 0.417 * lane)
          assert.equal(hit.y, 0.795)
          assert.equal(hit.k, 1)
        }
        assert.deepEqual(skyway.camera({ t, world }, false, boost), {
          curve: 0,
          bend: 0,
          lift: 0,
          bank: 0,
          power: 0
        })
      }
  }
})

test('damaged ghosts and unknown future save formats never replace a pilot', () => {
  for (const change of [{ circuit: 3 }, { ghosts: {} }, { ghosts: [{ lanes: [12], scores: [] }] }]) {
    assert.throws(() => C.readPilot(JSON.stringify({ ...C.pilot('Frost'), ...change })), /Unreadable/)
  }
})

test('format 2 frozen continuation and uninterrupted control finish with identical awards', () => {
  const sample = i => require('../Saves/fixtures/ivy-0' + i + '.json').entries[0].payload
  const copy = x => JSON.parse(JSON.stringify(x))
  const local = C.pilot('Ivy')
  assert.deepEqual(copy(local),sample(1))
  local.live = C.create('tour',local,{date:20261225})
  fly(local.live,40)
  const remote = C.readPilot(JSON.stringify(sample(2)))
  assert.deepEqual(copy(local),remote)
  assert.equal(remote.live.pilots[0].score,12900)
  for (const pilot of [local,remote]) {
    fly(pilot.live)
    C.finish(pilot.live,pilot)
    assert.equal(pilot.live,null)
    assert.equal(pilot.best[0],33460)
    assert.equal(C.stars(pilot),3)
    assert.equal(pilot.credits,113)
    assert.equal(pilot.ghosts[0].lanes.length,450)
    assert.deepEqual(copy(pilot),sample(3))
  }
})
