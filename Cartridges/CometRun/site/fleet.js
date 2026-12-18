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
  for (const name of ['display-0', 'bank-0', 'debris', 'magma', 'items', 'vapor']) load(name)
  const powers = { star: '#ff65db', bolt: '#61edff', magnet: '#c391ff', repair: '#67ffab' }
  const chips = Object.keys(powers)
  const paints = [0, 7, 8, 9]
  const bank = (turn) => Math.round(12 + 12 * Circuit.clamp(turn, -1, 1))
  function tile(name, index, columns, size) {
    const pic = load(name)
    if (!pic.complete || !pic.naturalWidth) return false
    const cell = pic.naturalWidth / columns
    const x = cell * (index % columns),
      y = cell * Math.floor(index / columns)
    ctx.drawImage(pic, x + 0.5, y + 0.5, cell - 1, cell - 1, -size / 2, -size / 2, size, size)
    return true
  }
  function jet(x, y, dir, size, flare, drive, t) {
    ctx.save()
    ctx.translate(x, y)
    ctx.rotate(dir)
    const tail = size * ((drive ? 1.69 : 0.79) + 0.039 * Math.sin(t * 44 + x))
    const radius = size * (drive ? 0.069 : 0.046)
    const beam = ctx.createLinearGradient(0, 0, 0, tail)
    beam.addColorStop(0, '#ffffff')
    beam.addColorStop(0.11, flare + 'fa')
    beam.addColorStop(0.42, flare + '88')
    beam.addColorStop(1, flare + '00')
    shape(beam, [-radius, -1, -radius * 1.15, tail * 0.17, 0, tail, radius * 1.15, tail * 0.17, radius, -1])
    shape('#f0ffffc8', [-radius * 0.56, -1, 0, tail * 0.23, radius * 0.56, -1])
    glow(0, tail * 0.06, 3.45 * radius, flare + '94')
    ctx.restore()
  }
  function ship(x, y, turn, size, paint, flare, drive, t, display = null, reflection = false) {
    const hero = display !== null
    const frame = hero ? 25 : bank(turn)
    const port = CometPorts[frame]
    const direction = Math.atan2(-port[4], port[5])
    ctx.save()
    ctx.translate(x, y)
    if (hero) ctx.rotate(display)
    else if (reflection) ctx.scale(1, -0.42)
    if (!reflection) {
      if (drive) {
        glow(0, 0, size * 0.8, flare + '9f')
        ellipse(0, 0, size * 0.48, size * 0.445, flare + '15')
        ctx.lineWidth = 0.013 * size
        ctx.strokeStyle = flare + 'e1'
        ctx.stroke()
        ctx.beginPath()
        ctx.ellipse(0, 0, size * 0.512, size * 0.471, 0, t * 4, t * 4 + 1.34)
        ctx.strokeStyle = '#ffffffbf'
        ctx.stroke()
      }
      for (let j = 0; j < 4; j += 2) jet(port[j] * size, port[j + 1] * size, direction, size, flare, drive, t)
    }
    // The stock paint is warm in cache while a newly unlocked one decodes.
    const sheet = hero ? 'display-' : 'bank-',
      n = hero ? 0 : frame,
      columns = hero ? 1 : 5
    if (!tile(sheet + paint, n, columns, size) && !tile(sheet + '0', n, columns, size)) {
      shape('#fff7e9', [0, -size * 0.34, size * 0.43, size * 0.18, 0, size * 0.1, -size * 0.43, size * 0.18])
    }
    if (!reflection) {
      for (let i = 0; i < 4; i += 2) {
        const sx = port[i] * size,
          sy = port[i + 1] * size
        glow(sx, sy, size * (drive ? 0.176 : 0.118), flare + 'cc')
        ellipse(sx, sy, 0.031 * size, 0.028 * size, '#f3ffff')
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
  function object(kind, x, y, size, spin, variant = 0, light = 0, reflection = false) {
    const chip = chips.indexOf(kind),
      ring = kind === 'ring',
      rock = kind === 'rock'
    const color = powers[kind] || (rock ? '#ff3856' : '#ffbd38')
    const phase = (rate, frames) => ((Math.floor(spin * rate) % frames) + frames) % frames
    ctx.save()
    ctx.translate(x, y)
    if (reflection) ctx.scale(0.96, -0.46)
    ctx.scale(size, size)
    if (!reflection)
      glow(0, 0, ring ? 136 : 102, color + (chip >= 0 ? '94' : rock ? (light ? 'bd' : '52') : '78'))
    if (chip >= 0) {
      const angle = Math.round(7.5 + Math.sin(spin * 2.7) * 7.5)
      tile('items', chip * 16 + angle, 8, 148)
      if (!reflection) {
        ctx.beginPath()
        ctx.arc(0, 0, 60, spin * 3, spin * 3 + 2.5)
        ctx.strokeStyle = color
        ctx.lineWidth = 3
        ctx.stroke()
        glint(53 * Math.cos(spin * 3), 53 * Math.sin(spin * 3), 9)
      }
    } else if (ring) {
      tile('items', 64 + phase(19, 16), 8, 245)
      if (!reflection) {
        const angle = spin * 1.22
        const sx = 89 * Math.cos(angle),
          sy = 77 * Math.sin(angle)
        glow(sx, sy, 32, '#fffbc9c5')
        glint(sx, sy, 12)
      }
    } else if (rock) {
      const n = variant % 3
      const frame = n * 32 + phase(9 + n * 1.5, 32)
      if (!light || !tile('magma', frame, 16, 169)) tile('debris', frame, 16, 169)
      if (light && !reflection) {
        // A distant hazard keeps a red rim. Its near face warms in the beams.
        glow(
          0,
          31,
          70,
          '#ff7138' +
            Math.round(12 + 106 * light)
              .toString(16)
              .padStart(2, '0')
        )
        glow(-18, -30, 48, '#ff2e3b60')
      }
    } else {
      tile('debris', 96 + phase(24, 32), 16, 128)
      if (!reflection) {
        const shine = Math.max(0, Math.sin(spin * 4))
        if (shine > 0.08) glint(-13, -19, 16 * shine)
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
  function lights(r, point, unit, power) {
    const night = Circuit.worlds[r.world].night
    if (!night && power < 0.05) return
    const count = r.pilots.length
    ctx.save()
    ctx.globalCompositeOperation = 'lighter'
    for (const p of r.pilots) {
      if (!night && !p.shield && !p.star) continue
      const at = point(p.lane, 1)
      const tint = night ? (r.world === 5 ? '#ffd29b' : '#83ebff') : '#9bfcff'
      const spread = night ? 0.36 : 0.21
      ctx.globalAlpha = (night ? 0.86 : 0.21) / Math.sqrt(count)
      for (const side of [-1, 1]) {
        const origin = { x: at.x + (side * 28 + p.speed * 8) * unit, y: at.y - 18 * unit }
        const ramp = ctx.createLinearGradient(0, at.y, 0, point(0, 0.12).y)
        ramp.addColorStop(0, tint + '99')
        ramp.addColorStop(0.29, tint + '48')
        ramp.addColorStop(0.66, tint + '18')
        ramp.addColorStop(1, tint + '00')
        // Trace the beams along the banked surface. Three penumbra bands
        // soften the edges without full-screen blur on Retina displays.
        for (const [radius, intensity] of [
          [1.48, 0.16],
          [1, 0.35],
          [0.72, 0.49]
        ]) {
          const cone = []
          for (let j = 0; j <= 18; j++) {
            const f = (j <= 9 ? j : 18 - j) / 9,
              z = 1 - 0.88 * f
            const center = p.lane + (0.046 + 0.164 * f) * side + 0.09 * p.speed * f
            const q = point(center + (j <= 9 ? -1 : 1) * (0.012 + f * spread * radius), z)
            cone.push(q.x + 8 * unit * p.speed * (1 - f), q.y - unit * 18 * q.k)
          }
          ctx.save()
          ctx.globalAlpha *= intensity
          shape(ramp, cone)
          ctx.restore()
        }
        const end = point(p.lane + 0.118 * side + 0.054 * p.speed, 0.71)
        glow(end.x, end.y, unit * 124, tint + '30')
        glow(origin.x, origin.y, unit * 48, tint + 'a3')
        glow(origin.x, origin.y, unit * 14, '#fffbd9')
      }
    }
    ctx.restore()
  }
  return { ship, object, vapor, bank, paints, powers, lights, load }
}
