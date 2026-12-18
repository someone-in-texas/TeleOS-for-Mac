// Flight radio. World tracks, sampled flybys and a fully procedural backup
// share one master bus. No playback is required to drive the simulation.
'use strict'
function flightSound() {
  // Duration excludes MP3 encoder padding. Trim the quiet opening of
  // Glasswing on repeat while keeping the full first ascent.
  const tracks = [
    ['Salt Flats Radio', 48, 0.74],
    ['Glasswing', 42, 0.54, 6],
    ['Night Market', 40, 0.62],
    ['Phototropism', 40, 0.55],
    ['Last Red Giant', 40, 0.62],
    ['Afterburners', 40, 0.56],
    ['Under the Ice', 42, 0.54]
  ]
  const voices = { ignition: 0.71, meteor: 0.96, flypast: 0.86, finish: 0.9 }
  const clips = new Map(),
    shots = new Map(),
    lastHit = new Map()
  let station = -1,
    playing,
    active = false,
    paused = false,
    voiceCount = 0
  let ctx,
    bus,
    previous = -1,
    option = 0
  try {
    const audio = Number(localStorage.getItem('comet.sound'))
    option = [0, 1, 2].includes(audio) ? audio : 0
    const saved = localStorage.getItem('comet.station')
    station = saved === 'synth' ? -2 : Circuit.worlds.findIndex((w) => w.id === saved)
  } catch {}
  function unlock() {
    try {
      if (!ctx) {
        ctx = new AudioContext({ latencyHint: 'interactive' })
        bus = ctx.createGain()
        bus.gain.value = 0.48
        const limiter = ctx.createDynamicsCompressor()
        limiter.threshold.value = -7
        limiter.knee.value = 8
        limiter.ratio.value = 8
        limiter.attack.value = 0.003
        limiter.release.value = 0.12
        bus.connect(limiter).connect(ctx.destination)
        for (const name of Object.keys(voices)) load(name).then((clip) => shots.set(name, clip))
      }
      if (!paused && ctx.state === 'suspended') ctx.resume().catch(() => {})
    } catch {}
  }
  async function load(name, track) {
    const url = 'audio/' + name + '.mp3'
    if (location.protocol !== 'file:') {
      try {
        const response = await fetch(url)
        if (!response.ok) throw Error('Unavailable audio')
        const buffer = await ctx.decodeAudioData(await response.arrayBuffer())
        if (track) {
          // Taper just the seam to suppress clicks between nonzero samples.
          const start = Math.round(0.025 * buffer.sampleRate),
            end = Math.min(buffer.length, start + track[1] * buffer.sampleRate)
          const repeat = start + (track[3] || 0) * buffer.sampleRate
          const n = Math.round(buffer.sampleRate * 0.004)
          for (let i = 0; i < buffer.numberOfChannels; i++) {
            const channel = buffer.getChannelData(i)
            for (let j = 0; j < n; j++) {
              channel[repeat + j] *= j / n
              channel[end - 1 - j] *= j / n
            }
          }
          return {
            buffer,
            start: start / buffer.sampleRate,
            repeat: repeat / buffer.sampleRate,
            end: end / buffer.sampleRate
          }
        }
        return { buffer }
      } catch {}
    }
    // Standalone file URLs often forbid fetch. Local media elements can
    // still play directly from disk in browsers that support it.
    try {
      const player = new Audio(url)
      player.preload = 'auto'
      return { player }
    } catch {
      return null
    }
  }
  function sample(name, p) {
    const clip = shots.get(name)
    if (!clip || option === 2 || paused || !ctx || ctx.state !== 'running' || voiceCount >= 5) return
    const t = ctx.currentTime
    if (t - (lastHit.get(name) ?? -1) < 0.115) return
    lastHit.set(name, t)
    if (clip.player) {
      clip.player.currentTime = 0
      clip.player.volume = voices[name] * 0.48
      clip.player.play().catch(() => {})
      return
    }
    const node = ctx.createBufferSource(),
      gain = ctx.createGain()
    node.buffer = clip.buffer
    gain.gain.value = voices[name]
    if (p && ctx.createStereoPanner) {
      const pan = ctx.createStereoPanner()
      pan.pan.value = p.lane * 0.58
      node.connect(pan).connect(gain)
    } else node.connect(gain)
    gain.connect(bus)
    voiceCount++
    node.onended = () => voiceCount--
    node.start()
  }
  function stop() {
    active = false
    if (!playing) return
    const { node, gain, player } = playing
    playing = null
    if (player) player.pause()
    if (node) {
      const t = ctx.currentTime
      gain.gain.cancelScheduledValues(t)
      gain.gain.setTargetAtTime(0, t, 0.046)
      node.stop(t + 0.24)
    }
  }
  function tune(index, time) {
    stop()
    const task = (playing = { index, time })
    const track = tracks[index]
    // Keep only the last two decoded sectors. Late decodes cannot start
    // music after a pause, change of station, or return to the title.
    if (!clips.has(index)) {
      if (clips.size >= 2) clips.delete(clips.keys().next().value)
      clips.set(index, load(Circuit.worlds[index].id, track))
    }
    clips
      .get(index)
      .then((clip) => {
        if (!clip || playing !== task || paused || option) return
        const at = task.time,
          duration = track[1],
          loop = track[3] || 0
        const position = at < duration ? at : loop + ((at - loop) % (duration - loop))
        if (clip.player) {
          const player = (task.player = clip.player)
          player.loop = true
          player.volume = track[2] * 0.48
          player.currentTime = position
          player
            .play()
            .then(() => {
              if (playing === task) active = true
            })
            .catch(() => {})
          return
        }
        const node = (task.node = ctx.createBufferSource()),
          gain = (task.gain = ctx.createGain())
        node.buffer = clip.buffer
        node.loop = true
        node.loopStart = clip.repeat
        node.loopEnd = clip.end
        const t = ctx.currentTime
        gain.gain.setValueAtTime(0.0001, t)
        gain.gain.linearRampToValueAtTime(track[2], t + 0.14)
        node.connect(gain).connect(bus)
        node.start(0, clip.start + position)
        active = true
      })
      .catch(() => {})
  }
  function sleep() {
    paused = true
    stop()
    for (const clip of shots.values()) clip?.player?.pause()
    ctx?.suspend().catch(() => {})
  }
  function wake() {
    paused = false
    if (ctx) unlock()
  }
  function note(n, d = 0.17, vol = 0.11, wave = 'triangle', delay = 0, slide = 0) {
    if (!ctx || !bus || option === 2 || ctx.state !== 'running') return
    const osc = ctx.createOscillator(),
      gain = ctx.createGain(),
      t = ctx.currentTime + delay
    const f = 440 * Math.pow(2, (n - 69) / 12)
    osc.type = wave
    osc.frequency.setValueAtTime(f, t)
    if (slide) osc.frequency.exponentialRampToValueAtTime(f * 2 ** (slide / 12), t + d)
    gain.gain.setValueAtTime(0.0001, t)
    gain.gain.linearRampToValueAtTime(vol, t + 0.008)
    gain.gain.exponentialRampToValueAtTime(0.0001, t + d)
    osc.connect(gain).connect(bus)
    osc.start(t)
    osc.stop(t + d)
  }
  function cue(type, p) {
    if (type === 'boost') sample('ignition', p)
    if (type === 'crash' || type === 'smash') sample('meteor', p)
    if (type === 'perfect' || type === 'sector' || type === 'star') sample('flypast', p)
    if (type === 'win') sample('finish')
    if (type === 'move') note(69, 0.09, 0.05)
    else if (type === 'count') note(79, 0.15, 0.1, 'sine')
    else if (type === 'go') note(91, 0.28, 0.12, 'sine')
    else if (type === 'crash') note(46, 0.32, 0.14, 'sawtooth', 0, -20)
    else if (type === 'boost') note(43, 0.39, 0.13, 'triangle', 0, 25)
    else if (type === 'smash') note(58, 0.14, 0.14, 'square', 0, -17)
    else if (type === 'crystal') note(77 + [0, 2, 4, 7, 9][p.streak % 5], 0.22, 0.13)
    else if (type === 'ring' || type === 'perfect') {
      note(79)
      note(86, 0.32, 0.13, 'sine', 0.07)
    } else if (type === 'gate') note(71, 0.22, 0.07)
    else if (type === 'lost') {
      note(62, 0.5)
      note(57, 0.7, 0.12, 'triangle', 0.14)
    } else if (type === 'select') {
      note(71, 0.14)
      note(76, 0.18, 0.1, 'triangle', 0.06)
    } else
      [65, 69, 72, 77].forEach((n, i) => note(n, 0.45, 0.1, 'triangle', i * (type === 'win' ? 0.12 : 0.045)))
  }
  function score(r) {
    if (option || !ctx || paused) return
    if (station !== -2) {
      const index = station >= 0 ? station : r.world
      const time = station >= 0 ? r.t : r.t % Circuit.sectorLength(r)
      if (playing?.index !== index) tune(index, time)
      else playing.time = time
      if (active) return
    }
    const k = Circuit.worlds[r.world].key
    const beat = Math.floor(r.t * 8)
    if (beat === previous) return
    previous = beat
    const root = k + [0, -5, -2, -7][Math.floor(beat / 32) % 4]
    if (beat % 4 === 0) note(47, 0.19, 0.24, 'sine', 0, -24)
    if (beat % 4 === 2) note(root - 12, 0.36, 0.15, 'triangle')
    if (beat % 8 === 4) note(65, 0.1, 0.034, 'sawtooth', 0, -21)
    if (beat % 2 === 1) note(107, 0.052, 0.012, 'square')
    if (r.t > 3 && beat % 2 === 0) {
      const arp = r.world % 2 === 0 ? [0, 7, 12, 15, 10, 7, 12, 7] : [0, 3, 10, 7, 15, 12, 7, 10]
      const pitch = root + arp[(beat >> 1) % 8]
      note(pitch, 0.32, 0.06, 'triangle', 0.014)
      note(pitch + 12, 0.42, 0.022, 'sine', 0.17)
    }
    if (beat % 16 === 0) for (const offset of [0, 7, 15]) note(root + offset, 1.94, 0.032, 'sine')
  }
  function cycle() {
    option = (option + 1) % 3
    stop()
    if (bus) bus.gain.setTargetAtTime(option === 2 ? 0 : 0.48, ctx.currentTime, 0.012)
    for (const clip of shots.values()) clip?.player?.pause()
    try {
      localStorage.setItem('comet.sound', option)
    } catch {}
    cue('select')
  }
  function choose(index) {
    station = index
    stop()
    try {
      localStorage.setItem('comet.station', index === -2 ? 'synth' : Circuit.worlds[index]?.id || 'auto')
    } catch {}
  }
  return {
    cue,
    unlock,
    score,
    cycle,
    stop,
    sleep,
    wake,
    choose,
    station: () => station,
    tracks: tracks.map((t) => t[0]),
    title: (world) =>
      option ? '' : station === -2 ? 'Original synth' : tracks[station >= 0 ? station : world][0],
    label: () => ['Music + FX', 'FX only', 'Off'][option]
  }
}
