'use strict'
// Each silhouette has its own sequence of straights, cutbacks, climbs and
// banked switchbacks. Depth 1 is the hit plane in every camera pose.
const Skyway = ((rules) => {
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
    // Past the last simulated row, roll the deck and its remaining artwork
    // down together. Join at the same slope so objects keep their speed
    // through the handoff, even on a bank where the old curve turned up.
    const exit = 2.5 * Math.max(0, z - 1.23) ** 2
    return { x: w * (0.5 + offset + lane * 0.417 * k), y: h * (y + 0.08 * c.power * reach * z + exit), k }
  }

  // Distance, not wall time, pins the deck, scenery and sun to the same
  // surface as the objects. Older checkpoints acquire distance on first tick.
  function distance(r) {
    if (r.distance != null) return r.distance
    return r.t * (r.classic ? 0.44 + 0.0045 * r.t : 0.47 + 0.31 * rules.difficulty(r))
  }

  // Ceramic, glacier, brushed alloy, nacre, copper, obsidian and mirror ice.
  // The first four stops run from the ridge to the near edge of the picture.
  const materials = {
    canyon: {
      floor: ['#c55878', '#6b305e', '#331940', '#672b52'],
      sky: '#ffd49a', bounce: '#ff7e47', reflection: '#fff2bb',
      rim: '#fc6f50', edge: '#feb87d', slope: 0.18, period: 1.49, width: 0.21
    },
    polar: {
      floor: ['#96e4f5', '#428dbb', '#174582', '#519ee3'],
      sky: '#a5fff0', bounce: '#62a4ff', reflection: '#dbfffd',
      rim: '#72ceff', edge: '#98fff1', slope: -0.13, period: 1.76, width: 0.23
    },
    neon: {
      floor: ['#995ab6', '#483a7c', '#1e1c45', '#7355a4'],
      sky: '#ff90e7', bounce: '#7a78ff', reflection: '#8bf5ff',
      rim: '#ba69ff', edge: '#80eaff', slope: 0.14, period: 1.16, width: 0.14
    },
    bloom: {
      floor: ['#4dc2a7', '#1d6270', '#0e3045', '#197169'],
      sky: '#daff99', bounce: '#2ef6ca', reflection: '#a7ffdc',
      rim: '#47edd4', edge: '#deff90', slope: -0.19, period: 1.36, width: 0.19
    },
    eclipse: {
      floor: ['#913454', '#4a1f41', '#140f29', '#40172f'],
      sky: '#ffaf56', bounce: '#ff592c', reflection: '#ffe69e',
      rim: '#ff7141', edge: '#ffbf70', slope: 0.09, period: 1.95, width: 0.13
    },
    ember: {
      floor: ['#612440', '#251533', '#110e24', '#32192c'],
      sky: '#ffab63', bounce: '#ff4522', reflection: '#fff0ba',
      rim: '#ff5424', edge: '#ffaa44', slope: -0.13, period: 1.58, width: 0.16
    },
    midnight: {
      floor: ['#455aa3', '#233b78', '#0b1539', '#1c3665'],
      sky: '#c9efff', bounce: '#669aff', reflection: '#e4feff',
      rim: '#7792ff', edge: '#6bffff', slope: 0.16, period: 1.56, width: 0.17
    }
  }

  // The light crosses lane L at z = center - L*slope. The same function
  // samples the band on the ship, including a resumed checkpoint mid-pass.
  function sunlight(id, level, flow, still) {
    const m = materials[id]
    const reverse = level === 1 || level === 4 || level === 7 || level === 9 || level === 11
    const slope = reverse ? -m.slope : m.slope
    const period = m.period * (reverse ? 0.81 : 1)
    const center = still ? 0.93 : (flow + (reverse ? 0.29 : 0)) % period
    function at(lane, z) {
      const dz = center - slope * lane - z
      const t = Math.abs(dz - Math.round(dz / period) * period) / m.width
      const energy = still ? 0.54 : 0.12 + 0.88 * Math.max(0, 1 - t * t) ** 2
      return { energy, sky: m.sky, bounce: m.bounce, reflection: m.reflection, reduced: still }
    }
    return { m, center, slope, period, at }
  }
  // Allow room for the top of a gate or pickup to clear both lower corners.
  const depth = 1.748
  return { camera, point, distance, sunlight, depth }
})(typeof module === 'undefined' ? Circuit : require('./circuit.js'))
if (typeof module !== 'undefined') module.exports = Skyway

