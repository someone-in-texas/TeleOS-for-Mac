// Blender Cycles sprite sheets. One painter serves the course, the title,
// the starting grid and the paint preview. The runtime needs no 3D driver.
'use strict'
function flightFleet(ctx, { glow, ellipse, shape, path }) {
  const images = new Map()
  function load(name) {
    if (!images.has(name)) {
      const image = new Image()
      image.src = 'fleet/' + name + '.webp'
      images.set(name, image)
    }
    return images.get(name)
  }
  load('display-0')
  load('bank-0')
  // First drawing a large sheet can stall a flight in WebKit. Prepare
  // these four once without waiting to show the title or accept input.
  // Replace the image in the cache. Portraits still need their DOM images.
  for (const name of ['items', 'debris', 'magma', 'vapor']) {
    const image = load(name)
    if (image.decode && typeof createImageBitmap === 'function') {
      image.decode()
        .then(() => createImageBitmap(image))
        .then((bitmap) => images.set(name, bitmap))
        .catch(() => {}) // Keep drawing from the image or its vector fallback.
    }
  }
  const powers = { star: '#ff65db', bolt: '#61edff', magnet: '#c391ff', repair: '#67ffab' }
  const chips = Object.keys(powers)
  const paints = [0, 7, 8, 9]
  const bank = (turn) => Math.round(12 + 12 * Circuit.clamp(turn, -1, 1))
  function tile(name, index, columns, size) {
    const pic = load(name)
    const width = pic.naturalWidth ?? pic.width
    if (pic.complete === false || !width) return false
    const cell = width / columns
    const x = cell * (index % columns),
      y = cell * Math.floor(index / columns)
    ctx.drawImage(pic, x + 0.5, y + 0.5, cell - 1, cell - 1, -size / 2, -size / 2, size, size)
    return true
  }
  // All ten paint finishes share these outlines. Project and retain a pose
  // only on its first use, including the three-quarter view in the Hangar.
  const trim = []
  function materials(frame) {
    const [a, b, c, d, e, f] = CometTrim.poses[frame]
    function polygon(points, sides = [-1, 1]) {
      const p = new Path2D()
      for (const side of sides) {
        for (let i = 0; i < points.length; i += 3) {
          const x = points[i] * side,
            y = points[i + 1],
            z = points[i + 2]
          const u = a * x + b * y + c * z,
            v = d * x + e * y + f * z
          if (i) p.lineTo(u, v)
          else p.moveTo(u, v)
        }
        p.closePath()
      }
      return p
    }
    return {
      edge: polygon(CometTrim.edge),
      enamel: polygon(CometTrim.lacquer),
      under: polygon(CometTrim.under),
      rims: polygon(CometTrim.alloy),
      canopy: polygon(CometTrim.visor, [1]),
      // Keep the far wing behind the rudder in the display pose.
      visible: frame === 25 && new Path2D('M-.5 -.5 H-.2 V-.05 H-.34 V.5 H-.5 Z M.1 -.5 H.5 V.5 H-.08 V0 H.1 Z')
    }
  }
  // Outside the passing band, multiple pilots and successive frames use
  // the same gradients. Keep only the last pair, including on world changes.
  let last
  function highlights(hero, level, sky) {
    if (last && last.hero === hero && last.level === level && last.sky === sky) return last
    const center = hero ? -0.019 + 0.147 * level : -0.125 + 0.073 * level
    const glass = ctx.createLinearGradient(center - 0.05, 0, center + 0.03, 0.04)
    glass.addColorStop(0, sky + '1a')
    glass.addColorStop(0.26, sky + '4b')
    glass.addColorStop(0.32, sky + 'be')
    glass.addColorStop(0.4, '#fffef7')
    glass.addColorStop(0.56, '#e6ffffaa')
    glass.addColorStop(0.57, sky + '2e')
    glass.addColorStop(1, sky + '10')
    const offset = 0.18 * (1 - level)
    const polish = ctx.createLinearGradient(-0.35 - offset, 0, 0.33 - offset, 0.34)
    polish.addColorStop(0, sky + '0c')
    polish.addColorStop(0.07, '#fffff8bd')
    polish.addColorStop(0.14, sky + '2c')
    polish.addColorStop(0.59, sky + '00')
    polish.addColorStop(0.9, sky + '14')
    polish.addColorStop(0.91, '#fffee7b8')
    polish.addColorStop(1, sky + '13')
    last = { hero, level, sky, glass, polish }
    return last
  }
  function finish(frame, size, { energy = 0.5, sky = '#ffedbe', bounce = '#6fbfff', reflection, reduced }) {
    if (typeof CometTrim === 'undefined' || typeof Path2D === 'undefined') return
    const hero = frame === 25
    const m = (trim[frame] ||= materials(frame))
    ctx.save()
    ctx.scale(size, size)
    const alpha = ctx.globalAlpha
    function coat(path, style, strength) {
      ctx.globalAlpha = alpha * strength
      ctx.fillStyle = style
      ctx.fill(path)
    }
    // Reflections travel across the glass as the pilot enters a light band.
    // A broad diagonal on the lacquer has a softer edge than the visor.
    const level = reduced ? 0.55 : energy
    const { glass, polish } = highlights(hero, level, sky)
    coat(m.canopy, glass, 0.54 + 0.44 * level)
    coat(m.rims, sky, 0.21 + 0.46 * level)
    if (hero) ctx.clip(m.visible)
    coat(m.enamel, polish, 0.39 + 0.39 * level)
    coat(m.edge, sky, 0.3 + 0.7 * level)
    coat(m.under, bounce, 0.31 + 0.23 * level)
    if (reflection) coat(m.under, reflection, 0.23 * level)
    ctx.restore()
  }
  const jets = new Map()
  function jet(x, y, dir, size, flare, boost, t, idle, reduced) {
    if (!jets.has(flare)) {
      const beam = ctx.createLinearGradient(0, 0, 0, 1)
      beam.addColorStop(0, '#ffffff')
      beam.addColorStop(0.11, flare)
      beam.addColorStop(0.42, flare + 'a8')
      beam.addColorStop(1, flare + '00')
      const haze = ctx.createRadialGradient(0, 0, 0, 0, 0, 1)
      haze.addColorStop(0, flare + 'a6')
      haze.addColorStop(1, flare + '00')
      jets.set(flare, { beam, haze })
    }
    const { beam, haze } = jets.get(flare)
    const wave = reduced ? 0 : 0.018 * Math.sin(t * 10)
    const length = idle ? 0.14 : 0.91 + 0.78 * boost + wave
    const radius = idle ? 0.036 : 0.042 + 0.018 * boost
    ctx.save()
    ctx.translate(x, y)
    ctx.rotate(dir)
    ctx.scale(size * radius, size * length)
    ctx.save()
    ctx.scale(idle ? 1.49 : 2.18, 0.82)
    ctx.fillStyle = haze
    ctx.beginPath()
    ctx.arc(0, 0, 1, 0, Math.PI)
    ctx.fill()
    ctx.restore()
    shape(beam, [-0.81, 0, -0.95, 0.14, 0, 1, 0.95, 0.14, 0.81, 0])
    shape('#f0ffffed', [-0.51, 0, -0.3, 0.15, 0, 0.39 + 0.15 * boost, 0.3, 0.15, 0.51, 0])
    ctx.restore()
  }
  // On the cover both trails are still luminous beyond the far lip of
  // the hoop. Bend them gently away from the ship after the crossing.
  const plume = ctx.createLinearGradient(0, 0, 0, 0.91)
  plume.addColorStop(0, '#efffff')
  plume.addColorStop(0.21, '#72ffff')
  plume.addColorStop(0.69, '#19ffff')
  plume.addColorStop(1, '#009eff00')
  function posterJet(x, y, dir, size) {
    ctx.save()
    ctx.translate(x, y)
    ctx.rotate(dir)
    ctx.scale(size, size)
    ctx.beginPath()
    ctx.moveTo(0, 0)
    ctx.bezierCurveTo(0, 0.42, -0.008, 0.69, -0.041, 1)
    ctx.strokeStyle = plume
    for (let i = 18; i >= 0; i--) {
      ctx.globalAlpha = i ? 0.14 * (1 - i / 19) ** 2 : 1
      ctx.lineWidth = 0.029 + 0.0065 * i
      ctx.stroke()
    }
    ctx.restore()
  }
  function ship(x, y, turn, size, paint, flare, drive, t, display = null, reflection = false, lighting = {}) {
    const hero = display !== null
    const frame = hero ? 25 : bank(turn)
    const port = CometPorts[frame]
    const direction = Math.atan2(-port[4], port[5])
    const { boost = drive ? 1 : 0, hangar, reduced } = lighting
    ctx.save()
    ctx.translate(x, y)
    if (hero) ctx.rotate(display)
    if (reflection) ctx.scale(1, -0.42)
    else {
      if (drive) {
        ellipse(0, 0, size * 0.48, size * 0.445, flare + '11')
        ctx.lineWidth = 0.012 * size
        ctx.strokeStyle = flare + 'da'
        ctx.stroke()
        const angle = reduced ? 4 : t * 3
        ctx.beginPath()
        ctx.ellipse(0, 0, size * 0.49, size * 0.455, 0, angle, angle + 1.16)
        ctx.strokeStyle = '#ffffffd4'
        ctx.stroke()
      }
      for (let j = 0; j < 4; j += 2) {
        const x = port[j] * size, y = port[j + 1] * size
        if (hero && !hangar) posterJet(x, y, direction, size)
        else jet(x, y, direction, size, flare, boost, t, hangar, reduced)
      }
    }
    // The stock paint is warm in cache while a newly unlocked one decodes.
    const sheet = hero ? 'display-' : 'bank-',
      n = hero ? 0 : frame,
      columns = hero ? 1 : 5
    if (tile(sheet + paint, n, columns, size) || tile(sheet + '0', n, columns, size)) {
      if (!reflection) finish(frame, size, lighting)
    } else {
      // Derive both axes from the nozzle data so even a missing Hangar
      // portrait has a keel and two nacelles attached to the actual jets.
      const [lx, ly, rx, ry, dx, dy] = port
      const wx = (rx - lx) * 2.64,
        wy = (ry - ly) * 2.64
      ctx.save()
      ctx.scale(size, size)
      shape('#fff7e9', [
        -dx * 1.32, -dy * 1.32, dx * 0.68 + wx, dy * 0.68 + wy,
        dx * 0.42, dy * 0.42, dx * 0.68 - wx, dy * 0.68 - wy
      ])
      shape(Circuit.paints[paint]?.[1] || flare, [-dx * 1.43, -dy * 1.43, rx, ry, lx, ly])
      ctx.rotate(direction)
      ellipse(0, -0.103, 0.045, 0.078, '#183481')
      ctx.restore()
      for (let i = 0; i < 4; i += 2)
        ellipse(port[i] * size, port[i + 1] * size, 0.051 * size, 0.05 * size, '#32416d')
    }
    if (!reflection) {
      for (let i = 0; i < 4; i += 2) {
        const sx = port[i] * size,
          sy = port[i + 1] * size
        glow(sx, sy, size * (hangar ? 0.075 : 0.103 + 0.044 * boost), flare + 'b9')
        ellipse(sx, sy, 0.028 * size, 0.024 * size, '#f3ffff')
      }
    }
    ctx.restore()
  }
  function glint(x, y, span) {
    ctx.save()
    ctx.translate(x, y)
    ctx.scale(span, span)
    shape('#fffee9', [0, -1.32, 0.14, -0.16, 1, 0, 0.14, 0.16, 0, 1.32, -0.14, 0.16, -1, 0, -0.14, -0.16])
    ctx.restore()
  }
  function stroke(rx, ry, center, start, sweep, width, color) {
    ctx.beginPath()
    ctx.ellipse(0, center, rx, ry, 0, start, start + sweep)
    ctx.lineWidth = width
    ctx.strokeStyle = color
    ctx.stroke()
  }
  const tau = 2 * Math.PI
  const ringGlow = ctx.createRadialGradient(0, 0, 53, 0, 0, 123)
  ringGlow.addColorStop(0, '#ffaf1400')
  ringGlow.addColorStop(0.48, '#ffbd2c68')
  ringGlow.addColorStop(1, '#ff8a1700')
  // A cool shadow separates the meteor from sunlit panels, including
  // when the rock and the road have similar luminance.
  const shade = ctx.createRadialGradient(0, 3, 37, 0, 3, 72)
  shade.addColorStop(0, '#100620ef')
  shade.addColorStop(0.4, '#1e092cb0')
  shade.addColorStop(1, '#220a2d00')
  function ringFace(spin, reflection) {
    // Match the front lip of the tilted 245-unit Blender hoop. Its center is
    // higher than the pilot's contact plane because the rim has real depth.
    const angle = spin * 1.22
    if (!tile('items', 64 + phase(spin, 19, 16), 8, 245)) {
      stroke(89, 77, 1, 0, tau, 22, '#ab3e08')
      stroke(89, 77, -4, 0, tau, 15, '#ffc01d')
      stroke(83, 72, -4, 0, tau, 3, '#fff7a4')
    }
    if (reflection) return
    stroke(97, 84, -2, 3.24, 1.35, 2.8, '#fff9b8')
    stroke(81, 70, -3, 0.41, 1.91, 2.5, '#ffe996')
    stroke(88, 76, -5, angle - 0.46, 0.49, 4, '#fff7adaa')
    glint(88 * Math.cos(angle), 76 * Math.sin(angle) - 5, 11)
  }
  function ringFront(x, y, size, spin) {
    ctx.save()
    ctx.translate(x, y)
    ctx.scale(size, size)
    ctx.beginPath()
    ctx.rect(-104, 6, 208, 92)
    ctx.clip()
    ringFace(spin, false)
    ctx.restore()
  }
  // Keep every pickup identifiable if its model sheet has not decoded.
  const symbols = {
    bolt: [3, -36, -26, 4, -5, 4, -13, 36, 26, -9, 9, -9, 17, -36],
    repair: [
      -10, -32, 10, -32, 10, -10, 32, -10, 32, 10, 10, 10,
      10, 32, -10, 32, -10, 10, -32, 10, -32, -10, -10, -10
    ],
    star: [0, -36, 10, -12, 35, -11, 15, 6, 21, 30, 0, 17, -21, 30, -15, 6, -35, -11, -10, -12]
  }
  const tops = ctx.createLinearGradient(0, -34, 0, 32)
  tops.addColorStop(0, '#ffffffba')
  tops.addColorStop(0.39, '#ffffff54')
  tops.addColorStop(0.405, '#ffffff09')
  tops.addColorStop(1, '#13003537')
  function signal(kind, color) {
    if (kind === 'magnet') {
      stroke(19, 19, 3, 0, Math.PI, 15, color)
      ctx.fillStyle = color
      ctx.fillRect(-26.5, -23, 15, 27)
      ctx.fillRect(11.5, -23, 15, 27)
    } else shape(color, symbols[kind])
  }
  function phase(spin, rate, frames) {
    return ((Math.floor(spin * rate) % frames) + frames) % frames
  }
  function object(kind, x, y, size, spin, variant = 0, light = 0, reflection = false) {
    const chip = chips.indexOf(kind),
      ring = kind === 'ring',
      rock = kind === 'rock'
    const color = powers[kind] || (rock ? '#ff3856' : '#ffbd38')
    ctx.save()
    ctx.translate(x, y)
    if (reflection) ctx.scale(0.96, -0.46)
    ctx.scale(size, size)
    if (rock && !light) ellipse(0, 3, 72, 72, shade)
    else if (!reflection && !ring) glow(0, 0, rock ? 87 : 82, color + (chip >= 0 ? '8c' : rock ? '85' : '72'))
    if (chip >= 0) {
      const angle = Math.round(7.5 + Math.sin(spin * 2.7) * 7.5)
      if (!tile('items', chip * 16 + angle, 8, 148)) {
        ellipse(0, 0, 55, 54, '#161431')
        stroke(51, 50, 0, 0, tau, 6, color)
        signal(kind, color)
      } else if (!reflection) {
        // Catch a highlight on the raised face as it turns in its bezel.
        const yaw = (angle / 15 - 0.5) * 1.08
        ctx.save()
        ctx.transform(Math.cos(yaw), 0.159 * Math.sin(yaw), 0, 0.987, 15 * Math.sin(yaw), -2.4 * Math.cos(yaw))
        signal(kind, tops)
        ctx.restore()
      }
      if (!reflection) {
        stroke(59, 59, 0, spin * 2.3, 2.36, 4.2, color)
        stroke(59, 59, 0, spin * 2.3 + Math.PI, 2.36, 4.2, color)
        glint(58 * Math.cos(spin * 2.3), 58 * Math.sin(spin * 2.3), 8)
      }
    } else if (ring) {
      if (!reflection) {
        ctx.save()
        ctx.scale(1, 0.868)
        ellipse(0, 0, 123, 123, ringGlow)
        ctx.restore()
      }
      ringFace(spin, reflection)
    } else if (rock) {
      const n = variant % 3
      const frame = n * 32 + phase(spin, 9 + n * 1.5, 32)
      const hot = light && tile('magma', frame, 16, 169)
      if (!hot && !tile('debris', frame, 16, 169) && !tile('magma', frame, 16, 169)) {
        shape('#ae294a', [-57, 1, -34, -42, 0, -53, 41, -36, 54, 3, 24, 52, -32, 44])
        shape('#401c39', [-57, 1, -12, 13, 41, -36, 54, 3, 24, 52, -32, 44])
        shape('#ff8162', [-45, -20, -11, -38, 26, -33, -8, -27])
      }
      if (!reflection) {
        if (light) {
          ctx.globalAlpha *= light
          glow(0, 27, 53, '#ff893b86')
        } else {
          ctx.globalAlpha *= 0.36
          tile('magma', frame, 16, 169)
        }
      }
    } else {
      if (!tile('debris', 96 + phase(spin, 24, 32), 16, 128)) {
        shape('#ffb315', [0, -53, 31, 0, 0, 53, -31, 0])
        shape('#fff7a3', [0, -53, 0, 0, -31, 0])
        shape('#b14209', [0, 53, 0, 0, 31, 0])
      }
      if (!reflection) {
        const shine = 0.5 + 0.5 * Math.sin(spin * 3)
        shape('#e967095f', [0, -51, -1, -3, -26, -5])
        shape('#fffffed9', [0, -51, 6, -4, -1, -3])
        glint(-13, -21, 5 + 10 * shine)
      }
    }
    ctx.restore()
  }
  function vapor(x, y, world, seed, size, alpha, angle) {
    if (alpha < 0.008) return
    ctx.save()
    ctx.globalAlpha *= alpha
    ctx.globalCompositeOperation = 'screen'
    ctx.translate(x, y)
    ctx.rotate(angle)
    tile('vapor', (world === 5 ? 0 : world === 6 ? 1 : world) * 4 + (seed % 4), 4, size)
    ctx.restore()
  }
  // At any fixed depth the road projection is linear in lane. Calculate
  // the two basis points once per slice for all eight headlights.
  const sections = Array.from({ length: 8 }, () => ({}))
  const bands = [[0.38, 0.32], [0.19, 0.68]]
  const cone = new Float32Array(sections.length * 4)
  let lamp
  function lights(r, point, unit, power) {
    const night = Circuit.worlds[r.world].night
    if (!night && power < 0.05) return
    const tint = night ? (r.world === 5 ? '#ffd29b' : '#83ebff') : '#9bfcff'
    if (lamp?.tint !== tint) {
      const lens = ctx.createRadialGradient(0, 0, 0, 0, 0, 1)
      lens.addColorStop(0, '#fffddd')
      lens.addColorStop(0.27, tint + '95')
      lens.addColorStop(1, tint + '00')
      lamp = { tint, lens }
    }
    for (let j = 0; j < sections.length; j++) {
      const at = sections[j],
        f = j / (sections.length - 1)
      const z = 1 - 0.79 * f
      const center = point(0, z),
        edge = point(1, z)
      at.x = center.x
      at.y = center.y - 18 * unit * center.k
      at.dx = edge.x - center.x
      at.dy = edge.y - center.y
      at.f = f
    }
    const from = sections[0]
    const ramp = ctx.createLinearGradient(0, from.y, 0, sections[sections.length - 1].y)
    ramp.addColorStop(0, tint + 'a6')
    ramp.addColorStop(0.28, tint + '4d')
    ramp.addColorStop(0.68, tint + '14')
    ramp.addColorStop(1, tint + '00')
    const alpha = (ctx.globalAlpha * (night ? 0.85 : 0.21)) / Math.sqrt(r.pilots.length)
    ctx.save()
    ctx.globalCompositeOperation = 'lighter'
    for (const p of r.pilots) {
      if (!night && !p.shield && !p.star) continue
      for (const side of [-1, 1]) {
        for (const [width, intensity] of bands) {
          for (let j = 0; j < sections.length; j++) {
            const { x, y, dx, dy, f } = sections[j]
            const lane = p.lane + side * (0.046 + 0.139 * f) + 0.09 * p.speed * f
            const radius = 0.015 + f * width * (night ? 1 : 0.63)
            const shift = x + 8 * unit * p.speed * (1 - f)
            const i = 2 * j,
              k = cone.length - i - 2
            cone[i] = shift + dx * (lane - radius)
            cone[i + 1] = y + dy * (lane - radius)
            cone[k] = shift + dx * (lane + radius)
            cone[k + 1] = y + dy * (lane + radius)
          }
          ctx.globalAlpha = alpha * intensity
          shape(ramp, cone)
        }
        const origin = from.x + from.dx * p.lane + (side * 28 + p.speed * 8) * unit
        ctx.globalAlpha = alpha
        ctx.save()
        ctx.translate(origin, from.y)
        ctx.scale(unit * 45, unit * 45)
        ellipse(0, 0, 1, 1, lamp.lens)
        ctx.restore()
      }
    }
    ctx.restore()
  }
  return { ship, object, ringFront, vapor, bank, paints, powers, lights, load }
}
