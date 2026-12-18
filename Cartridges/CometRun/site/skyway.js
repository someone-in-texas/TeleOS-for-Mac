'use strict'
// Each silhouette has its own sequence of straights, cutbacks, climbs and
// banked switchbacks. Depth 1 is the hit plane in every camera pose.
const Skyway = (() => {
  const routes = [
    [0, 0.82, 1, -0.24, -0.21, -0.89, -0.54, 0.52],
    [0.78, 0.94, -0.78, -0.81, 0.24, 0.95, 0, -0.73],
    [0, 0, -0.98, -0.94, 0.86, 0.94, 0, 0],
    [-0.36, -0.95, 0.9, 0.52, 0.92, -0.92, -0.63, 0.23],
    [0.18, 0.94, 0.01, -1, 0.38, 0.93, -0.97, -0.63],
    [-0.42, 0.96, 0.85, 0.05, -0.88, 0.53, -0.76, -0.12],
    [0.6, 0.66, 0, -0.8, 0.74, -0.12, -0.84, 0.74]
  ]
  function camera(r, motion, thrust) {
    const bends = routes[r.world]
    const p =
      r.t * [0.34, 0.41, 0.4, 0.31, 0.46, 0.39, 0.38][r.world] + (r.kind === 'tour' ? r.level * 0.67 : 0.47)
    function sweep(x) {
      const j = Math.floor(x),
        f = x - j
      const a = bends[j % 8],
        b = bends[(j + 1) % 8]
      return a + (b - a) * f * f * (3 - 2 * f)
    }
    const near = sweep(p),
      far = sweep(p + 0.98)
    return {
      curve: motion ? near * 0.158 + far * 0.038 : 0,
      bend: motion ? (far - near) * 0.112 : 0,
      lift: motion ? Math.cos(p * 2.2 + r.world) * 0.074 : 0,
      bank: motion ? (near - 0.48 * far) * 0.113 : 0,
      power: motion ? thrust : 0
    }
  }
  function point(c, w, h, lane, z) {
    const reach = 1 - z
    const k = (0.136 + 0.864 * z * (0.4 + 0.6 * z)) * (1 - 0.19 * c.power * reach)
    const offset = reach * (c.curve * (1 + 0.34 * z) + c.bend * reach)
    const y =
      0.335 + 0.46 * z * (0.39 + 0.61 * z) + c.lift * reach * (1 + z * 0.75) + c.bank * lane * k * reach
    return { x: w * (0.5 + offset + lane * 0.417 * k), y: h * (y + 0.08 * c.power * reach * z), k }
  }
  return { camera, point }
})()
if (typeof module !== 'undefined') module.exports = Skyway

