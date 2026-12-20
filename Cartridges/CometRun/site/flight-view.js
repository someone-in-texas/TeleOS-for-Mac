'use strict'
function flightView(canvas) {
  const ctx = canvas.getContext('2d')
  const colors = ['#5df9ff', '#ff74cd', '#aaff75', '#ffda54']
  const reduced = matchMedia('(prefers-reduced-motion: reduce)')
  const fleet = flightFleet(ctx, { glow, ellipse, shape, path })
  const road = flightRoad(ctx, { glow, ellipse, shape, path }, fleet, reduced)
  const powerColors = fleet.powers
  const point = road.point
  const vapor = [],
    departing = [],
    foreground = [],
    passes = [],
    thrust = [0, 0, 0, 0],
    turn = [0, 0, 0, 0]
  const sparks = [],
    labels = [],
    trails = [[], [], [], []]
  let w,
    h,
    u,
    clock = 0,
    shake = 0,
    flash = 0,
    shock = 0,
    shockLane = 0,
    sky = 0,
    high = 0
  let resolution = 1,
    sampleStart = 0,
    frames = 0
  function fit() {
    w = innerWidth
    h = innerHeight
    u = Math.min(w / 1440, h / 810)
    resolution = 1
    buffer()
    reset()
  }
  function buffer() {
    const ratio = resolution * Math.min(devicePixelRatio || 1, Math.sqrt(8294400 / (w * h)))
    canvas.width = Math.round(w * ratio)
    canvas.height = Math.round(h * ratio)
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0)
  }
  // On a slow display path, spend pixels on responsiveness. Only the moving
  // scene changes resolution. Text, input coordinates and collisions never do.
  function budget(playing) {
    const now = Date.now()
    if (!playing || !sampleStart || now - sampleStart > 2500) {
      sampleStart = playing ? now : 0
      frames = 0
      if (!playing && resolution < 1) {
        resolution = 1
        buffer()
      }
      return
    }
    frames++
    const elapsed = now - sampleStart
    if (elapsed < 1200) return
    if (frames * 1000 < elapsed * 47 && resolution > 0.6 && canvas.width > 1350) {
      resolution = Math.max(0.6, (resolution * 1280) / canvas.width, resolution * 0.76)
      buffer()
    }
    sampleStart = now
    frames = 0
  }
  function reset(r) {
    if (r) {
      departing.length = 0
      trackRows(r)
      sky = r.world
      road.update(r, w, h, u, r.t, 0)
    }
    for (const t of trails) t.length = 0
    sparks.length = labels.length = vapor.length = passes.length = 0
    thrust.fill(0)
    turn.fill(0)
    shake = flash = shock = high = 0
  }
  addEventListener('resize', fit)
  fit()
  function path(points, color, width) {
    ctx.beginPath()
    for (const p of points) ctx.lineTo(p.x, p.y)
    ctx.strokeStyle = color
    ctx.lineWidth = width
    ctx.stroke()
  }
  function shape(color, coords) {
    ctx.fillStyle = color
    ctx.beginPath()
    for (let i = 0; i < coords.length; i += 2) ctx.lineTo(coords[i], coords[i + 1])
    ctx.closePath()
    ctx.fill()
  }
  function ellipse(x, y, rx, ry, color) {
    ctx.beginPath()
    ctx.ellipse(x, y, rx, ry, 0, 0, Math.PI * 2)
    ctx.fillStyle = color
    ctx.fill()
  }
  function glow(x, y, r, color) {
    const g = ctx.createRadialGradient(x, y, 0, x, y, r)
    g.addColorStop(0, color)
    g.addColorStop(1, 'transparent')
    ellipse(x, y, r, r, g)
  }

  function gate(row, z, panel, rails) {
    for (const side of [-1, 1]) {
      const a = point(row.gap + side * row.half, z),
        b = point(1.04 * side, z)
      const k = a.k * u,
        y = a.y - k * 40
      ctx.save()
      const tilt = (b.y - a.y) / (b.x - a.x)
      ctx.transform(1, tilt, 0, 1, 0, -tilt * a.x)
      ctx.globalAlpha = panel
      ctx.fillStyle = '#5c0d36c9'
      ctx.fillRect(a.x, y - k * 36, b.x - a.x, k * 72)
      ctx.globalAlpha = rails
      for (const dy of [-36, -28, 28, 36]) {
        const points = [
          { x: a.x, y: y + dy * k },
          { x: b.x, y: y + dy * k }
        ]
        path(points, '#ff126078', k * 13)
        path(points, '#ff4e7c', k * 6)
        path(points, '#fff2ef', k * 2)
      }
      ctx.globalAlpha = panel
      for (let i = a.x + side * 16 * k; (b.x - i) * side > 18 * k; i += side * 54 * k) {
        shape('#ff4488', [
          i,
          y,
          i + 15 * k * side,
          y - 16 * k,
          i + 25 * k * side,
          y - 16 * k,
          i + 10 * k * side,
          y,
          i + 25 * k * side,
          y + 16 * k,
          i + 15 * k * side,
          y + 16 * k
        ])
      }
      glow(a.x, y, 65 * k, '#ff1049c5')
      ctx.globalAlpha = rails
      ctx.fillStyle = '#ffe8ed'
      ctx.fillRect(a.x - 3 * k, y - 44 * k, 6 * k, 88 * k)
      ctx.restore()
    }
  }
  // The callback runs inside the existing collision step. Read the touched
  // hoop while it is still there, without retaining a row or moving a hit.
  function afterglow(r, p) {
    for (const row of r.rows) {
      if (Math.abs(row.z - 1) > 0.05) continue
      const item = row.objects.find((o) =>
        o.type === 'ring' && (o.touched & (1 << p.i)) && Math.abs(o.lane - p.lane) < 0.058
      )
      if (!item) continue
      const origin = r.distance - row.z
      if (!passes.some((s) => s.lane === item.lane && Math.abs(s.origin - origin) < 0.001))
        passes.push({ origin, lane: item.lane, time: r.t })
      if (passes.length > 8) passes.shift()
      break
    }
  }
  function hoops(r) {
    for (let i = passes.length - 1; i >= 0; i--) {
      const s = passes[i]
      const age = (r.t - s.time) / 0.31
      const z = r.distance - s.origin
      if (age >= 1) {
        passes.splice(i, 1)
        continue
      }
      const q = point(s.lane, z)
      const size = q.k * u
      ctx.save()
      ctx.translate(q.x, q.y)
      ctx.scale(size, size)
      ctx.globalAlpha = 1 - age
      ctx.save()
      ctx.translate(0, 48)
      ctx.scale(1, 0.22)
      glow(0, 0, 160, '#ffbf379e')
      ctx.restore()
      const a = (age * 2.24 + 0.17) * Math.PI
      ctx.beginPath()
      ctx.ellipse(0, 0, 89, 77, 0, a, a + 2 * Math.PI)
      ctx.lineWidth = 7
      ctx.strokeStyle = '#ffb946ab'
      ctx.stroke()
      ctx.beginPath()
      ctx.ellipse(0, 0, 89, 77, 0, a - 1.74, a)
      ctx.lineWidth = 4
      ctx.strokeStyle = '#ffffdf'
      ctx.stroke()
      ctx.translate(89 * Math.cos(a), 77 * Math.sin(a))
      glow(0, 0, 38, '#ffed85cf')
      shape('#fffef2', [0, -21, 4, -4, 16, 0, 4, 4, 0, 21, -4, 4, -16, 0, -4, -4])
      ctx.restore()
    }
  }
  function marker(text, x, y, tint, width) {
    ctx.save()
    ctx.translate(x, y)
    ctx.scale(u, u)
    shape('#100f30eb', [-width, -11, 4 - width, -15, width, -15, width, 11, width - 4, 15, -width, 15])
    ctx.textAlign = 'center'
    ctx.fillStyle = tint
    ctx.font = 'italic 900 21px system-ui'
    ctx.fillText(text, 0, 8)
    ctx.restore()
  }
  function event(action, p, points, r) {
    if (action === 'perfect' && r && !reduced.matches) afterglow(r, p)
    if (action === 'sector' || action === 'gate') return
    const pos = point(p.lane, 1)
    const drive = action === 'boost' || action === 'star'
    if (!reduced.matches && (drive || ['smash', 'crash', 'bolt'].includes(action))) {
      const count = drive ? 6 : 5
      const anchors = CometPorts[fleet.bank(turn[p.i])]
      for (let j = 0; j < count; j++) {
        const side = j % 2 ? 1 : -1
        const i = (j % 2) * 2
        vapor.push({
          x: pos.x + (drive ? anchors[i] * 168 : side * 13) * u,
          y: pos.y + (drive ? anchors[i + 1] * 168 : -17) * u,
          vx: (drive ? 65 : 142) * side + 38 * Math.sin(j),
          vy: drive ? 225 + 27 * j : Math.sin(2.7 * j) * 104 - 64,
          size: drive ? 128 : 166,
          life: drive ? 0.48 : 0.68,
          age: -0.035 * j,
          id: j,
          world: sky,
          angle: j * 1.443,
          alpha: drive ? 0.52 : 0.75
        })
      }
      if (vapor.length > 44) vapor.splice(0, vapor.length - 44)
    }
    if (action === 'boost') return
    const tint =
      powerColors[action] || (action === 'crash' ? '#ff466b' : action === 'smash' ? '#75ffff' : '#ffe371')
    if (action === 'crash') {
      shake = 0.21
      flash = reduced.matches ? 0.07 : 0.28
    }
    if (action === 'bolt') {
      shockLane = p.lane
      shock = 0.44
    }
    let tag =
      { perfect: 'PERFECT', smash: 'SMASH', magnet: 'MAGNET', bolt: 'PULSE', repair: 'REPAIR', star: 'NOVA' }[
        action
      ] || ''
    if (points) {
      if (action === 'repair' && points >= 180 * Circuit.factor(p)) tag = 'BONUS'
      // A magnet can pull a whole row of crystals in on the same frame.
      const burst = points > 0 && labels.find((s) => s.pilot === p.i && s.life > 0.54 && s.points > 0)
      if (burst) {
        burst.points += points
        if (tag) {
          burst.tag = tag
          burst.tint = tint
        }
      } else {
        if (labels.length >= 16) labels.shift()
        const joinHint = r?.kind === 'race' && r.pilots.length < 4 && r.t <= 7
        const y = pos.y + (joinHint ? 88 : 135) * u
        labels.push({ pilot: p.i, x: pos.x, y, joinHint, tint, life: 0.71, tag, points })
      }
    }
    const n = reduced.matches ? 3 : action === 'crash' ? 24 : 14
    if (sparks.length + n > 100) sparks.splice(0, sparks.length + n - 100)
    for (let i = 0; i < n; i++) {
      const a = Math.random() * Math.PI * 2,
        v = 50 + Math.random() * 350
      if (!reduced.matches) sparks.push({ x: pos.x, y: pos.y, vx: v * Math.cos(a), vy: v * Math.sin(a), life: 0.44, tint })
    }
  }
  function poster() {
    const x = w * 0.74
    const y = h * 0.413 + Math.sin(clock * 1.6) * 8 * u
    const size = u * 541
    const roll = -0.344 + 0.03 * Math.sin(clock)
    // Work in the portrait's coordinates, so both jets pass through the
    // opening even as the ship rolls. The rim nearest the ship hides them.
    const [lx, ly, rx, ry, dx, dy] = CometPorts[25]
    const distance = 0.42 / Math.hypot(dx, dy)
    const radius = 1.49 * u
    function hoop(front) {
      ctx.save()
      ctx.translate(size * ((lx + rx) / 2 + dx * distance), size * ((ly + ry) / 2 + dy * distance))
      ctx.rotate(-Math.PI / 2)
      ctx.scale(1, 0.88)
      if (front) fleet.ringFront(0, 0, radius, clock)
      else fleet.object('ring', 0, 0, radius, clock)
      ctx.restore()
    }
    ctx.save()
    ctx.translate(x, y)
    ctx.scale(u, u)
    glow(15, -47, 358, '#ff8a4739')
    // Sunset slivers echo the rising line of the wing and the logotype.
    for (let i = 0; i < 4; i++) {
      const left = -179 - i * 22
      const low = 65 + i * 26
      shape(i % 2 ? '#ffca6d7b' : '#ff9f5571', [
        left, low, 387, low - 294 - i * 29, left + 144, low - 58
      ])
    }
    ctx.restore()
    ctx.save()
    ctx.translate(x, y)
    ctx.rotate(roll)
    hoop(false)
    fleet.ship(0, 0, 0, size, 0, colors[0], false, clock, 0, false, {
      sky: '#ffe6a7', reflection: '#ffffff', bounce: '#f66767', energy: 0.9, reduced: reduced.matches
    })
    hoop(true)
    ctx.restore()
    for (let i = 0; i < 3; i++) {
      fleet.object(
        'crystal',
        x + (219 + 51 * i) * u,
        y - (118 + i * 46 - 5 * Math.sin(clock * 1.9 + i)) * u,
        (0.635 - 0.099 * i) * u,
        clock + i
      )
    }
  }
  function hangar(paint) {
    const x = w * 0.5 - 328 * u
    const y = h * 0.346
    ctx.save()
    ctx.translate(x, y)
    ctx.scale(u, u)
    // Neutral overhead diffusion and an inscribed turntable. Keep coloured
    // strip lights below the projected wing so finishes can be judged here.
    glow(0, -10, 264, '#d5f4ff7a')
    ellipse(0, 118, 241, 36, '#080d26e0')
    const deck = ctx.createLinearGradient(0, 55, 0, 148)
    deck.addColorStop(0, '#d7e2ef')
    deck.addColorStop(0.59, '#546286')
    deck.addColorStop(1, '#24254a')
    ellipse(0, 106, 241, 36, deck)
    for (const [width, height, line] of [[237, 35, '#a4dfff'], [193, 28, '#bcd4ef']]) {
      ellipse(0, 106, width, height, '#12153168')
      ctx.strokeStyle = line
      ctx.lineWidth = 2
      ctx.stroke()
    }
    for (let i = 0; i < 36; i++) {
      const a = i * Math.PI / 18
      const c = Math.cos(a)
      const s = Math.sin(a)
      path([{ x: 211 * c, y: 106 + 31 * s }, { x: 226 * c, y: 106 + 33 * s }], '#d2faff', i % 3 ? 2 : 6)
    }
    ellipse(0, 102, 150, 21, '#1617338c')
    for (const edge of [-1, 1]) {
      const dx = edge * 217
      glow(dx, 119, 42, '#55cfff9e')
      shape('#efffff', [dx, 129, dx - 88 * edge, 140, dx - 61 * edge, 139, dx, 132])
    }
    ctx.restore()
    fleet.ship(
      x, y - (10 - Math.sin(clock * 1.6) * 7) * u, 0, 398 * u, paint, colors[0], false, clock,
      -0.21 + 0.097 * Math.sin(clock * 0.75), false,
      { hangar: true, sky: '#ffffff', bounce: '#c4d6fa', reflection: '#f5ffff', energy: 0.63,
        reduced: reduced.matches }
    )
  }
  // Project labels to non-overlapping intervals. Pool neighbours whose
  // ideal positions overlap and centre the group on their ships. This
  // stays continuous when a close pack crosses the middle of the screen.
  function spread(items) {
    const clusters = []
    let span = 0
    for (const item of items.sort((a, b) => a.x - b.x)) {
      item.offset = span + item.radius
      span += item.radius * 2
      let origin = item.x - item.offset
      const group = [item]
      while (clusters.length && clusters[clusters.length - 1].origin > origin) {
        const left = clusters.pop()
        const count = group.length + left.group.length
        origin += (left.origin - origin) * (left.group.length / count)
        group.push(...left.group)
      }
      clusters.push({ origin, group })
    }
    for (const { origin, group } of clusters)
      for (const item of group) item.x = item.offset + Circuit.clamp(origin, 0, w - span)
    return items
  }
  function pilot(r, p, dt, world) {
    const { x, y } = point(p.lane, 1)
    const i = p.i
    const flare = p.star > 0 ? '#ff81f1' : colors[i]
    const powered = p.shield > 0 || p.star > 0
    const livery = i === 0 ? r.paint : fleet.paints[i]
    const size = u * (r.pilots.length > 1 ? 155 : 168)
    const still = reduced.matches
    const lean = Circuit.clamp(p.speed * 0.53, -1, 1)
    turn[i] = still ? 0 : turn[i] + (lean - turn[i]) * (1 - Math.exp(-dt * 17))
    thrust[i] = still ? +powered : thrust[i] + (+powered - thrust[i]) * (1 - Math.exp(-dt * (powered ? 26 : 9)))
    const light = road.light(p.lane, 1)
    light.boost = thrust[i]
    const hover = y + (still ? 0 : Math.sin(clock * 3 + i) * u * 3)
    const ground = y + u * 45
    ellipse(x, ground, size * 0.43, u * 12, '#10092356')
    ellipse(x, ground, size * 0.28, u * 6, '#10092371')
    if (sky === 6 || sky === 1 || sky === 5) {
      ctx.save()
      ctx.globalAlpha = (sky === 6 ? 0.23 : 0.125) * (0.78 + 0.36 * light.energy)
      // Two fractures interrupt the reflected silhouette, keeping it
      // distinct from the ship and at the same height above the surface.
      ctx.beginPath()
      for (const [dy, length] of [[53, 23], [78, 13], [95, 29]])
        ctx.rect(x - size / 2, y + u * dy, size, u * length)
      ctx.clip()
      fleet.ship(x, y + u * 86, turn[i], size, livery, flare, false, clock, null, true, light)
      ctx.restore()
    }
    const tail = trails[i]
    if (still) tail.length = 0
    else {
      for (const pt of tail) pt.life -= dt
      while (tail.length && (tail[0].life <= 0 || tail.length >= 46)) tail.shift()
      if (dt > 0) {
        const ports = CometPorts[fleet.bank(turn[i])]
        tail.push({ x, y: hover, ports, life: 0.27 })
      }
      // A single shared pose anchors both the core and the lingering trail.
      for (const port of [0, 2]) {
        const trail = tail.map((pt) => ({
          x: pt.x + size * pt.ports[port] + (0.27 - pt.life) * 910 * u * pt.ports[4],
          y: pt.y + size * pt.ports[port + 1] + (0.27 - pt.life) * 746 * u
        }))
        path(trail, flare + '39', u * (12 + thrust[i] * 15))
        path(trail, flare + '61', u * (4 + thrust[i] * 6))
      }
    }
    if (p.magnet > 0) {
      ellipse(x, ground, 122 * u, 16 * u, '#a152fb45')
      ctx.lineWidth = 2 * u
      ctx.strokeStyle = '#d8adff'
      ctx.stroke()
    }
    if (p.invulnerable > 0) {
      // Continuous outline in place of the previous rapid opacity flash.
      ctx.beginPath()
      ctx.ellipse(x, hover, size * 0.5, size * 0.43, 0, Math.PI * 0.99, Math.PI * 2.01)
      ctx.lineWidth = 4 * u
      ctx.strokeStyle = '#ff9878'
      ctx.stroke()
    }
    if (world.night) glow(x, y, 96 * u, flare + '3d')
    fleet.ship(x, hover, turn[i], size, livery, flare, powered, clock, null, false, light)
  }
  // Keep only the rows just behind the pilot. A checkpoint can resume one
  // tick before a row leaves the simulation, so prime this list on reset too.
  const gatePlane = 1
  function trackRows(r) {
    const distance = Skyway.distance(r)
    for (const row of r.rows) {
      if (row.z < gatePlane) break
      // A late join must not restore a fence the whole crew already broke.
      if (!departing.some((s) => s.row === row))
        departing.push({ row, origin: distance - row.z, pilots: r.pilots.length })
    }
    return distance
  }
  // The camera overtakes each row after the ship does. Ease the change of
  // layer by distance so it also holds still on a paused frame.
  function crossing(z, start, span) {
    const t = Circuit.clamp((z - start) / span, 0, 1)
    return t * t * (3 - 2 * t)
  }
  function paintRow(r, world, row, z, pilots) {
    if (row.gap !== undefined && (row.broken || 0) !== (1 << pilots) - 1) {
      const mix = crossing(z, gatePlane, 0.09)
      const rails = 0.68 * mix
      // The front stroke covers part of the back one. Compensate for that
      // overlap so the bright rails don't pulse during the transition.
      if (mix < 1) gate(row, z, 1 - mix, (1 - mix) / (1 - rails))
      if (mix > 0) foreground.push(() => gate(row, z, 0.35 * mix, rails))
    }
    // The final item or rock check can start at 1.034. Allow one more
    // substep at top speed. Shadows and reflections stay on the road.
    const mix = crossing(z, 1.045, 0.07)
    for (const o of row.objects) {
      if (o.touched && pilots === 1) continue
      const lane = o.drift && z !== row.z
        ? Circuit.clamp(o.base + o.drift * Math.sin(z * 5 + row.index), -0.95, 0.95)
        : o.lane
      const q = point(lane, z),
        f = q.k * u
      const tint = powerColors[o.type] || (o.type === 'rock' ? '#ff3154' : '#ffce38')
      const opacity = o.touched ? 0.27 : 1
      ctx.globalAlpha = opacity
      ellipse(q.x, q.y + f * 25, 49 * f, 10 * f, '#19072991')
      ellipse(q.x, q.y + f * 22, 42 * f, 5 * f, tint + '5c')
      const y = q.y - f * (o.type === 'ring' ? 0 : 36)
      const phase = reduced.matches ? o.base ?? lane : lane
      const spin = clock + phase * 4 + row.index * 1.35
      const lit = world.night
        ? 0.2 +
          0.8 * Math.max(...r.pilots.map((p) => Math.max(0, 1 - Math.abs(p.lane - lane) * 2.9) * z))
        : 0
      if ((world.night || sky === 1 || sky === 2) && z > 0.23) {
        // Two narrow coloured facets cannot be mistaken for pickups.
        const size = (o.type === 'ring' ? 84 : o.type === 'rock' ? 46 : 19) * f
        const base = q.y + f * 32
        const color = tint + (world.night ? '50' : '32')
        shape(color, [q.x - size, base, q.x + size, base, q.x + size * 0.52, base + 9 * f, q.x, base + 7 * f])
        ellipse(q.x, base + 15 * f, size * 0.5, 2 * f, color)
      }
      // A hoop leaves the cockpit visible through its center. Solid
      // silhouettes need a lighter touch to keep both engines in view.
      const limit = o.type === 'ring' ? 0.72 : o.type === 'crystal' ? 0.54 : 0.37
      const front = Math.min(opacity, limit) * mix
      if (mix < 1) {
        ctx.globalAlpha = opacity * (1 - mix) / (1 - front)
        fleet.object(o.type, q.x, y, f, spin, row.index, lit)
      }
      if (front > 0)
        foreground.push(() => {
          ctx.globalAlpha = front
          fleet.object(o.type, q.x, y, f, spin, row.index, lit)
        })
      ctx.globalAlpha = 1
    }
  }
  function paintRows(r, world) {
    const distance = trackRows(r)
    for (let i = r.rows.length - 1; i >= 0; i--) {
      const row = r.rows[i]
      if (row.z >= gatePlane) break
      paintRow(r, world, row, row.z, r.pilots.length)
    }
    // Continue from the last physical distance in the same far-to-near
    // order. Never put a missed item back into the collision or save data.
    for (let i = departing.length - 1; i >= 0; i--) {
      const { row, origin, pilots } = departing[i]
      const z = r.rows.includes(row) ? row.z : distance - origin
      if (z >= Skyway.depth) {
        departing.splice(i, 1)
        continue
      }
      // Both gate ends bound the bank. Include the largest halo (87),
      // its height above the road (36) and a little room for shake.
      const a = point(-1.04, z), b = point(1.04, z)
      if (Math.min(a.y, b.y) - 128 * u * a.k <= h) paintRow(r, world, row, z, pilots)
    }
  }
  function draw(r, page, t, dt, paint, ghost) {
    budget(page === 'flight')
    ctx.clearRect(0, 0, w, h)
    clock = reduced.matches ? 0 : t
    if (page === 'title') return poster()
    if (page === 'hangar') return hangar(paint)
    if (!r || !['flight', 'paused', 'finish'].includes(page)) return
    const world = Circuit.worlds[r.world]
    const p1 = r.pilots[0]
    shake = Math.max(0, shake - dt)
    flash = Math.max(0, flash - dt)
    shock = Math.max(0, shock - dt)
    const boost = r.pilots.some((p) => p.shield > 0 || p.star > 0)
    high += ((boost ? 1 : 0) - high) * (1 - Math.exp(-(boost ? 14 : 6) * dt))
    sky = r.world
    road.update(r, w, h, u, clock, high, resolution)
    if (reduced.matches) passes.length = sparks.length = vapor.length = 0
    ctx.save()
    if (!reduced.matches && shake)
      ctx.translate(Math.sin(clock * 187) * shake * u * 19, Math.sin(clock * 144) * shake * u * 10)
    road.draw(r)
    if (passes.length) hoops(r)
    if (shock > 0 && !reduced.matches) {
      const pos = point(shockLane, 1)
      ctx.globalAlpha = shock * 2
      ellipse(pos.x, pos.y, (0.45 - shock) * 1400 * u, (0.45 - shock) * 790 * u, '#21f2ff20')
      ctx.strokeStyle = '#adffff'
      ctx.lineWidth = 5 * u
      ctx.stroke()
      ctx.globalAlpha = 1
    }
    paintRows(r, world)
    const pending = r.rows.find((row) => row.z < 0.975 && !(row.collected & 1))
    if (pending && r.kind !== 'race') {
      const target = pending.objects[0]
      if (target.type !== 'rock') {
        const q = point(target.lane, 1)
        const color = powerColors[target.type] || '#ffdb62'
        const dx = u * 12,
          y = q.y + u * 54
        shape(color, [q.x - dx, y + dx, q.x, y, q.x + dx, y + dx, q.x, y + dx * 0.67])
      }
    }
    if (ghost && Math.abs(p1.lane - ghost.lane) > 0.14) {
      const q = point(ghost.lane, 1)
      ctx.save()
      ctx.globalAlpha = 0.42
      fleet.ship(q.x, q.y, reduced.matches ? 0 : ghost.speed * 0.48, 133 * u, 5, '#c1abff', false,
        clock, null, false, { reduced: reduced.matches })
      ctx.globalAlpha = 0.86
      marker('BEST', q.x, q.y - 55 * u, '#efe2ff', 36)
      ctx.restore()
    }
    for (let i = vapor.length - 1; i >= 0; i--) {
      const s = vapor[i]
      s.age += dt
      if (s.age < 0) continue
      if (s.age >= s.life) {
        vapor.splice(i, 1)
        continue
      }
      const f = s.age / s.life
      fleet.vapor(
        s.x + u * s.vx * s.age,
        s.y + u * s.vy * s.age,
        s.world,
        s.id,
        u * s.size * (0.27 + f),
        s.alpha * Math.sin(Math.PI * Math.sqrt(f)),
        s.angle + s.age
      )
    }
    for (const p of r.pilots) pilot(r, p, dt, world)
    for (const paintFront of foreground) paintFront()
    foreground.length = 0
    ctx.globalAlpha = 1
    if (r.pilots.length > 1) {
      const badges = r.pilots.map((p) => ({ ...point(p.lane, 1), i: p.i, radius: 24 * u }))
      for (const { x, y, i } of spread(badges))
        marker('P' + (i + 1), x, y - 71 * u, colors[i], 22)
    }
    if (flash) {
      const g = ctx.createRadialGradient(w * 0.5, h * 0.55, h * 0.2, w * 0.5, h * 0.55, h * 0.77)
      g.addColorStop(0, 'transparent')
      g.addColorStop(1, '#fa164f')
      ctx.globalAlpha = flash
      ctx.fillStyle = g
      ctx.fillRect(0, 0, w, h)
    }
    for (let i = sparks.length - 1; i >= 0; i--) {
      const s = sparks[i]
      s.life -= dt
      if (s.life <= 0) {
        sparks.splice(i, 1)
        continue
      }
      s.x += s.vx * dt * u
      s.y += s.vy * dt * u
      ctx.globalAlpha = s.life / 0.44
      ellipse(s.x, s.y, 4 * u, 4 * u, s.tint)
    }
    ctx.textAlign = 'center'
    ctx.font = 'italic 900 ' + 25 * u + 'px system-ui'
    const captions = []
    for (let i = labels.length - 1; i >= 0; i--) {
      const s = labels[i]
      s.life -= dt
      if (s.life <= 0) {
        labels.splice(i, 1)
        continue
      }
      if (!reduced.matches) s.y -= dt * (s.joinHint ? 15 : 49) * u
      if (captions.some((c) => c.pilot === s.pilot)) continue
      const text = s.tag + (s.tag ? '  ' : '') + (s.points > 0 ? '+' : '') + s.points
      captions.push({ ...s, text, radius: ctx.measureText(text).width / 2 + 9 * u })
    }
    for (const s of spread(captions)) {
      // Hold the outline above a passing fence, then fade over the last sixth of a second.
      ctx.globalAlpha = Math.min(1, 6 * s.life)
      ctx.strokeStyle = '#1e1138'
      ctx.lineWidth = 6 * u
      ctx.strokeText(s.text, s.x, s.y)
      ctx.fillStyle = s.tint
      ctx.fillText(s.text, s.x, s.y)
    }
    ctx.restore()
  }
  return {
    fit,
    event,
    draw,
    reset,
    colors,
    portrait: (paint) => fleet.load('bank-' + paint),
    warmRace: () => fleet.paints.forEach((i) => fleet.load('bank-' + i))
  }
}
