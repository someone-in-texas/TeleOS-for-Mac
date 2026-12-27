// Injected at document start, in the main frame of a local cartridge only.
// The page has no API for raw HID, device identities, paths or native code.
((options) => {
  'use strict'
  const send = message => window.webkit.messageHandlers.consoleHost.postMessage(message)
  let suspended = false
  const notify = name => window.dispatchEvent(new Event(name))
  const nativeNow = performance.now.bind(performance)
  const nativeFrame = requestAnimationFrame.bind(window)
  const cancelFrame = cancelAnimationFrame.bind(window)
  const later = setTimeout.bind(window)
  const cancel = clearTimeout.bind(window)
  let stoppedAt = 0, elapsedPause = 0, handle = 0, pump = 0
  const now = () => (suspended ? stoppedAt : nativeNow()) - elapsedPause

  // Preserve timer deadlines, request order and animation time across Home.
  // Games that own their scheduler can opt out with suspension="cooperative".
  const timers = new Map(), frames = new Map()
  let animations = []
  function arm(timer) {
    timer.alarm = later(() => {
      if (suspended || !timers.has(timer.id)) return
      if (timer.repeat) {
        timer.at = now() + timer.delay
        arm(timer)
      } else timers.delete(timer.id)
      timer.fn.apply(window, timer.args)
    }, Math.max(0, timer.at - now()))
  }
  function schedule(repeat) {
    return (fn, ms = 0, ...args) => {
      if (typeof fn !== 'function') throw new TypeError('Pass a function to the timer')
      const delay = Math.max(0, Math.min(Number(ms) || 0, 2147483647))
      const timer = { id: ++handle, at: now() + delay, fn, delay, repeat, args }
      timers.set(timer.id, timer)
      if (!suspended) arm(timer)
      return timer.id
    }
  }
  function scheduleFrame() {
    if (!pump && !suspended && frames.size) pump = nativeFrame(tick)
  }
  function tick(timestamp) {
    pump = 0
    for (const id of Array.from(frames.keys())) {
      if (suspended) break
      const callback = frames.get(id)
      if (!callback) continue
      frames.delete(id)
      try { callback(timestamp - elapsedPause) } catch (error) { reportError(error) }
    }
    scheduleFrame()
  }
  if (options.managed) {
    Object.defineProperty(performance, 'now', { value: now, configurable: true })
    window.setTimeout = schedule(false)
    window.setInterval = schedule(true)
    window.clearTimeout = window.clearInterval = id => {
      const timer = timers.get(Number(id))
      if (timer) {
        cancel(timer.alarm)
        timers.delete(timer.id)
      }
    }
    window.requestAnimationFrame = callback => {
      const id = ++handle
      frames.set(id, callback)
      scheduleFrame()
      return id
    }
    window.cancelAnimationFrame = id => frames.delete(id)
  }

  // The Switch HORIPAD compatibility profile uses the five Firefox axes.
  // All other games get standard browser positions.
  let pads = [null, null, null, null]
  let playerCount = options.maxPlayers
  let closing = false
  const actuators = [null, null, null, null]
  const systemRumble = Object.freeze({
    minMagnitude: 0, maxMagnitude: 1, magnitudeLevels: null,
    strongFrequencyHz: null, weakFrequencyHz: null,
    maxDuration: options.maxRumbleTime, maxStartDelay: options.maxRumbleTime
  })
  const switchRumble = Object.freeze({
    ...systemRumble, magnitudeLevels: Object.freeze(options.switchRumbleMagnitudes),
    strongFrequencyHz: 160, weakFrequencyHz: 320
  })
  function vibrationFor(index, rumble) {
    if (!rumble) return null
    const { id, profile } = rumble
    if (actuators[index]?.id === id) return actuators[index].actuator
    const capabilities = profile === 'switchPro' ? switchRumble : systemRumble
    // One handle per live connection. An old snapshot cannot vibrate the
    // next controller to take this seat, even if both have the same name.
    async function playEffect(type, params = {}) {
      if (type !== 'dual-rumble') throw new DOMException('Unsupported effect', 'NotSupportedError')
      const { duration = 0, startDelay = 0, strongMagnitude = 0, weakMagnitude = 0 } = params
      if (![duration, startDelay].every(n => Number.isFinite(n) && n >= 0) ||
          ![strongMagnitude, weakMagnitude].every(n => Number.isFinite(n) && n >= 0 && n <= 1)) {
        throw new TypeError('Invalid rumble parameters')
      }
      if (closing || suspended || pads[index]?.vibrationActuator !== actuator) return 'preempted'
      const effect = {
        duration: Math.min(capabilities.maxDuration, duration),
        startDelay: Math.min(capabilities.maxStartDelay, startDelay),
        strongMagnitude, weakMagnitude
      }
      return window.webkit.messageHandlers.gamepadRumble.postMessage(JSON.stringify({ index, id, effect }))
    }
    const actuator = Object.freeze({
      type: 'dual-rumble', effects: Object.freeze(['dual-rumble']), playEffect,
      reset: () => playEffect('dual-rumble'),
      async pulse(value, duration) {
        const params = { duration, strongMagnitude: value, weakMagnitude: value }
        return (await playEffect('dual-rumble', params)) === 'complete'
      }
    })
    actuators[index] = { id, actuator, capabilities }
    return actuator
  }
  function padFor(frame, neutral) {
    if (!frame) return null
    // A personal profile may have any display name. Only a verified HID
    // endpoint can opt into the legacy layout. A suspended pad keeps it.
    const raw = options.rawHoripad && (neutral ? frame.mapping === '' : frame.verifiedHoripad)
    const values = neutral ? Array(16).fill(0) : [...frame.buttons]
    const axes = neutral ? [0, 0, 0, 0] : [...frame.axes]
    if (raw) {
      const dx = values[15] - values[14], dy = values[13] - values[12]
      const sector = (dx || dy) ? (Math.round(Math.atan2(dx, -dy) * 4 / Math.PI) + 8) % 8 : 8
      axes.unshift(sector * 2 / 7 - 1)
      values.fill(0, 12)
    } else values.push(0) // Home belongs to TeleOS
    const buttons = values.map(value => Object.freeze({ value, pressed: value > 0.5, touched: value > 0 }))
    const actuator = neutral ? frame.vibrationActuator : vibrationFor(frame.index, frame.rumble)
    return Object.freeze({
      id: frame.id, index: frame.index, connected: true, timestamp: performance.now(),
      mapping: raw ? '' : 'standard', axes: Object.freeze(axes), buttons: Object.freeze(buttons),
      switchLayout: frame.switchLayout, vibrationActuator: actuator,
      hapticActuators: Object.freeze(actuator ? [actuator] : [])
    })
  }
  function announce(type, pad) {
    const event = new Event(type)
    Object.defineProperty(event, 'gamepad', { value: pad })
    window.dispatchEvent(event)
  }
  // Games that sample once per animation frame can opt into retaining a
  // tap that began and ended between two polls. Never queue stick values
  // or replay input after a stall, seat change, suspension or disconnect.
  const taps = [new Map(), new Map(), new Map(), new Map()]
  let polling = false
  function pollGamepads() {
    polling = true
    const t = performance.now()
    return pads.map((pad, i) => {
      const pending = taps[i]
      if (!pending.size) return pad
      let buttons
      for (const [n, tap] of pending) {
        if (!pad || pad.buttons[n]?.pressed || t - tap.at > 80) continue
        buttons ??= pad.buttons.slice()
        buttons[n] = tap.button
      }
      pending.clear()
      return buttons ? Object.freeze({ ...pad, buttons: Object.freeze(buttons) }) : pad
    })
  }
  function update(frames, slot = -1) {
    const old = pads
    if (slot < 0) {
      pads = frames.map((frame, i) => i < playerCount ? padFor(frame, false) : null)
    } else {
      pads = old.slice()
      pads[slot] = slot < playerCount ? padFor(frames, false) : null
    }
    for (let i = Math.max(0, slot); i < (slot < 0 ? pads.length : slot + 1); i++) {
      if (!pads[i]?.vibrationActuator) actuators[i] = null
      if (old[i]?.id === pads[i]?.id && old[i]?.vibrationActuator === pads[i]?.vibrationActuator) {
        if (polling && pads[i]?.mapping === 'standard' && old[i]?.mapping === 'standard') {
          const next = pads[i]
          for (let n = 0; n < next.buttons.length; ++n) {
            const button = next.buttons[n]
            if (button.pressed && !old[i].buttons[n].pressed) taps[i].set(n, { button, at: next.timestamp })
          }
        }
        continue
      }
      taps[i].clear()
      if (old[i]) announce('gamepaddisconnected', { ...old[i], connected: false })
      if (pads[i]) announce('gamepadconnected', pads[i])
    }
  }
  for (const name of ['gamepadconnected', 'gamepaddisconnected']) {
    window.addEventListener(name, event => {
      if (event.isTrusted) event.stopImmediatePropagation()
    }, true)
  }
  Object.defineProperty(navigator, 'getGamepads', { value: () => pads.slice() })

  function suspend() {
    if (suspended) return
    stoppedAt = nativeNow()
    suspended = true
    for (const pending of taps) pending.clear()
    pads = pads.map(pad => padFor(pad, true))
    if (options.managed) {
      if (pump) cancelFrame(pump)
      pump = 0
      for (const timer of timers.values()) cancel(timer.alarm)
      animations = document.getAnimations().filter(animation => animation.playState === 'running')
      for (const animation of animations) animation.pause()
    }
    notify('blur')
    notify('teleos:suspend')
  }
  function resume(input) {
    if (!suspended) return
    elapsedPause += nativeNow() - stoppedAt
    suspended = false
    update(input)
    if (options.managed) {
      for (const timer of timers.values()) arm(timer)
      for (const animation of animations) if (animation.playState === 'paused') animation.play()
      animations = []
      scheduleFrame()
    }
    notify('focus')
    notify('teleos:resume')
  }

  // Mark file actions in the document so the game's own controller focus
  // traversal skips them. Native delegates also reject sheets and downloads.
  let immersive = !!options.immersive
  let windowedOnly = 'input[type=file], a[download], [data-teleos-windowed]'
  if (options.windowedOnly) {
    try {
      document.querySelector(options.windowedOnly)
      windowedOnly += ', ' + options.windowedOnly
    } catch { console.warn('Invalid windowedOnly selector') }
  }
  const changed = new WeakMap()
  function disable(el) {
    if (!el.isConnected || el.disabled || el.matches(':disabled,[inert]')) return
    const property = 'disabled' in el ? 'disabled' : 'inert'
    changed.set(el, property)
    el.setAttribute('data-teleos-disabled', property)
    el[property] = true
  }
  function restore(el) {
    const property = changed.get(el)
    if (!property) return
    changed.delete(el)
    el[property] = false
    el.removeAttribute('data-teleos-disabled')
  }
  function scan(node, selector, action) {
    if (node.nodeType !== 1) return
    if (node.matches(selector)) action(node)
    node.querySelectorAll(selector).forEach(action)
  }
  const watchControls = new MutationObserver(records => {
    for (const record of records) {
      if (record.type === 'attributes') {
        const el = record.target
        // A selector such as button:enabled stops matching when we disable
        // it. Only a change to the control's role should undo our own write.
        if (el.matches(windowedOnly)) disable(el)
        else if (!['disabled', 'inert'].includes(record.attributeName)) restore(el)
        continue
      }
      for (const node of record.removedNodes) {
        if (!node.isConnected) scan(node, '[data-teleos-disabled]', restore)
      }
      for (const node of record.addedNodes) scan(node, windowedOnly, disable)
    }
  })
  function applyMode() {
    if (!document.documentElement) return
    document.documentElement.toggleAttribute('data-teleos-fullscreen', immersive)
    if (immersive) {
      document.querySelectorAll(windowedOnly).forEach(disable)
      watchControls.observe(document, {
        childList: true, subtree: true, attributes: true,
        attributeFilter: ['disabled', 'inert', 'download', 'type', 'data-teleos-windowed']
      })
    } else {
      watchControls.disconnect()
      document.querySelectorAll('[data-teleos-disabled]').forEach(restore)
    }
  }
  function displayMode(value) {
    if (immersive === value) return
    immersive = value
    applyMode()
    notify('teleos:fullscreenchange')
  }
  document.addEventListener('DOMContentLoaded', () => {
    const style = document.createElement('style')
    style.textContent = '[data-teleos-disabled]{opacity:.38!important;filter:grayscale(1)!important;pointer-events:none!important}'
    document.head.append(style)
    applyMode()
  }, { once: true })
  const saveDocument = options.saves ? crypto.getRandomValues(new Uint32Array(4)).join('-') : null
  // Some games list their saves during parsing. Others start after the
  // load event. If the window lost focus during launch, wait for play in
  // either case. Never send a request during suspension or retry a write.
  let beginSaves
  const firstPlay = options.saves && new Promise(resolve => {
    beginSaves = () => { beginSaves = null; resolve() }
  })
  const progress = options.saves ? saveBridge(options, async body => {
    if (beginSaves) await firstPlay
    if (suspended || closing) return '{"error":"BUSY"}'
    return window.webkit.messageHandlers.progress.postMessage([saveDocument, body])
  }, () => closing || (suspended && !beginSaves)) : null
  const api = Object.freeze({
    ...(progress ? { saves: progress.api } : {}),
    version: 1, id: options.id,
    pollGamepads,
    maxPlayers: options.maxPlayers,
    get playerCount() { return playerCount },
    getRumbleCapabilities(index) {
      if (!Number.isInteger(index) || suspended || closing || !pads[index]?.vibrationActuator) return null
      return actuators[index]?.capabilities ?? null
    },
    setPlayerCount(count) {
      if (!Number.isInteger(count) || count < 1 || count > options.maxPlayers) return false
      if (count === playerCount) return true
      playerCount = count
      send('players:' + count)
      // The native router sends fresh frames for newly enabled seats.
      // Stop exposing any excluded devices even in the current JS turn.
      const old = pads
      pads = old.map((pad, i) => i < count ? pad : null)
      for (let i = count; i < old.length; ++i) {
        taps[i].clear()
        actuators[i] = null
        if (old[i]) announce('gamepaddisconnected', { ...old[i], connected: false })
      }
      return true
    },
    get suspended() { return suspended },
    get fullscreen() { return immersive },
    home: () => send('home'),
    showControllers: () => send('controllers')
  })
  Object.defineProperty(window, 'TeleOS', { value: api })
  Object.defineProperty(window, '__teleos', { value: Object.freeze({
    ...(progress ? { saveDocument, saveCheckpoint: progress.checkpoint, beginSaves: () => beginSaves?.() } : {}),
    input: frames => { if (!suspended) update(frames) },
    inputAt: (i, frame) => { if (!suspended && Number.isInteger(i) && i >= 0 && i < pads.length) update(frame, i) },
    suspend, resume, displayMode,
    close: () => {
      closing = true
      beginSaves?.()
      notify('teleos:close')
      // Give games with an existing pagehide handler a final synchronous save.
      window.dispatchEvent(new PageTransitionEvent('pagehide', { persisted: false }))
    }
  }) })
  update(options.frames)

  // Optional mount point, for cartridges with an existing browser-only
  // device chooser. Leave the game's own binding and calibration UI intact.
  if (options.panel) {
    const addAction = () => {
      const panel = document.querySelector(options.panel)
      if (!panel) return
      if (panel.hidden) panel.hidden = false
      if (panel.querySelector('[data-teleos-controller]')) return
      const button = document.createElement('button')
      button.type = 'button'
      button.className = 'btn teal'
      button.dataset.teleosController = ''
      button.textContent = 'Manage controllers in TeleOS'
      button.addEventListener('click', api.showControllers)
      panel.replaceChildren(button)
    }
    try {
      document.querySelector(options.panel)
      new MutationObserver(addAction).observe(document, {
        childList: true, subtree: true, attributes: true, attributeFilter: ['hidden']
      })
    } catch { console.warn('Invalid TeleOS controller panel selector') }
  }

  window.addEventListener('error', event => {
    if (event.target instanceof HTMLScriptElement || (event.message && document.readyState !== 'complete')) {
      send('script-error')
    }
  }, true)
})(__TELEOS_OPTIONS__)
