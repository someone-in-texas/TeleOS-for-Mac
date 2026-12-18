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
      sky = r.world
      road.update(r, w, h, u, r.t, 0)
    }
    for (const t of trails) t.length = 0
    sparks.length = labels.length = vapor.length = 0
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

  function gate(row) {
    for (const side of [-1, 1]) {
      const a = point(row.gap + side * row.half, row.z),
        b = point(1.04 * side, row.z)
      const k = a.k * u,
        y = a.y - k * 40
      ctx.save()
      const tilt = (b.y - a.y) / (b.x - a.x)
      ctx.transform(1, tilt, 0, 1, 0, -tilt * a.x)
      ctx.fillStyle = '#5c0d36c9'
      ctx.fillRect(a.x, y - k * 36, b.x - a.x, k * 72)
      for (const dy of [-36, -28, 28, 36]) {
        const points = [
          { x: a.x, y: y + dy * k },
          { x: b.x, y: y + dy * k }
        ]
        path(points, '#ff126078', k * 13)
        path(points, '#ff4e7c', k * 6)
        path(points, '#fff2ef', k * 2)
      }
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
      ctx.fillStyle = '#ffe8ed'
      ctx.fillRect(a.x - 3 * k, y - 44 * k, 6 * k, 88 * k)
      ctx.restore()
    }
  }
  function event(action, p, points) {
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
        labels.push({ pilot: p.i, x: pos.x, y: pos.y - 88 * u, tint, life: 0.71, tag, points })
      }
    }
    const n = reduced.matches ? 3 : action === 'crash' ? 24 : 14
    for (let i = 0; i < n; i++) {
      const a = Math.random() * Math.PI * 2,
        v = 50 + Math.random() * 350
      sparks.push({ x: pos.x, y: pos.y, vx: v * Math.cos(a), vy: v * Math.sin(a), life: 0.44, tint })
    }
  }
  function draw(r, page, t, dt, paint, ghost) {
    budget(page === 'flight')
    ctx.clearRect(0, 0, w, h)
    clock = reduced.matches ? 0 : t
    if (page === 'title') {
      fleet.object('ring', w * 0.592, h * 0.666, 1.34 * u, clock)
      fleet.ship(
        w * 0.718,
        h * 0.455 + Math.sin(clock * 1.6) * 10 * u,
        0,
        422 * u,
        0,
        colors[0],
        false,
        clock,
        -0.34 + 0.034 * Math.sin(clock)
      )
      for (let i = 0; i < 3; i++)
        fleet.object(
          'crystal',
          w * (0.835 + i * 0.041),
          h * (0.344 - i * 0.064) + Math.sin(clock * 2 + i) * 6 * u,
          (0.61 - 0.074 * i) * u,
          clock
        )
      return
    }
    if (page === 'hangar') {
      const x = w * 0.5 - 328 * u,
        y = h * 0.365
      glow(x, y, 237 * u, '#189ae47b')
      fleet.ship(
        x,
        y + Math.sin(clock * 1.6) * 9 * u,
        0,
        353 * u,
        paint,
        colors[0],
        false,
        clock,
        -0.21 + 0.118 * Math.sin(clock * 0.75)
      )
      return
    }
    if (!r || !['flight', 'paused', 'finish'].includes(page)) return
    const world = Circuit.worlds[r.world]
    const p1 = r.pilots[0]
    shake = Math.max(0, shake - dt)
    flash = Math.max(0, flash - dt)
    shock = Math.max(0, shock - dt)
    const boost = r.pilots.some((p) => p.shield > 0 || p.star > 0)
    high += ((boost ? 1 : 0) - high) * (1 - Math.exp(-(boost ? 14 : 6) * dt))
    sky = r.world
    road.update(r, w, h, u, clock, high)
    ctx.save()
    if (!reduced.matches && shake)
      ctx.translate(Math.sin(clock * 187) * shake * u * 19, Math.sin(clock * 144) * shake * u * 10)
    road.draw(r)
    if (shock > 0) {
      const pos = point(shockLane, 1)
      ctx.globalAlpha = shock * 2
      ellipse(pos.x, pos.y, (0.45 - shock) * 1400 * u, (0.45 - shock) * 790 * u, '#21f2ff20')
      ctx.strokeStyle = '#adffff'
      ctx.lineWidth = 5 * u
      ctx.stroke()
      ctx.globalAlpha = 1
    }
    for (const row of r.rows.slice().reverse()) {
      if (row.gap !== undefined && (row.broken || 0) !== (1 << r.pilots.length) - 1) gate(row)
      for (const o of row.objects) {
        if (o.touched && r.pilots.length === 1) continue
        const q = point(o.lane, row.z),
          f = q.k * u
        const tint = powerColors[o.type] || (o.type === 'rock' ? '#ff3154' : '#ffce38')
        if (o.touched) ctx.globalAlpha = 0.27
        ellipse(q.x, q.y + f * 25, 49 * f, 10 * f, '#19072991')
        ellipse(q.x, q.y + f * 22, 42 * f, 5 * f, tint + '5c')
        const y = q.y - f * (o.type === 'ring' ? 0 : 36)
        const spin = clock + o.lane * 4 + row.index * 1.35
        const lit = world.night
          ? 0.2 +
            0.8 * Math.max(...r.pilots.map((p) => Math.max(0, 1 - Math.abs(p.lane - o.lane) * 2.9) * row.z))
          : 0
        if (world.night || sky === 1 || sky === 2) {
          ctx.save()
          ctx.globalAlpha *= world.night ? 0.27 : 0.145
          fleet.object(o.type, q.x, q.y + f * 54, f, spin, row.index, lit, true)
          ctx.restore()
        }
        fleet.object(o.type, q.x, y, f, spin, row.index, lit)
        ctx.globalAlpha = 1
      }
    }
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
      fleet.ship(q.x, q.y, ghost.speed * 0.48, 133 * u, 5, '#c1abff', false, clock)
      ctx.globalAlpha = 0.8
      ctx.fillStyle = '#ede9ff'
      ctx.textAlign = 'center'
      ctx.font = 'italic 800 ' + 18 * u + 'px system-ui'
      ctx.fillText('BEST', q.x, q.y - 51 * u)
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
    for (const p of r.pilots) {
      const at = point(p.lane, 1)
      const flare = p.star > 0 ? '#ff81f1' : colors[p.i]
      const tail = trails[p.i]
      const powered = p.shield > 0 || p.star > 0
      const livery = p.i === 0 ? r.paint : fleet.paints[p.i]
      const size = u * (r.pilots.length > 1 ? 155 : 168)
      const lean = reduced.matches ? 0 : Circuit.clamp(p.speed * 0.53, -1, 1)
      turn[p.i] += (lean - turn[p.i]) * (1 - Math.exp(-dt * 17))
      const ports = CometPorts[fleet.bank(turn[p.i])]
      if (world.night || sky === 1) {
        ctx.save()
        ctx.globalAlpha = world.night ? 0.24 : 0.14
        fleet.ship(at.x, at.y + u * 86, turn[p.i], size, livery, flare, false, clock, null, true)
        ctx.restore()
      }
      for (const pt of tail) pt.life -= dt
      while (tail.length && tail[0].life <= 0) tail.shift()
      if (dt > 0) tail.push({ x: at.x, y: at.y, ports, life: 0.29 })
      for (const i of [0, 2]) {
        const trail = tail.map((a) => ({
          x: a.x + size * a.ports[i],
          y: a.y + size * a.ports[i + 1] + (0.29 - a.life) * 723 * u
        }))
        path(trail, flare + '39', u * (powered ? 31 : 15))
        path(trail, flare + '64', u * (powered ? 12 : 4))
      }
      if (p.magnet > 0) {
        ellipse(at.x, at.y + 43 * u, 123 * u, 16 * u, '#a152fb44')
        ctx.lineWidth = 2 * u
        ctx.strokeStyle = '#cd87ff'
        ctx.stroke()
      }
      if (p.invulnerable > 0 && !reduced.matches && Math.floor(clock * 11) % 2) ctx.globalAlpha = 0.56
      if (world.night) glow(at.x, at.y, 124 * u, flare + '58')
      fleet.ship(
        at.x,
        at.y + Math.sin(clock * 3 + p.i) * u * 3,
        turn[p.i],
        size,
        livery,
        flare,
        powered,
        clock
      )
      ctx.globalAlpha = 1
      if (r.pilots.length > 1) {
        ctx.textAlign = 'center'
        ctx.fillStyle = flare
        ctx.font = 'bold ' + 21 * u + 'px system-ui'
        ctx.fillText('P' + (p.i + 1), at.x, at.y - u * 69)
      }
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
    for (let i = labels.length - 1; i >= 0; i--) {
      const s = labels[i]
      s.life -= dt
      if (s.life <= 0) {
        labels.splice(i, 1)
        continue
      }
      if (!reduced.matches) s.y -= dt * 83 * u
      ctx.globalAlpha = Math.min(1, 3.4 * s.life)
      const text = s.tag + (s.tag ? '  ' : '') + (s.points > 0 ? '+' : '') + s.points
      ctx.strokeStyle = '#1e1138'
      ctx.lineWidth = 6 * u
      ctx.strokeText(text, s.x, s.y)
      ctx.fillStyle = s.tint
      ctx.fillText(text, s.x, s.y)
    }
    ctx.restore()
  }
  return {
    fit,
    event,
    draw,
    reset,
    colors,
    warmRace: () => fleet.paints.forEach((i) => fleet.load('bank-' + i))
  }
}