function flightRoad(ctx, { glow, ellipse, shape, path }, fleet, reduced) {
  let w, h, u, clock, flow, camera, sun, m, id, quality
  const point = (lane, z) => Skyway.point(camera, w, h, lane, z)
  const scenery = flightLandmarks(ctx, { point, glow, ellipse, shape, path }, reduced)
  const light = (lane, z) => sun.at(lane, z)
  let skyLayer, grade, night, skyWidth
  function update(r, width, height, scale, time, power, resolution = 1) {
    w = width
    h = height
    u = scale
    quality = resolution
    clock = time
    const still = reduced.matches
    flow = still ? 0 : Skyway.distance(r)
    camera = Skyway.camera(r, !still, power)
    const next = Circuit.worlds[r.world]
    sun = Skyway.sunlight(next.id, r.kind === 'tour' ? r.level : 0, flow, still)
    if (id !== next.id || skyWidth !== w || grade?.height !== h) {
      id = next.id
      m = sun.m
      night = next.night
      skyWidth = w
      grade = palette()
      skyLayer = night ? nightSky() : null
    }
  }
  function stops(gradient, colors) {
    for (const [at, color] of colors) gradient.addColorStop(at, color)
    return gradient
  }
  function palette() {
    const vertical = (colors) => stops(ctx.createLinearGradient(0, 0, 0, h), colors)
    const high = m.floor[1]
    return {
      height: h,
      core: vertical([[0.25, m.sky + '00'], [0.52, m.sky + '83'], [1, m.sky + 'bb']]),
      rim: vertical([[0.27, high], [0.58, m.rim], [1, m.edge]]),
      skirt: vertical([[0.23, high], [0.5, '#191637'], [1, '#0e0924']])
    }
  }

  // Render the far sky once for the current route and window. Keep the
  // original painting visible between the moon, its haze and the basin.
  function nightSky() {
    const layer = document.createElement('canvas')
    const scale = Math.min(2, 2240 / w, 1440 / h)
    layer.width = Math.ceil(scale * w)
    layer.height = Math.ceil(scale * h * 0.54)
    const g = layer.getContext('2d')
    g.scale(layer.width / w, layer.height / (h * 0.54))
    const ice = id === 'midnight'
    const tint = g.createLinearGradient(0, 0, 0, h * 0.54)
    g.fillStyle = stops(tint, [
      [0, ice ? '#070d36ed' : '#0a072af7'], [0.35, ice ? '#08194b71' : '#120833e8'],
      [0.64, ice ? '#1323672e' : '#1a082fc3'], [1, '#06093500']
    ])
    g.fillRect(0, 0, w, h * 0.54)
    for (let i = 0; i < 150; i++) {
      const size = (0.9 + (i % 6) * 0.37) * u
      g.fillStyle = i % 6 === 5 ? m.sky + 'a6' : '#ebfaff57'
      g.fillRect(w * ((i * 0.618034) % 1), h * 0.32 * ((i * 0.35271) % 1), size, size)
    }
    const r = (ice ? 0.076 : 0.1) * h
    g.translate((ice ? 0.618 : 0.5) * w, (ice ? 0.199 : 0.212) * h)
    g.scale(r, r)
    function orb(x, y, rx, ry, paint) {
      g.fillStyle = paint
      g.beginPath()
      g.ellipse(x, y, rx, ry, 0, 0, Math.PI * 2)
      g.fill()
    }
    orb(0, 0, 3.65, 3.65, stops(g.createRadialGradient(0, 0, 0, 0, 0, 3.65), [
      [0, m.sky], [0.28, m.bounce + 'af'], [0.51, m.bounce + '45'], [1, m.bounce + '00']
    ]))
    orb(0, 0, 1, 1, ice ? '#fbffff' : '#ffd299')
    if (ice) {
      orb(-0.02, -0.007, 0.962, 0.962, stops(g.createLinearGradient(0, -1, 0, 1), [
        [0, '#ffffff'], [0.36, '#dbfaff'], [1, '#7cb9ff']
      ]))
      // A few large maria and a low horizontal veil, visible at TV scale.
      g.fillStyle = '#5a8fc539'
      g.beginPath()
      g.moveTo(-0.93, -0.16)
      g.bezierCurveTo(-0.73, -0.8, -0.16, -1.1, -0.36, -0.57)
      g.bezierCurveTo(0.21, -0.2, -0.51, -0.38, -0.28, 0.03)
      g.bezierCurveTo(-0.04, 0.39, -0.53, 0.57, -0.53, 0.09)
      g.bezierCurveTo(-0.71, -0.34, -0.91, 0.21, -0.93, -0.16)
      g.fill()
      for (const [x, y, d] of [[0.36, -0.22, 0.15], [0.63, -0.05, 0.12], [0.27, 0.54, 0.17],
        [0.46, 0.43, 0.1], [-0.03, 0.76, 0.05], [-0.73, 0.35, 0.09]])
        orb(x, y, d, d * 0.86, '#6ca2de4c')
      orb(-0.14, 0.74, 3.8, 0.033, '#b7fbff7a')
      orb(0.47, 0.93, 2.37, 0.017, '#e0fcffb1')
      orb(0.33, 0.81, 2.4, 0.074, '#5678cb3f')
    } else {
      orb(-0.078, -0.04, 0.99, 0.99, stops(g.createRadialGradient(0, -0.48, 0, 0, 0, 1), [
        [0, '#170f30'], [0.85, '#25143a'], [1, '#511e38']
      ]))
      orb(0.6, 0.76, 0.4, 0.4, stops(g.createRadialGradient(0.6, 0.76, 0, 0.6, 0.76, 0.4), [
        [0, '#fffceb'], [0.23, '#ffdf87b9'], [1, '#ff9a3c00']
      ]))
    }
    return layer
  }

  // Both sides of the chassis follow the same projected curve. Constant
  // screen-space outlines would get thicker toward the horizon.
  function edges() {
    const slices = []
    for (let i = 0; i <= 38; i++) {
      const z = (Skyway.depth * i) / 38
      const a = point(0, z)
      const b = point(1, z)
      slices.push({
        x: a.x, y: a.y, dx: b.x - a.x, dy: b.y - a.y, unit: u * a.k,
        fade: Math.min(1, Math.max(0, (z - 0.105) * 5))
      })
      if (z > 1.26 && a.y - 1.15 * Math.abs(b.y - a.y) > h * 1.035) break
    }
    return function band(left, right, color, height = 0, drop = height, deck = false) {
      ctx.fillStyle = color
      ctx.beginPath()
      const start = deck ? 0 : 2
      for (let i = start; i < slices.length; i++) {
        const p = slices[i]
        ctx.lineTo(p.x + left * p.dx, p.y + left * p.dy + p.unit * height)
      }
      for (let i = slices.length - 1; i >= start; i--) {
        const p = slices[i]
        const q = deck ? right : left + (right - left) * p.fade
        const lift = height + (drop - height) * p.fade
        ctx.lineTo(p.x + q * p.dx, p.y + q * p.dy + p.unit * lift)
      }
      ctx.closePath()
      ctx.fill()
    }
  }

  function plate(paint, ...corners) {
    ctx.fillStyle = paint
    ctx.beginPath()
    for (let i = 0; i < corners.length; i += 2) {
      const p = point(corners[i], corners[i + 1])
      ctx.lineTo(p.x, p.y)
    }
    ctx.closePath()
    ctx.fill()
  }
  function slab(color, l, z, r, end) {
    plate(color, l, z, r, z, r, end, l, end)
  }
  function seams(z, lip, rim) {
    // A keyed socket spans the two outside panels and a broad center tile.
    const join = [
      [-1.035, 0], [-0.83, 0], [-0.762, 0.023], [-0.39, 0.023], [-0.308, -0.004],
      [0.308, -0.004], [0.39, 0.023], [0.762, 0.023], [0.83, 0], [1.035, 0]
    ]
    function stroke(delta, color) {
      path(join.map(([lane, offset]) => point(lane, z + offset + delta)), color, lip)
    }
    stroke(0, '#080722aa')
    lip *= 0.37
    stroke(0.005, rim)
  }

  function ice(side, z, index) {
    const p = ((index * 0.618034) % 1 + 1) % 1
    const a = side * (0.3 + p * 0.43)
    const b = side * (0.11 + p * 0.36)
    const y = z + 0.06 + 0.1 * p
    // Double edges give the fracture a bit of depth under the surface.
    plate(m.edge + '26', side, z + 0.05, a, y, b, y - 0.04, a * 0.68, y + 0.063, side, z + 0.17)
    plate('#10225466', side, z + 0.05, a, y, b, y - 0.04, b * 0.63, y + 0.024,
      b, y - 0.034, a, y + 0.009, side, z + 0.065)
    plate(m.sky + 'a4', side, z + 0.05, a, y, b, y - 0.04, a, y - 0.005, side, z + 0.04)
    if (p > 0.37) plate(m.edge + '77', a, y, a * 0.8, y + 0.072, a - side * 0.044, y + 0.062)
  }
  function panels() {
    const frost = id === 'midnight' || id === 'polar'
    const pitch = frost ? 0.293 : id === 'neon' ? 0.185 : 0.24
    const first = flow % pitch
    for (let i = 0; i * pitch + first < Skyway.depth; i++) {
      const z = first + i * pitch
      if (z > 1.26 && Math.min(point(-1.15, z).y, point(1.15, z).y) > h * 1.05) break
      const n = Math.floor(flow / pitch) - i
      const fade = Math.min(1, Math.max(0, (z - 0.04) * 2.8))
      const thick = Math.max(0.8, point(0, z).k * u * 5)
      if (fade > 0) {
        ctx.globalAlpha = fade
        if (frost) {
          plate('#1322527f', -1, z, -0.42, z + 0.016, 0.29, z - 0.008, 1, z + 0.023,
            1, z + 0.029, 0.29, z - 0.005, -0.42, z + 0.024, -1, z + 0.009)
          plate(m.sky + '69', -1, z, -0.42, z + 0.016, 0.29, z - 0.008, -0.42, z + 0.011)
          ice(n % 2 ? 1 : -1, z, n)
        } else seams(z, thick, m.sky + '81')
      }
      for (const side of [-1, 1]) {
        ctx.globalAlpha = fade
        const cap = z + pitch * 0.92
        if (!frost) {
          const a = side * 0.83
          plate(m.bounce + '34', a, z + 0.02, side, z + 0.02, side, cap, a, cap, side * 0.766,
            cap - 0.028, side * 0.766, z + 0.048)
          slab(m.sky + 'c1', a, z + 0.019, side * 0.971, z + 0.026)
          if (quality > 0.7) {
            for (let j = 0; j < 3; j++) {
              const t = z + 0.05 + j * 0.013
              slab('#0809248f', side * 0.85, t, side * 0.94, t + 0.005)
            }
          }
        }
        if (id === 'neon') {
          for (let j = 0; j < 4; j++) {
            const t = z + 0.04 + j * 0.028
            slab((j === 3 ? m.sky : m.edge) + '40', side * 0.4, t, side * 0.715, t + 0.018)
          }
        } else if (id === 'bloom') {
          // Broken leaf shadows in the pearlescent glaze.
          const a = side * (n % 2 ? 0.21 : 0.46)
          plate('#61f9ce28', side, z + 0.08, side * 0.48, z + 0.075, a, z + 0.115,
            side * 0.66, z + 0.138, side, z + 0.118)
          plate('#07183359', side, z + 0.124, side * 0.65, z + 0.14, a, z + 0.186,
            side * 0.71, z + 0.18, side, z + 0.155)
        } else if (id === 'ember' || id === 'eclipse') {
          slab(m.rim + '80', side * 0.76, z + 0.024, side * 0.45, z + 0.029)
          slab(m.rim + '75', side * 0.761, z + 0.024, side * 0.767, z + 0.11)
        }
        // Caps and recessed lamps are outside the playable width.
        slab(grade.skirt, side * 1.01, z + 0.01, side * 1.14, z + 0.036)
        slab(m.edge, side * 1.03, z + 0.012, side * 1.126, z + 0.02)
        slab('#fffbea', side * 1.063, z + 0.042, side * 1.084, cap)
        ctx.globalAlpha = 1
      }
    }
  }

  function shafts() {
    const { center, slope, period } = sun
    const frost = id === 'midnight' || id === 'polar'
    const broad = id === 'canyon' || id === 'bloom'
    const span = m.width
    const depth = (z) => Circuit.clamp(z, 0, Skyway.depth)
    for (let i = -1; i <= 2; i++) {
      const z = center + period * i
      if (z < -span - Math.abs(slope) || z > Skyway.depth + span + Math.abs(slope)) continue
      const p = point(0, z)
      const a = point(-1, z + slope)
      const b = point(1, z - slope)
      const tilt = (b.y - a.y) / (b.x - a.x)
      const d = (point(0, z + span).y - point(0, z - span).y) * 0.5 / (1 + tilt * tilt)
      const sunlight = ctx.createLinearGradient(p.x + d * tilt, p.y - d, p.x - d * tilt, p.y + d)
      const strength = Math.min(1, Math.max(0, (z + 0.18) * 1.96))
      if (!strength) continue
      ctx.globalAlpha = strength
      // A brush of warm light or fractured silver. Project both edges
      // separately through the curved section at the crest.
      ctx.fillStyle = stops(sunlight, [
        [0, m.bounce + '00'], [0.28, m.bounce + '3d'], [0.47, m.sky + (broad ? '81' : '50')],
        [0.56, m.sky + (frost ? 'ac' : '86')], [0.6, m.sky + '4c'], [1, m.sky + '00']
      ])
      ctx.beginPath()
      for (const sign of [-1, 1]) {
        for (let j = -5; j <= 5; j++) {
          const lane = j * 0.222 * sign
          const v = point(lane, depth(z - slope * lane + sign * span * 1.33))
          ctx.lineTo(v.x, v.y)
        }
      }
      ctx.closePath()
      ctx.fill()
      for (let j = -8; j < 8; j++) {
        const lane = j / 8
        const part = (j % 3) * 0.009
        const t = z - slope * lane + part + 0.013
        if (t < 0.11 || t > Skyway.depth) continue
        const length = frost ? 0.17 + part * 4 : 0.084
        const end = lane + length
        const y = t - length * slope
        if (frost || Math.abs(j) > 4)
          plate(m.reflection + (frost ? '77' : '64'), lane, t, end, y, end - 0.02, y + 0.01)
        if (frost && quality > 0.7)
          plate(m.reflection + '69', lane, t + 0.045, end, y + 0.05, lane, t + 0.059)
      }
      for (const side of [-1, 1]) {
        const v = point(side * 1.08, z - side * slope)
        if (z - side * slope > 0)
          glow(v.x, v.y, u * v.k * 138, m.reflection + '80')
      }
    }
    ctx.globalAlpha = 1
  }
  function road(r) {
    const band = edges()
    const frost = id === 'polar' || id === 'midnight'
    const horizon = point(0, 0)
    const [far, high, low, near] = m.floor
    // Only the last few metres fade. Nothing on the playing surface
    // above the transition can expose the distant sky under a hazard.
    const floor = stops(ctx.createLinearGradient(0, horizon.y - 0.015 * h, 0, h), [
      [0, far + '00'], [0.04, far + '18'], [0.09, high], [0.32, high], [0.72, low], [1, near]
    ])
    band(-1.09, 1.09, floor, 0, 0, true)
    for (const side of [-1, 1]) {
      const stripe = (a, b, color, top, bottom) => band(a * side, b * side, color, top, bottom)
      if (frost) {
        // A wash of colored light appears to come from underneath the ice.
        stripe(0.36, 0.67, m.edge + '0d')
        stripe(0.55, 0.784, m.edge + '0b')
        stripe(0.58, 0.637, m.sky + '10')
        stripe(0.84, 0.93, m.edge + '27')
      } else {
        stripe(0.38, 0.762, m.bounce + '12')
        stripe(0.373, 0.381, '#0e0a275f')
        stripe(0.381, 0.384, grade.core)
        stripe(0.75, 0.759, '#140a276b')
      }
      stripe(0.94, 1.03, m.rim + '38')
      stripe(0.97, 0.993, m.sky + '52')
      stripe(1.02, 1.14, grade.skirt, 0, 19)
      stripe(1.14, 1.14, grade.rim, 15, 20)
      stripe(1.035, 1.115, grade.rim, 0, -3)
      stripe(1.056, 1.089, grade.core, -1, -2)
      stripe(1.093, 1.123, grade.skirt, -2, 4)
    }
    panels()
    shafts()
    ctx.save()
    ctx.translate(horizon.x, horizon.y)
    ctx.scale(w / 1440, h / 810)
    ctx.scale(1, 0.33)
    glow(0, 73, 270, far + 'c9')
    glow(0, 64, 163, m.sky + '53')
    ctx.restore()
    if (r.seconds && r.seconds - r.t < 2.3) {
      const z = 1 - (r.seconds - r.t) * 0.52
      if (z > 0)
        for (let i = 0; i < 30; i++)
          slab(i % 2 ? '#191536aa' : '#fff9ced9', i / 15 - 1, z, (i + 1) / 15 - 1, z + 0.04)
    }
  }
  function velocity() {
    const power = camera.power
    if (power < 0.01 || reduced.matches) return
    const origin = point(0, 0)
    for (let j = 0; j < 2; j++) {
      ctx.beginPath()
      for (let i = j; i < 44; i += 2) {
        const dir = i * 2.39996
        const k = (clock * 1.7 + i * 0.38196) % 1
        const x = Math.cos(dir) * w * 0.63
        const y = Math.sin(dir) * h * 0.71
        const radius = 0.55 + k * 0.57
        const end = radius + (0.082 + (i % 5) * 0.04) * power
        ctx.moveTo(origin.x + x * radius, origin.y + y * radius)
        ctx.lineTo(origin.x + x * end, origin.y + y * end)
      }
      ctx.globalAlpha = power * (j ? 0.45 : 0.31)
      ctx.strokeStyle = j ? m.reflection : '#7ee7ff'
      ctx.lineWidth = u * (j ? 1.6 : 3.5)
      ctx.stroke()
    }
    ctx.globalAlpha = 1
  }
  function draw(r) {
    if (skyLayer) ctx.drawImage(skyLayer, 0, 0, w, h * 0.54)
    scenery(r, w, h, u, clock, flow, camera, light)
    road(r)
    velocity()
    fleet.lights(r, point, u, camera.power)
  }
  return { update, point, draw, light }
}