function flightRoad(ctx, { glow, ellipse, shape, path }, fleet, reduced) {
  let w = 1,
    h = 1,
    u = 1,
    world,
    sky,
    clock = 0,
    flow = 0,
    camera = null
  const stars = Array.from({ length: 148 }, (_, i) => [(i * 0.6180339) % 1, (i * 0.35271) % 1, i % 5])
  const sparks = Array.from({ length: 92 }, (_, i) => [
    (i * 0.2467) % 1,
    (i * 0.71617) % 1,
    (i * 0.29327) % 1
  ])
  const point = (lane, z) => Skyway.point(camera, w, h, lane, z)
  function update(r, width, height, scale, time, power) {
    w = width
    h = height
    u = scale
    clock = time
    sky = r.world
    world = Circuit.worlds[sky]
    flow = r.distance ?? r.t * 0.54
    camera = Skyway.camera(r, !reduced.matches, power)
  }
  function skyLights() {
    if (!world.night) return
    const icy = sky === 6
    const night = ctx.createLinearGradient(0, 0, 0, h)
    night.addColorStop(0, '#030421e3')
    night.addColorStop(0.22, icy ? '#021535af' : '#070632ee')
    night.addColorStop(0.35, icy ? '#02153571' : '#0e0737de')
    night.addColorStop(0.5, icy ? '#03072274' : '#0307228a')
    night.addColorStop(1, '#02051bb4')
    ctx.fillStyle = night
    ctx.fillRect(0, 0, w, h)
    for (const [x, y, k] of stars) {
      const f = 0.12 + 0.078 * k + 0.11 * Math.cos(clock * 0.78 + x * 80)
      ctx.globalAlpha = f
      ctx.fillStyle = k === 4 ? world.light : '#cedfff'
      const d = (0.98 + 0.46 * k) * u
      ctx.fillRect(w * x, h * y * 0.348, d, d)
    }
    ctx.globalAlpha = 1
    if (icy) {
      const x = w * 0.67,
        y = h * 0.13
      for (let j = 0; j < 3; j++) {
        const band = ctx.createLinearGradient(0, 0, 0, h * 0.34)
        band.addColorStop(0, '#11b7d200')
        band.addColorStop(0.54, ['#6dffe91d', '#55feff23', '#6d9bfe24'][j])
        band.addColorStop(1, '#4afcdd00')
        ctx.fillStyle = band
        ctx.beginPath()
        ctx.moveTo(0, 0)
        for (let i = 0; i <= 40; i++)
          ctx.lineTo(
            (w * i) / 40,
            h *
              (0.151 +
                0.041 * j +
                0.041 * Math.sin(clock * 0.23 + i * 0.294 + j * 0.28) +
                0.018 * Math.cos(i * 0.54))
          )
        ctx.lineTo(w, 0)
        ctx.fill()
      }
      glow(x, y, h * 0.194, '#45d6ff56')
    } else {
      // A cold occultation replaces the setting sun on this route.
      const x = w * 0.5,
        y = h * 0.214,
        r = h * 0.103
      glow(x, y, r * 2.54, '#ff803b6b')
      ellipse(x, y, r, r, '#ffbd7d')
      const moon = ctx.createRadialGradient(x - r * 0.3, y - r * 0.41, 0, x, y, r)
      moon.addColorStop(0, '#201339')
      moon.addColorStop(0.91, '#170f31')
      moon.addColorStop(1, '#391332')
      ellipse(x - r * 0.063, y - r * 0.037, r * 0.991, r * 0.991, moon)
      glow(x + r * 0.61, y + r * 0.75, r * 0.45, '#ffce81b5')
      glow(x + r * 0.61, y + r * 0.75, r * 0.098, '#fff7e6')
    }
  }
  function buttress(p, dir, n, z) {
    const size = u * p.k
    const style = world.sky || world.id
    const height = (146 + (n % 4) * 44) * (style === 'neon' ? 1.63 : 1)
    const tint = world.light
    ctx.save()
    ctx.translate(p.x, p.y)
    ctx.scale(size * dir, size)
    // Fade side formations into the painted ravine, even on tight curves
    // where the road surface no longer hides their lower silhouette.
    function foot(color, depth = 216) {
      const g = ctx.createLinearGradient(0, -80, 0, depth)
      g.addColorStop(0, color)
      g.addColorStop(0.38, color + 'ed')
      g.addColorStop(0.71, color + '86')
      g.addColorStop(1, color + '00')
      return g
    }
    if (style === 'polar') {
      const tip = n % 2 ? 25 : 98
      const shoulder = height * 0.58
      shape(foot('#152354'), [-19, 230, 8, -69, tip, -height, 142, -54, 204, -94, 281, 232])
      shape(foot('#154786'), [8, -69, tip, -height, 79, -shoulder, 65, 110])
      shape(foot('#496ec0'), [tip, -height, 142, -54, 79, -shoulder])
      shape('#77e5ed', [tip, -height, 8, -69, 20, -53])
      shape(foot('#243672'), [20, -53, 65, 110, 42, -shoulder])
      shape(tint, [66, -shoulder + 4, tip, -height, 80, -shoulder])
      shape(foot('#3076a1'), [103, -7, 204, -94, 162, -9, 109, 92])
      shape(foot('#183470'), [109, 92, 204, -94, 188, 182])
      shape(tint + 'c1', [204, -94, 162, -9, 141, 3])
      glow(tip, -height, 65, tint + '70')
    } else if (style === 'canyon') {
      const q = -height
      const bright = world.night ? '#f25834' : '#ff9266'
      shape(foot('#241437'), [
        -34,
        241,
        1,
        -35,
        24,
        -118,
        49,
        q + 38,
        78,
        q + 12,
        155,
        q,
        173,
        q + 11,
        190,
        q + 62,
        232,
        q + 76,
        257,
        q + 102,
        308,
        q + 97,
        348,
        238
      ])
      shape(foot('#863051'), [24, -118, 49, q + 38, 78, q + 12, 45, -49, -12, 84])
      shape(foot('#571941'), [78, q + 12, 155, q, 148, q + 87, 45, -49])
      shape('#a33254', [148, q + 87, 155, q, 173, q + 11, 190, q + 62])
      shape(bright, [49, q + 38, 78, q + 12, 155, q, 88, q + 24])
      shape(foot('#c43d57'), [24, -118, 51, q + 46, 31, -73])
      shape(foot('#76214d'), [-4, 40, 26, -44, 73, -70, 102, -69, 109, 36, 63, 188])
      shape(foot('#491842'), [19, 140, 73, -70, 102, -69, 109, 36, 57, 188])
      shape(foot('#9e3459'), [102, -69, 153, 7, 109, 36])
      shape(bright, [26, -44, 73, -70, 102, -69, 70, -61])
      shape(foot('#45143f'), [153, 7, 190, q + 62, 232, q + 76, 236, 108])
      shape(foot('#853350'), [190, q + 62, 232, q + 76, 201, q + 125])
      shape(foot('#4a1438'), [174, 218, 240, -75, 308, q + 97, 348, 238])
      if (world.night) {
        path(
          [
            { x: 68, y: q + 37 },
            { x: 49, y: -81 },
            { x: 36, y: -67 }
          ],
          tint,
          3
        )
        path(
          [
            { x: 29, y: -33 },
            { x: 19, y: 2 },
            { x: 21, y: 13 }
          ],
          tint,
          2
        )
        glow(50, q + 54, 112, '#ef4c2279')
        glow(37, -19, 63, '#ff673753')
      }
    } else if (style === 'neon') {
      ctx.fillStyle = foot('#241549')
      ctx.fillRect(139, -height * 0.68, 138, height * 0.68 + 220)
      ctx.fillStyle = foot('#a742b1')
      for (let j = 0; j < 5; j++) ctx.fillRect(215 + j * 11, -height * 0.58, 3, height * 0.51 + 116)
      ctx.fillStyle = foot('#190f3c')
      ctx.fillRect(53, -height - 25, 140, height + 245)
      shape(foot('#322864'), [14, -height, 53, -height - 25, 53, 219, 14, 234])
      shape('#764291', [14, -height, 53, -height - 25, 193, -height - 25, 147, -height])
      ctx.fillStyle = '#160f3d'
      ctx.fillRect(90, -height - 63, 59, 48)
      ctx.fillStyle = tint
      ctx.fillRect(90, -height - 63, 56, 4)
      ctx.fillRect(14, -height, 4, height)
      ctx.fillStyle = '#51faff'
      ctx.fillRect(52, -height - 22, 5, height * 0.56)
      for (let j = 0; j < 9; j++) {
        ctx.fillStyle = j % 3 === 0 ? '#e782ef' : '#9e66fd64'
        ctx.fillRect(81, -height + 21 + j * 22, 70 - 14 * (j % 4), 6)
      }
      glow(25, -height + 16, 89, tint + 'b3')
    } else if (style === 'bloom') {
      const size = height * 0.76
      shape(foot('#092448'), [-24, 113, 4, -4, 91, -31, 178, -7, 270, -44, 344, 220])
      shape(foot('#0d5265'), [-10, 63, 4, -4, 91, -31, 178, -7, 101, -4])
      shape(foot('#0b373e'), [144, 8, 183, -47, 267, -94, 223, -42])
      shape(foot('#188566'), [144, 8, 267, -94, 260, -69])
      path(
        [
          { x: 26, y: 3 },
          { x: 74, y: -size * 0.54 },
          { x: 47, y: -size }
        ],
        '#124062',
        16
      )
      for (const side of [-1, 1]) {
        shape('#146261', [58, 2, 42 + side * 89, -94, 57 + side * 82, -49])
        shape('#319976', [58, 2, 65 + side * 33, -78, 42 + side * 89, -94])
        shape('#4dd8ab', [48, -size + 13, 41 + side * 60, -size - 20, 49, -size - 10])
      }
      glow(47, -size - 16, 98, '#21ffdc87')
      ellipse(47, -size - 14, 19, 24, '#98ffd0')
      ellipse(43, -size - 22, 12, 12, '#fff9a3')
    } else {
      ctx.rotate((n % 2 ? 1 : -1) * 0.23)
      shape(foot('#241332'), [1, 244, 0, -height, 35, -height - 27, 72, -height, 68, 238])
      shape(foot('#983141'), [0, -height, 35, -height - 27, 35, 218, 0, 237])
      shape('#f36d37', [0, -height, 35, -height - 27, 8, -height + 70])
      shape(foot('#39102e'), [39, 231, 110, -74, 138, -94, 191, 219])
      shape(foot('#a2253b'), [39, 218, 78, -14, 138, -94])
      for (let j = 0; j < 4; j++) {
        ctx.fillStyle = j === 0 ? '#fffabe' : tint
        ctx.fillRect(7, -height + 23 + j * 29, 48, 7)
      }
      glow(14, -height, 69, '#ff611dbe')
    }
    if ((n % 5 === 2 || n % 5 === 4 || world.night) && !reduced.matches)
      fleet.vapor(
        93,
        36 + 17 * Math.sin(n + clock * 0.3),
        sky,
        n,
        350,
        world.night ? 0.34 : 0.26,
        clock * 0.16 + n
      )
    ctx.restore()
  }
  function bridge(z, index) {
    const a = point(-1.15, z),
      b = point(1.15, z)
    const rise = h * a.k * (sky === 2 ? 0.96 : 1.12)
    const edge = (x, y) => ({ x: a.x + x * (b.x - a.x), y: a.y + x * (b.y - a.y) - y * rise })
    const k = u * a.k
    const curve = [
      edge(0, -0.1),
      edge(0, 0.56),
      edge(0.18, 0.92),
      edge(0.41, 1),
      edge(0.59, 1),
      edge(0.82, 0.92),
      edge(1, 0.56),
      edge(1, -0.1)
    ]
    path(curve, '#0e1030', k * 44)
    path(curve, world.tint, k * 32)
    path(curve, world.rim, k * 13)
    path(curve, '#fff6f1', k * 3)
    for (const p of [curve[2], curve[5]]) {
      glow(p.x, p.y, 58 * k, world.light + 'cf')
      ellipse(p.x, p.y, 6 * k, 6 * k, '#fff8cc')
    }
    if ((index % 2 === 0 || world.night) && z < 0.63) {
      const c = edge(0.5, 0.99)
      const grad = ctx.createLinearGradient(c.x, c.y, c.x, c.y + rise)
      grad.addColorStop(0, world.light + '38')
      grad.addColorStop(1, world.light + '00')
      shape(grad, [
        c.x - rise * 0.2,
        c.y,
        c.x + rise * 0.15,
        c.y,
        c.x + rise * 0.64,
        c.y + rise,
        c.x - rise * 0.58,
        c.y + rise
      ])
    }
  }
  function terrain() {
    const spacing = 0.323
    const head = Math.floor(flow / spacing)
    for (let i = 0; i < 5; i++) {
      const z = (flow % spacing) + i * spacing
      if (z > 1.23) continue
      const index = head + 1000 - i
      ctx.save()
      ctx.globalAlpha = Math.min(1, z * 8) * (0.42 + 0.58 * Math.min(1, z * 2.35))
      for (const side of [-1, 1]) {
        buttress(point(side * (1.17 + ((index + side) % 3) * 0.08), z), side, index + (side === 1 ? 2 : 0), z)
      }
      if (index % (sky === 2 ? 3 : world.night ? 5 : 9) === 0) bridge(z, index)
      ctx.restore()
    }
  }
  function ribbon(r) {
    const light = world.light,
      rim = world.rim
    const horizon = point(0, 0)
    const floor = ctx.createLinearGradient(0, horizon.y, 0, h)
    floor.addColorStop(0, world.tint + '00')
    floor.addColorStop(0.11, world.night ? '#070925c9' : world.tint + '65')
    floor.addColorStop(0.38, world.night ? '#070925eb' : world.tint + '94')
    floor.addColorStop(0.8, world.night ? '#050720ed' : '#0c0d2ac4')
    floor.addColorStop(1, world.tint + 'a8')
    const line = (lane) => Array.from({ length: 29 }, (_, j) => point(lane, j * 0.045))
    const left = line(-1.07),
      right = line(1.07)
    ctx.beginPath()
    for (const v of [...left, ...right.slice().reverse()]) ctx.lineTo(v.x, v.y)
    ctx.fillStyle = floor
    ctx.fill()
    const mist = (color) => {
      const g = ctx.createLinearGradient(0, horizon.y - h * 0.007, 0, horizon.y + h * 0.128)
      g.addColorStop(0, '#00000000')
      g.addColorStop(0.22, '#00000000')
      g.addColorStop(1, color)
      return g
    }
    const grid = mist(world.night ? light + '26' : '#ffffff26')
    for (const lane of [-0.72, -0.36, 0, 0.36, 0.72]) path(line(lane), grid, 1.35 * u)
    for (let i = 0; i < 13; i++) {
      const z = (flow % 0.102) + 0.102 * i
      ctx.globalAlpha = Math.max(0, Math.min(1, (z - 0.075) * 4.2))
      const n = Math.floor(flow / 0.102) + 32 - i
      const a = point(-1.07, z),
        b = point(1.07, z)
      const k = a.k * u
      path([a, b], light + (n % 3 ? '24' : '44'), Math.max(0.56, k * 2))
      for (const side of [-1, 1]) {
        const p = side === 1 ? b : a
        const bar = point(side * 0.95, z - 0.025)
        const tip = point(side * 1.055, z - 0.034)
        shape(n % 2 ? rim + '8d' : light + 'bd', [p.x, p.y, bar.x, bar.y, tip.x, tip.y])
        if (n % 2) continue
        const y = p.y - (40 + (n % 4) * 6) * k
        shape('#100d29', [p.x - 7 * k, p.y, p.x + 7 * k, p.y, p.x + 6 * k, y, p.x - 6 * k, y])
        ctx.fillStyle = light
        ctx.fillRect(p.x - 3 * k, y, 6 * k, k * 26)
        glow(p.x, y, k * (world.night ? 65 : 37), light + 'c0')
        ellipse(p.x, y, 2.8 * k, 3 * k, '#ffffff')
        if (world.night) {
          const target = point(side * 1.045, z + 0.123)
          path([p, target], light + '44', k * 9)
          path([p, target], light + 'ad', k * 1.8)
        }
      }
    }
    ctx.globalAlpha = 1
    for (const side of [-1, 1]) {
      const edge = side === 1 ? right : left
      const skirt = edge.map((p) => ({ x: p.x, y: p.y + u * 34 * p.k }))
      shape(
        mist('#100d2ae6'),
        [...edge, ...skirt.reverse()].flatMap((p) => [p.x, p.y])
      )
      path(skirt, mist(rim + '89'), u * 3)
      path(edge, mist('#100e318d'), u * 22)
      path(edge, mist(rim + '51'), u * 19)
      path(edge, mist(rim), u * 6)
      path(edge, mist('#fff6ecdc'), u * 2)
      path(line(side * 1.14), mist(light + 'b1'), 1.8 * u)
      path(line(side * 1.026), mist(light + '7e'), 1.2 * u)
    }
    ctx.save()
    ctx.translate(horizon.x, horizon.y + h * 0.012)
    ctx.scale(1, 0.38)
    glow(0, 0, h * 0.235, (world.night ? rim : light) + '64')
    ctx.restore()
    if (r.seconds && r.seconds - r.t < 2.3) {
      const z = 1 - (r.seconds - r.t) * 0.52
      if (z > 0) {
        for (let i = 0; i < 30; i++) {
          const l = i / 15 - 1
          const a = point(l, z),
            b = point(l + 1 / 15, z)
          const c = point(l + 1 / 15, z + 0.04),
            d = point(l, z + 0.04)
          shape(i % 2 ? '#191536aa' : '#fff9ced9', [a.x, a.y, b.x, b.y, c.x, c.y, d.x, d.y])
        }
      }
    }
  }
  function velocity() {
    if (reduced.matches) return
    const high = camera.power
    ctx.save()
    const origin = point(0, 0)
    for (const [lane, offset, k] of sparks) {
      const z = (offset + flow * (1 + k * 0.28)) % 1.23
      const a = point((lane - 0.5) * 4.1, z)
      const y = a.y + (k - 0.54) * h * 0.75 * z
      const stretch = 0.029 + high * (0.12 + 0.19 * k)
      ctx.globalAlpha = 0.13 + k * 0.24 + 0.34 * high
      path(
        [
          { x: a.x, y },
          { x: a.x + (a.x - origin.x) * stretch, y: y + (y - origin.y) * stretch }
        ],
        k > 0.49 ? '#fff' : world.light,
        Math.max(1, a.k * u * (1.9 + high))
      )
    }
    if (high > 0.02) {
      const rush = ctx.createRadialGradient(
        w * 0.5,
        h * 0.52,
        h * 0.28,
        w * 0.5,
        h * 0.52,
        Math.max(w * 0.53, h * 0.69)
      )
      rush.addColorStop(0, '#18cfff00')
      rush.addColorStop(0.71, world.light + '24')
      rush.addColorStop(1, '#52dfffaa')
      ctx.globalAlpha = high
      ctx.fillStyle = rush
      ctx.fillRect(0, 0, w, h)
      for (let j = 0; j < 36; j++) {
        const a = j * 2.39996,
          extent = (clock * 2.2 + j * 0.38196) % 1,
          length = 0.075 + (j % 5) * 0.055
        const dx = Math.cos(a) * w * 0.62,
          dy = Math.sin(a) * h * 0.71
        const r = 0.46 + extent * 0.65
        ctx.globalAlpha = high * (0.46 - 0.36 * extent)
        path(
          [
            { x: origin.x + dx * r, y: origin.y + dy * r },
            { x: origin.x + dx * (r + length), y: origin.y + dy * (r + length) }
          ],
          j % 2 ? '#7ffdff' : '#fff',
          u * (1 + (j % 3))
        )
      }
    }
    ctx.restore()
  }
  function draw(r) {
    skyLights()
    terrain()
    ribbon(r)
    velocity()
    fleet.lights(r, point, u, camera.power)
  }
  return { update, point, draw }
}
