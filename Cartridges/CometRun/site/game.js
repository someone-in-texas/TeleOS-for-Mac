// Standalone cartridge. All screens use the same mouse, key and gamepad actions.
'use strict'
;(() => {
  const C = Circuit,
    by = (id) => document.getElementById(id)
  const canvas = document.querySelector('canvas'),
    view = flightView(canvas),
    sound = flightSound()
  const menu = by('menu'),
    hud = by('hud')
  const keys = new Set(),
    prior = new Map(),
    commands = new Map()
  const fmt = (n) => n.toLocaleString('en-US')
  const two = (n) => String(n).padStart(2, '0')
  const escape = (value) =>
    String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
  const unavailable = 'Storage unavailable. New progress will only last until you close the game.'
  const modes = { tour: 'Campaign', endless: 'Endless', daily: 'Daily Run', race: 'Quick Race' }
  const blank = '☆',
    solid = '★'
  const medal = (mask = 0) => [1, 2, 4].map((bit) => (mask & bit ? solid : blank)).join('')
  const tint = (i = world) => C.worlds[i].light
  let mode = 'title',
    kind = 'tour',
    world = 0,
    level = 0,
    profile,
    slot = 0,
    raceWorld = 0,
    raceSeconds = 60
  let run,
    selected,
    back,
    change,
    nameSubmit,
    gameTime = 0,
    previous = 0
  let pointer = null,
    padUI = false,
    snapshot = 0,
    toastTimer,
    intro = 0,
    notice = '',
    accents = 0
  let grid = [],
    launchDelay = 0,
    resultDelay = 0,
    confirmDelay = 0,
    lastCount = ''
  const resultsTime = 2.6
  const keyboardTwo = -1
  let naming = false,
    keysSuppressed = false
  const raceRecords = new Map()
  function store(key, value) {
    try {
      if (value === null) localStorage.removeItem(key)
      else localStorage.setItem(key, String(value))
      return true
    } catch {
      warn()
      return false
    }
  }
  function get(key) {
    try {
      return localStorage.getItem(key)
    } catch {
      warn()
      return null
    }
  }
  function warn() {
    by('warning').hidden = false
    by('warning').textContent = unavailable
  }
  const library = pilotLibrary(C, window.TeleOS?.saves, {
    getItem: k => localStorage.getItem(k),
    setItem: (k,v) => localStorage.setItem(k,v),
    removeItem: k => localStorage.removeItem(k)
  })
  const files = library.files
  let waiting = 0
  function failure(error) {
    if (error?.code === 'CANCELLED') return
    by('warning').hidden = false
    const message = {
      STALE: 'Pilot changed. Close and reopen Comet Run before saving.',
      QUOTA: 'Could not save. Free disk space, then try again before leaving.',
      DESKTOP: 'Open Comet Run in a normal window with a keyboard or mouse to review your pilot files.',
      REOPEN: 'Check your save folder and reopen TeleOS to verify your last successful save.'
    }
    by('warning').textContent = message[error?.code] ||
      'Pilot data unavailable. Your last good save is protected. Check Save Data before leaving.'
  }
  async function persist(job, done, rollback) {
    waiting++
    document.body.setAttribute('aria-busy', 'true')
    try {
      await job
    } catch (error) {
      rollback?.()
      failure(error)
      return
    } finally {
      if (!--waiting) document.body.removeAttribute('aria-busy')
    }
    done?.()
  }
  function finalPilot() {
    if (!profile || profile !== files[slot] || kind === 'race') return null
    if (run?.kind === 'tour' && !run.finished && (mode === 'flight' || mode === 'paused')) {
      profile.live = run
    }
    return { i: slot, pilot: profile }
  }
  slot = C.clamp(parseInt(get('comet.lastPilot'), 10) || 0, 0, 5)
  function save(done, rollback, background = false) {
    if (!profile || profile !== files[slot]) return
    const job = library.write(slot, profile)
    if (background) job.catch(failure)
    else persist(job, done, rollback)
  }
  function checkpoint(done) {
    if (run?.kind === 'tour' && !run.finished && (mode === 'flight' || mode === 'paused')) {
      profile.live = run
      snapshot = run.t
      save(done, null, !done)
    }
  }
  function popup(text) {
    const box = by('toast')
    clearTimeout(toastTimer)
    if (!naming) confirmDelay = 0.6
    box.hidden = false
    box.textContent = text
    toastTimer = setTimeout(() => (box.hidden = true), 2400)
  }
  function scene(index) {
    world = index
    const data = C.worlds[index]
    document.body.style.backgroundImage = 'url("' + (data.sky || data.id) + '.jpg")'
    document.body.classList.toggle('night', !!data.night)
    document.body.dataset.sky = data.id
    document.body.style.setProperty('--light', data.light)
    document.body.style.setProperty('--rim', data.rim)
  }
  // Decode the other skies ahead of the first flying sector change.
  const skies = C.worlds.map((w) => {
    const img = new Image()
    img.src = (w.sky || w.id) + '.jpg'
    return img
  })
  function art(i) {
    const w = C.worlds[i]
    return (
      'style="--art:url(' +
      (w.sky || w.id) +
      '.jpg);--tone:' +
      tint(i) +
      ';--shade:' +
      (w.night ? '#061039af' : '#14092a40') +
      '"'
    )
  }
  function btn(id, label, fn, style = '', disabled = false) {
    commands.set(id, fn)
    return (
      '<button id="' +
      id +
      '" class="' +
      style +
      '" ' +
      (disabled ? 'disabled' : '') +
      '>' +
      label +
      '</button>'
    )
  }
  function action(id, label, fn, style = '', info = '', disabled = false) {
    return btn(
      id,
      '<span>' + label + '</span>' + (info ? '<small>' + info + '</small>' : ''),
      fn,
      'action ' + style,
      disabled
    )
  }
  function backButton(title = 'Back') {
    return btn('back', '‹ &nbsp;' + title, () => back(), 'back')
  }
  function soundButton() {
    return btn(
      'sound',
      'Audio &nbsp;·&nbsp; ' + sound.label(),
      () => {
        sound.cycle()
        by('sound').textContent = 'Audio · ' + sound.label()
      },
      'quiet'
    )
  }
  function wallet() {
    return (
      '<div class="wallet"><span>' +
      escape(profile.name) +
      '</span><b>★ ' +
      C.stars(profile) +
      '/' +
      C.tour.length * 3 +
      '</b><b>◆ ' +
      fmt(profile.credits) +
      '</b></div>'
    )
  }
  function head(title, extra = '', backTitle = 'Back') {
    return '<header>' + backButton(backTitle) + '<h3>' + title + '</h3>' + extra + '</header>'
  }
  function select(id, play = true) {
    const button = by(id)
    if (!button || button.disabled || !menu.contains(button)) return
    if (selected?.id === id && selected === button) return
    selected?.classList.remove('picked')
    selected = button
    selected.classList.add('picked')
    if (play) sound.cue('move')
  }
  function selectables() {
    return [...menu.querySelectorAll('button:enabled')]
  }
  function tips() {
    let text = padUI
      ? 'Stick or D-pad   ·   A Select   ·   B Back'
      : 'Arrows to move   ·   Return to select   ·   Esc to go back'
    if (mode === 'title')
      text = padUI ? 'Move with the stick     /     A Select' : 'Arrow keys or mouse    /    Return to select'
    if (mode === 'name')
      text = padUI
        ? 'A Type   ·   X Delete   ·   + Save   ·   B Cancel'
        : 'Type a name and press Return    /    Esc to cancel'
    if (mode === 'map')
      text = padUI
        ? 'L / R Course   ·   A Select   ·   B Files'
        : '← → Course    /    Return to select    /    Esc for files'
    if (mode === 'hangar')
      text = padUI
        ? 'L / R Paint   ·   A Select   ·   B Back'
        : '← → Paint    /    Return to select    /    Esc to go back'
    if (mode === 'grid') text = 'A Join   ·   B Leave    /    Keyboard 2   H Join   J L Steer   Y Leave'
    if (mode === 'radio')
      text = padUI ? 'A Choose station    /    B Back' : 'Enter to choose a station    /    Esc to go back'
    if (resultDelay > 0) text = 'Debrief   ·   Controls ready in ' + resultDelay.toFixed(1) + 's'
    by('tip').textContent = text
  }
  function page(state, html = '', first = '', onBack = null, step = null) {
    if (state !== 'flight') sound.stop()
    confirmDelay = state === 'confirm' ? 0.36 : 0
    resultDelay = state === 'finish' ? resultsTime : 0
    menu.inert = resultDelay > 0
    if (state !== 'flight') by('countdown').hidden = true
    mode = canvas.dataset.state = state
    document.body.dataset.page = state
    document.body.classList.toggle('flying', state === 'flight')
    menu.hidden = by('tip').hidden = state === 'flight'
    hud.hidden = state !== 'flight'
    menu.querySelectorAll('.craft img').forEach((sheet) => sheet.remove())
    menu.innerHTML = html
    back = onBack
    change = step
    naming = state === 'name'
    selected = null
    by('toast').hidden = true
    keys.clear()
    pointer = null
    if (!menu.hidden) {
      select(by(first) && !by(first).disabled ? first : selectables()[0]?.id, false)
      tips()
    }
    const count = kind === 'race' && ['grid', 'flight', 'paused', 'finish'].includes(state) ? 4 : 1
    window.TeleOS?.setPlayerCount?.(count)
  }
  function prompt(title, message, label, confirm, cancel, danger = false) {
    page(
      'confirm',
      '<section class="dialog"><h2>' +
        title +
        '</h2><p>' +
        message +
        '</p><div class="stack">' +
        action('cancel', 'Cancel', cancel) +
        action('proceed', label, confirm, danger ? 'danger' : '') +
        '</div></section>',
      'cancel',
      cancel
    )
  }
  function radio(focus = sound.station()) {
    gameTime = 0
    const options = ['By world', ...sound.tracks, 'Original synth']
    const buttons = options
      .map((title, i) => {
        const station = i === options.length - 1 ? -2 : i - 1
        const checked = sound.station() === station
        const label = i === 0 ? 'Automatic' : station === -2 ? 'Classic' : C.worlds[station].name
        return btn(
          'station' + station,
          '<small>' + label + '</small><b>' + title + '</b>' + (checked ? '<i>✓</i>' : ''),
          () => {
            sound.choose(station)
            radio(station)
          },
          'station' + (checked ? ' tuned' : '')
        )
      })
      .join('')
    page(
      'radio',
      head('Flight radio') +
        '<section class="stations">' +
        buttons +
        '</section>' +
        '<div class="tools">' +
        soundButton() +
        '</div>',
      'station' + focus,
      () => title('radio')
    )
  }
  // Draw the two faces of the cover lettering at display resolution, independent
  // of the adaptive flight canvas. Keep the heading as text for screen readers.
  const wordmark = `<h1><span>COMET <strong>RUN</strong></span>
    <svg viewBox="0 0 654 232" aria-hidden="true" fill-rule="evenodd">
      <defs>
        <linearGradient id="pearl" x2="0" y2="1">
          <stop stop-color="#fff"/><stop offset=".62" stop-color="#fffafc"/><stop offset="1" stop-color="#d5dcff"/>
        </linearGradient>
        <linearGradient id="solar" x2="0" y2="1">
          <stop stop-color="#fff47d"/><stop offset=".43" stop-color="#ffdc37"/><stop offset="1" stop-color="#ffac12"/>
        </linearGradient>
        <path id="comet" d="M25 0H106L99 23H37L31 29V61H103L94 84H9L0 74V23Z
          M133 0H208L220 12V61L197 84H121L110 73V22Z M148 23L141 30V61H181L188 54V23Z
          M228 84V0H264L292 37L321 0H356V84H326V37L292 75L258 37V84Z
          M365 0H457L450 21H396V32H447L440 52H396V63H456L448 84H365Z
          M464 0H563L555 24H525V84H493V24H456Z"/>
        <path id="run" d="M100 94H202L215 107V140L199 155H183L217 184H172L135 150V184L100 191Z
          M135 117V135L177 131L181 127V117Z
          M224 94H259V159H293L301 151V94H336V160L311 184H238L224 170Z
          M345 184V94H381L429 143V94H463V184H429L379 134V178Z
          M12 132L91 120V132Z M9 153L91 141V153Z M472 120H554L472 132Z M472 141H549L472 153Z"/>
      </defs>
      <g transform="matrix(1 -.05 -.41 1 78 32)">
        <g fill="#1c0c33" stroke="#1c0c33" stroke-width="9" stroke-linejoin="round" transform="translate(9 9)">
          <use href="#comet"/><use href="#run"/>
        </g>
        <use href="#comet" fill="#7665ac" x="4" y="4"/>
        <use href="#run" fill="#bb4827" x="4" y="4"/>
        <use href="#comet" fill="url(#pearl)"/>
        <use href="#run" fill="url(#solar)"/>
      </g>
    </svg></h1>`
  function title(id = 'campaign') {
    run = null
    profile = null
    scene(0)
    page(
      'title',
      '<section id="front"><div class="eyebrow">STARFALL CIRCUIT</div>' +
        wordmark +
        '<div class="stack">' +
        action('campaign', 'Campaign', () => choose('tour'), '', C.tour.length + ' courses') +
        action('endless', 'Endless', () => choose('endless'), '', 'Survival') +
        action('daily', 'Daily Run', () => choose('daily'), '', 'Today’s route') +
        action(
          'start',
          'Quick Race',
          () => {
            kind = 'race'
            brief()
          },
          '',
          '1 – 4 pilots'
        ) +
        '</div><div class="tools">' +
        btn('help', 'Flight guide', () => guide(() => title('help')), 'quiet') +
        soundButton() +
        btn('radio', '♫ Radio', () => radio(), 'quiet') +
        '</div></section>',
      id
    )
  }
  function modeID() {
    return kind === 'tour' ? 'campaign' : kind === 'race' ? 'start' : kind
  }
  function choose(which) {
    kind = which
    filesPage()
  }
  function filesPage(manage = false, focus = 'file' + slot) {
    if (!library.available) {
      popup('Pilot files unavailable. Check Save Data and reopen the game.')
      return
    }
    profile = null
    run = null
    scene(kind === 'daily' ? 2 : kind === 'endless' ? 3 : 1)
    const cards = files
      .map((p, i) => {
        const name = p?.damaged ? 'Unreadable file' : p ? escape(p.name) : 'New pilot'
        const map = p && !p.damaged ? (p.live?.level ?? C.nextCourse(p)) : 0
        let detail = '<em>＋</em>'
        if (p?.damaged) detail = '<small>Manage this file</small>'
        else if (p) {
          const progress =
            kind === 'endless'
              ? 'Best ' + fmt(p.endless)
              : kind === 'daily'
                ? 'Today ' + fmt(p.daily?.day === C.day() ? p.daily.score : 0)
                : p.live
                  ? 'Resume ' + C.time(p.live.t)
                  : C.cleared(p) === C.tour.length
                    ? 'Cup complete'
                    : C.cleared(p) + ' / ' + C.tour.length + ' clear'
          detail = '<small>' + progress + ' <b>★ ' + C.stars(p) + '</b></small>'
        }
        return btn(
          'file' + i,
          '<div class="slotFace" ' +
            art(C.tour[map].world) +
            '><span>FILE ' +
            two(i + 1) +
            '</span><strong>' +
            name +
            '</strong>' +
            detail +
            '</div>',
          () => {
            if (manage || p?.damaged) manageFile(i)
            else if (!p) editName(i, false)
            else openFile(i)
          },
          'slot ' + (!p ? 'empty' : ''),
          manage && !p
        )
      })
      .join('')
    page(
      'files',
      head(modes[kind], '', 'Title') +
        '<section class="filepage"><div class="eyebrow">PILOT FILES</div><h2>' +
        (manage ? 'Manage files' : 'Choose your pilot') +
        '</h2><div class="cards">' +
        cards +
        '</div>' +
        btn(
          'manage',
          manage ? 'Done' : 'Manage files',
          () => filesPage(!manage, manage ? 'manage' : 'file' + files.findIndex(Boolean)),
          'quiet',
          !files.some(Boolean)
        ) +
        '</section>',
      focus,
      () => (manage ? filesPage() : title(modeID()))
    )
  }
  function openFile(i) {
    slot = i
    profile = files[i]
    store('comet.lastPilot', i)
    level = profile.live?.level ?? C.nextCourse(profile)
    if (kind === 'tour') map()
    else brief()
  }
  function manageFile(i) {
    const p = files[i]
    const cancel = () => filesPage(true, 'file' + i)
    const erase = () =>
      prompt(
        'Erase file ' + two(i + 1) + '?',
        (library.managed ? 'This removes the pilot from play and keeps a copy in Save History.' :
          'This permanently erases this pilot’s progress, upgrades and records.') +
          ' Use a mouse or keyboard in windowed mode.',
        'Erase this file',
        () => {
          if (padUI || window.TeleOS?.fullscreen || document.fullscreenElement) {
            popup('Use a mouse or keyboard in windowed mode.')
            return
          }
          persist(library.erase(i), () => filesPage())
        },
        () => manageFile(i),
        true
      )
    page(
      'manage',
      '<section class="dialog"><div class="eyebrow">FILE ' +
        two(i + 1) +
        '</div><h2>' +
        (p.damaged ? 'Unreadable file' : escape(p.name)) +
        '</h2><div class="stack">' +
        action('done', 'Back to files', cancel) +
        (p.damaged ? '' : action('rename', 'Rename pilot', () => editName(i, true))) +
        (p.damaged && library.managed ? '<p>Protected in Save Data</p>' :
          action('delete', 'Erase file…', erase, 'danger')) +
        '</div></section>',
      'done',
      cancel
    )
  }
  function editName(i, rename) {
    const cancel = () => (rename ? manageFile(i) : filesPage(false, 'file' + i))
    const input = () => by('pilot-name')
    const erase = () => {
      input().value = Array.from(input().value).slice(0, -1).join('')
    }
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
    function type(letter) {
      const field = input()
      if (field.value.length < 14) field.value += /\S$/.test(field.value) ? letter.toLowerCase() : letter
    }
    nameSubmit = () => {
      const name = input().value.trim()
      if (!name) {
        popup('Give your pilot a name')
        return
      }
      const updated = rename ? { ...files[i], name } : C.pilot(name)
      persist(library.write(i, updated), () => {
        files[i] = updated
        if (rename) filesPage(false, 'file' + i)
        else openFile(i)
      })
    }
    page(
      'name',
      head('File ' + two(i + 1)) +
        '<section class="keypad"><label class="eyebrow" for="pilot-name">Pilot name</label>' +
        '<input maxlength="14" id="pilot-name" spellcheck="false" autocomplete="off" placeholder="Enter your name">' +
        '<div class="keygrid">' +
        [...alphabet].map((x) => btn('letter' + x, x, () => type(x))).join('') +
        btn('space', 'Space', () => type(' '), 'triple') +
        btn('erase', '⌫ Delete', erase, 'triple') +
        btn('save-name', rename ? 'Save' : 'Create pilot ›', nameSubmit, 'triple accept') +
        '</div></section>',
      'letterA',
      cancel
    )
    input().value = rename ? files[i].name : ''
    if (!padUI) {
      input().focus()
      input().select()
    }
  }
  function guide(done) {
    const data = [
      [
        '#ffcf38',
        '◎',
        'Gold rings',
        'Fly through the center for a precision bonus. The little arrow by your ship helps you aim.'
      ],
      [
        '#ffdb6a',
        '◆',
        'Crystals',
        'Keep collecting to grow your multiplier up to ×4. A miss or a crash breaks the chain.'
      ],
      [
        '#ff7199',
        '▲',
        'Boost',
        'Tap A, Space or click to smash rocks and fences. Steer through the gaps for clean gates.'
      ],
      [
        '#59ffae',
        '✚',
        'Repair',
        'Restore one hull point. At full strength, or in Quick Race, earn bonus points.'
      ],
      [
        '#67f7ff',
        'ϟ',
        'Pulse',
        'Refill boost instantly and break nearby rocks. Use this to get through meteor belts.'
      ],
      [
        '#ce94ff',
        '∪',
        'Magnet',
        'Pull in crystals and power-ups for seven seconds. You still need to steer through rings.'
      ],
      ['#ff89ed', '★', 'Nova', 'Fly through obstacles and earn double points for four seconds.'],
      [
        '#9edbff',
        '◈',
        'Credits',
        'Fly solo to earn credits. Spend them in the Hangar. Quick Race and Daily Run use stock ships.'
      ]
    ]
    page(
      'guide',
      head('Flight guide') +
        '<section class="guide"><p>Steer with the stick, D-pad, arrows, A / D or pointer. Pause with + or Esc.</p>' +
        '<div>' +
        data
          .map(
            ([c, s, t, b]) =>
              '<article><i style="color:' +
              c +
              '">' +
              s +
              '</i><section><b>' +
              t +
              '</b><p>' +
              b +
              '</p></section></article>'
          )
          .join('') +
        '</div>' +
        action('done', 'Got it', done) +
        '</section>',
      'done',
      done
    )
  }
  function goals(stage, mask, p) {
    return (
      '<div class="goals">' +
      stage.goals
        .map(([stat, n], i) => {
          const done = !!(mask & (1 << i))
          return (
            '<div class="' +
            (done ? 'earned' : '') +
            '"><b>' +
            (done ? solid : blank) +
            '</b>' +
            C.labels[stat] +
            (i === 0 ? ' to clear' : '') +
            '<strong>' +
            (p ? fmt(p[stat]) + ' / ' : '') +
            fmt(n) +
            '</strong></div>'
          )
        })
        .join('') +
      '</div>'
    )
  }
  function map(focus = 'launch') {
    run = null
    const stage = C.tour[level],
      done = C.cleared(profile),
      locked = !C.unlocked(profile, level)
    const saved = profile.live?.level === level
    scene(stage.world)
    const browse = (dir) => {
      level = C.clamp(level + dir, 0, C.tour.length - 1)
      sound.cue('move')
      map()
    }
    const strip = C.tour
      .map((item, i) =>
        btn(
          'level' + i,
          '<div ' +
            art(item.world) +
            '><b>' +
            two(i + 1) +
            '</b><small>' +
            (!C.unlocked(profile, i) ? 'LOCK' : medal(profile.wins[i])) +
            '</small></div>',
          () => {
            level = i
            map('launch')
          },
          'tile ' + (i === level ? 'current ' : '') + (!C.unlocked(profile, i) ? 'locked' : '')
        )
      )
      .join('')
    function enter() {
      if (locked) return
      if (saved) start(profile.live)
      else if (profile.live) replaceFlight()
      else newFlight()
    }
    function replaceFlight() {
      prompt(
        'Start a new flight?',
        'This replaces your checkpoint in ' +
          C.tour[profile.live.level].name +
          '. Your upgrades and completed courses stay saved.',
        'Start over',
        newFlight,
        () => map(),
        true
      )
    }
    const goal = locked ? 'Clear ' + C.tour[level - 1].name + ' to unlock' : stage.description
    const best = profile.best[level]
    page(
      'map',
      head('Campaign', wallet(), 'Files') +
        '<section class="course"><section class="intro"><div class="eyebrow">COURSE ' +
        two(level + 1) +
        ' &nbsp; / &nbsp; ' +
        C.worlds[stage.world].name +
        '</div><h2>' +
        stage.name +
        '</h2><div class="meta">' +
        C.time(stage.seconds) +
        (best ? ' &nbsp; • &nbsp; Best ' + fmt(best) : '') +
        (done === C.tour.length ? ' &nbsp; • &nbsp; Cup complete' : '') +
        '</div><p>' +
        goal +
        '</p></section><section class="box">' +
        goals(stage, profile.wins[level]) +
        action(
          'launch',
          locked ? 'Locked' : saved ? 'Continue flight' : 'Start flight',
          enter,
          '',
          saved ? C.time(profile.live.t) + ' flown' : '▶',
          locked
        ) +
        '<div class="tools">' +
        btn('shop', 'Hangar', () => hangar(), 'quiet') +
        btn('guide', 'Guide', () => guide(() => map('guide')), 'quiet') +
        (saved ? btn('restart', 'Restart…', replaceFlight, 'quiet') : '') +
        '</div></section></section>' +
        '<nav class="strip">' +
        strip +
        '</nav>',
      locked ? 'level' + level : focus,
      () => filesPage(),
      browse
    )
  }
  function garageExit() {
    if (kind === 'tour') map('shop')
    else brief('shop')
  }
  function hangar(focus = 'part0', preview = profile.paint) {
    run = null
    scene(2)
    const stars = C.stars(profile),
      paint = C.paints[preview]
    const cycle = (d) => {
      sound.cue('move')
      hangar('equip', (preview + d + C.paints.length) % C.paints.length)
    }
    const upgrades = C.parts
      .map(({ id, name, copy, stat }, i) => {
        const n = profile.parts[id],
          price = C.prices[n]
        return btn(
          'part' + i,
          '<div><span>' +
            name +
            ' <em>' +
            ('◆'.repeat(n) + '◇'.repeat(3 - n)) +
            '</em></span><p>' +
            copy +
            '</p><small>' +
            stat(n) +
            (n < 3 ? ' → ' + stat(n + 1) : '') +
            '</small></div><b>' +
            (price ? '◆ ' + price : 'MAX') +
            '</b>',
          () => {
            if (n === 3) {
              popup('Fully upgraded')
              return
            }
            if (price > profile.credits) {
              popup('Earn ' + (price - profile.credits) + ' more credits by flying solo')
              return
            }
            prompt(
              name + ' · ' + (n + 1),
              'Spend ' +
                price +
                ' credits? ' +
                stat(n) +
                ' → ' +
                stat(n + 1) +
                '. Applies to your next new Campaign or Endless flight.',
              'Upgrade',
              () => {
                const credits = profile.credits
                if (C.buy(profile, id)) {
                  save(() => {
                    sound.cue('win')
                    hangar('part' + i)
                  }, () => {
                    profile.credits = credits
                    profile.parts[id] = n
                  })
                } else hangar('part' + i)
              },
              () => hangar('part' + i)
            )
          },
          'part' + (price > profile.credits ? ' expensive' : '')
        )
      })
      .join('')
    page(
      'hangar',
      head('Hangar', wallet()) +
        '<section class="garage"><section class="paint">' +
        '<div class="eyebrow">SHIP FINISH</div><h2>' +
        paint[0] +
        '</h2>' +
        '<div class="swatches">' +
        C.paints
          .map(([name, color], i) =>
            btn(
              'paint' + i,
              '<i role="img" aria-label="' + name + '" title="' + name + '" style="background:' + color + '"></i>',
              () => hangar('equip', i),
              i === preview ? 'on' : ''
            )
          )
          .join('') +
        '</div>' +
        action(
          'equip',
          paint[2] > stars
            ? 'Unlock at ' + paint[2] + ' stars'
            : profile.paint === preview
              ? 'Equipped'
              : 'Apply finish',
          () => {
            if (paint[2] > stars) {
              popup('Earn stars in Campaign')
              return
            }
            const previous = profile.paint
            profile.paint = preview
            save(() => hangar('equip', preview), () => { profile.paint = previous })
          }
        ) +
        '</section><section class="parts">' +
        upgrades +
        '<small>Upgrades apply to new Campaign and Endless flights.</small></section></section>',
      focus,
      garageExit,
      cycle
    )
    accents = preview
  }
  function raceKey() {
    return raceWorld === 0 && raceSeconds === 60 ? 'record' : 'comet.race.' + raceWorld + '.' + raceSeconds
  }
  function raceBest() {
    const key = raceKey()
    return raceRecords.get(key) ?? (Number(get(key)) || 0)
  }
  function brief(focus = 'launch') {
    run = null
    const race = kind === 'race',
      daily = kind === 'daily'
    scene(race ? raceWorld : daily ? C.day() % C.worlds.length : 3)
    const move = (d) => {
      if (!race) return
      if (selected?.id === 'duration') {
        raceSeconds = raceSeconds === 60 ? 150 : 60
        brief('duration')
      } else {
        raceWorld = (raceWorld + C.worlds.length + d) % C.worlds.length
        brief('track')
      }
    }
    const classic = race && raceWorld === 0 && raceSeconds === 60
    const best = race
      ? raceBest()
      : daily
        ? profile.daily?.day === C.day()
          ? profile.daily.score
          : 0
        : profile.endless
    const tag = race
      ? '1 – 4 PILOTS'
      : daily
        ? new Date().toLocaleDateString(undefined, { month: 'long', day: 'numeric' })
        : 'SOLO SURVIVAL'
    const copy = race
      ? classic
        ? 'The original minute. Catch rings and crystals, boost through rocks and beat the clock.'
        : C.worlds[raceWorld].night
          ? 'Night flight. Follow your beams and watch for red rocks in the mist. Everyone can collect the same prizes.'
          : 'Race for points with power-ups and streaks. No hull limit. Each pilot can collect the same prizes.'
      : daily
        ? 'Five worlds in 150 seconds. Every pilot gets the same course and a stock ship. A new route arrives each day.'
        : 'Stay airborne as the pace rises. Jump to another world every 40 seconds. Pause to bank your score and credits.'
    const body = race
      ? action('track', C.worlds[raceWorld].name, () => move(1), 'alt', '‹  World  ›') +
        action(
          'duration',
          raceSeconds + ' seconds',
          () => {
            raceSeconds = raceSeconds === 60 ? 150 : 60
            brief('duration')
          },
          'alt',
          '‹  Time  ›'
        )
      : '<h4>' +
        (daily ? 'Daily best' : 'Endless best') +
        '</h4><h2>' +
        fmt(best) +
        '</h2><p>' +
        (daily
          ? 'Stock ship &nbsp; • &nbsp; 5 hull'
          : 'Longest &nbsp; ' +
            C.time(profile.seconds) +
            ' &nbsp; • &nbsp; ' +
            (5 + profile.parts.hull) +
            ' hull') +
        '</p>'
    page(
      'brief',
      head(modes[kind], race ? '' : wallet(), race ? 'Title' : 'Files') +
        '<section class="course"><section class="intro"><div class="eyebrow">' +
        tag +
        '</div><h2>' +
        modes[kind] +
        '</h2>' +
        '<p>' +
        copy +
        '</p>' +
        (race
          ? '<div class="meta">Best ' + fmt(best) + ' &nbsp; • &nbsp; Extra pilots join with A</div>'
          : '') +
        '</section><section class="box stack">' +
        body +
        action('launch', race ? 'Fly now' : 'Start flight', () => newFlight(), '', race ? 'Drop-in' : '▶') +
        (race ? action('crew', 'Start together', () => lobby(), '', '2 – 4 pilots') : '') +
        '<div class="tools">' +
        (kind === 'endless' ? btn('shop', 'Hangar', () => hangar(), 'quiet') : '') +
        btn('guide', 'Flight guide', () => guide(() => brief('guide')), 'quiet') +
        '</div></section></section>',
      focus,
      () => (race ? title('start') : filesPage()),
      race ? move : null
    )
  }
  function lobby(roster) {
    view.warmRace()
    grid = roster?.slice() || [padUI ? 0 : null]
    page(
      'grid',
      head('Starting grid') +
        '<section class="lobby"><div class="eyebrow">' +
        C.worlds[raceWorld].name +
        ' &nbsp; / &nbsp; ' +
        raceSeconds +
        ' SECONDS</div>' +
        '<h2>Start together</h2><div id="grid" aria-live="polite"></div>' +
        action('takeoff', 'Start race', () => newFlight(grid.slice()), '', 'Player 1  ▶') +
        '</section>',
      'takeoff',
      () => brief('crew')
    )
    showGrid()
  }
  // Grid and finish portraits use the straight-ahead tile of the same
  // 5 × 5 bank sheets as the fleet. Never build a URL from arbitrary save text.
  function portrait(i, paint = 0) {
    const livery = [Number.isInteger(paint) && C.paints[paint] ? paint : 0, 7, 8, 9][i]
    return `<i class="craft" aria-hidden="true"><span data-livery="${livery}"></span></i>`
  }
  // A CSS URL would reload the sheet from the cartridge at the finish.
  // Use the decoded image that just crossed the stripe, including on a tie.
  function showPortraits() {
    for (const slot of menu.querySelectorAll('.craft span')) {
      const sheet = view.portrait(Number(slot.dataset.livery))
      if (sheet.complete && !sheet.naturalWidth) continue
      sheet.alt = ''
      sheet.draggable = false
      slot.append(sheet)
    }
  }
  function showGrid() {
    by('grid').innerHTML = view.colors
      .map((color, i) => {
        const pad = grid[i]
        const label =
          pad === null ? 'Keyboard / mouse' : pad === keyboardTwo ? 'J · L · H' : 'Controller ' + (pad + 1)
        const seat =
          i < grid.length
            ? '<b>P' +
              (i + 1) +
              '</b>' +
              portrait(i) +
              '<strong>' +
              label +
              '</strong><small>' +
              (i ? 'Ready' : 'Race leader') +
              '</small>'
            : '<b>P' + (i + 1) + '</b><em>+</em><strong>Press A</strong><small>Join on a pad</small>'
        return (
          '<article style="--pilot:' +
          color +
          '" class="' +
          (i < grid.length ? 'joined' : 'open') +
          '">' +
          seat +
          '</article>'
        )
      })
      .join('')
    showPortraits()
    const waiting = by('takeoff').disabled
    by('takeoff').disabled = grid.length < 2
    if (grid.length < 2 && selected?.id === 'takeoff') {
      by('takeoff').classList.remove('picked')
      selected = null
    } else if (grid.length >= 2 && (waiting || !selected)) select('takeoff', false)
  }
  function joinGrid(pad, leave = false) {
    const i = grid.indexOf(pad)
    if (leave && i > 0) grid.splice(i, 1)
    else if (!leave && i === -1 && grid.length < 4) grid.push(pad)
    else return
    sound.cue(leave ? 'move' : 'select')
    showGrid()
  }
  function newFlight(roster) {
    const r = C.create(kind, profile, {
      level,
      world: raceWorld,
      seconds: raceSeconds,
      pad: roster ? roster[0] : kind === 'race' && !padUI ? null : 0
    })
    if (roster) for (const pad of roster.slice(1)) C.join(r, pad)
    start(r)
  }
  function scores() {
    by('scores').innerHTML = run.pilots
      .map((p, i) => '<div class="score" style="color:' + view.colors[i] + '"><b></b><i></i></div>')
      .join('')
  }
  function start(r) {
    run = r
    scene(r.world)
    previous = 0
    gameTime = r.t
    view.reset(r)
    if (kind === 'race') view.warmRace()
    launchDelay = r.pilots.length > 1 ? 2.4 : 0
    lastCount = ''
    page('flight')
    if (r.kind === 'tour') {
      r.pilots[0].pad = 0
      checkpoint()
    }
    intro = r.t + 3
    notice = r.t ? 'Flight resumed' : kind === 'tour' ? C.tour[level].name : C.worlds[r.world].name
    scores()
    updateHUD()
    sound.cue('select')
  }
  function notify(type, p, value) {
    view.event(type, p, value, run)
    sound.cue(type, p)
    if (type === 'sector') {
      scene(run.world)
      notice = 'Sector ' + (run.sector + 1) + '   /   ' + C.worlds[world].name
      intro = run.t + 2.8
    }
  }
  function setText(el, t) {
    if (el.textContent !== t) el.textContent = t
  }
  function updateHUD() {
    const r = run,
      p = r.pilots[0]
    const remaining = Math.ceil(r.seconds - r.t)
    setText(by('timer'), r.seconds ? (r.seconds <= 60 ? two(remaining) : C.time(remaining)) : C.time(r.t))
    by('timer').classList.toggle('hurry', !!r.seconds && remaining <= 10)
    const bars = by('scores').children
    for (const s of r.pilots) {
      const box = bars[s.i]
      setText(
        box.firstChild,
        (kind === 'race' ? 'P' + (s.i + 1) + '  ' : '') + String(s.score).padStart(4, '0')
      )
      box.lastChild.style.transform = 'scaleX(' + C.clamp(1 - s.reload / r.cooldown, 0, 1) + ')'
    }
    const cycle = C.sectorLength(r)
    const progress = r.seconds ? r.t / r.seconds : (r.t % cycle) / cycle
    by('progress').firstChild.style.transform = 'scaleX(' + progress + ')'
    const solo = kind !== 'race'
    const ghost = C.ghost(r, profile)
    const split = by('split')
    split.hidden = !ghost
    if (ghost) {
      setText(split, 'vs best   ' + (ghost.delta > 0 ? '+' : '') + fmt(ghost.delta))
      split.classList.toggle('behind', ghost.delta < 0)
    }
    let info = ''
    if (solo) {
      const hp = '♥'.repeat(Math.max(0, p.hp)) + '♡'.repeat(Math.max(0, r.maxHP - p.hp))
      let task = 'Sector ' + (r.sector + 1)
      if (kind === 'tour') {
        const [stat, n] = C.tour[level].goals[0]
        task = p[stat] >= n ? '✓ Finish the course' : C.labels[stat] + '  ' + fmt(p[stat]) + ' / ' + fmt(n)
      }
      info = '<b>' + hp + '</b>' + task
    }
    const obj = by('objective')
    obj.hidden = !solo
    if (obj.innerHTML !== info) obj.innerHTML = info
    const buffs = []
    if (!r.classic && r.pilots.length === 1) buffs.push(p.streak + ' chain   ×' + C.factor(p))
    if (p.magnet > 0) buffs.push('Magnet ' + Math.ceil(p.magnet))
    if (p.star > 0) buffs.push('Nova ' + Math.ceil(p.star))
    if (r.pilots.length === 1) buffs.push(p.reload <= 0 ? 'Boost ready' : 'Boost ' + p.reload.toFixed(1))
    setText(by('buff'), buffs.join('   ·   '))
    by('buff').hidden = !buffs.length
    by('join').hidden = solo || r.pilots.length >= 4 || r.t > 7
    const call = by('call')
    const radio = sound.title(r.world)
    const coming = launchDelay > 0
    const ending = !!r.seconds && remaining <= 3
    const showGo = !coming && r.pilots.length > 1 && r.t < 0.52 && lastCount !== ''
    call.hidden = coming || ending || showGo || r.t >= intro
    setText(call, notice + (radio ? '\n♫ ' + radio : ''))
    const count = by('countdown')
    const label = coming ? 'Launch' : ending ? 'Finish' : ''
    const number = coming ? Math.ceil(launchDelay / 0.8) : ending ? remaining : showGo ? 'GO' : ''
    const next = String(number)
    count.hidden = !next
    if (next !== lastCount) {
      lastCount = next
      count.innerHTML = '<small>' + label + '</small><strong>' + next + '</strong>'
      if (next) sound.cue(next === 'GO' ? 'go' : 'count')
    }
  }
  function toggle() {
    if (waiting) return
    if (mode === 'flight') {
      checkpoint()
      const r = run
      const label = kind === 'tour' ? C.tour[level].name : modes[kind]
      const resume = () => {
        previous = 0
        page('flight')
        updateHUD()
      }
      const leave = () => {
        if (kind === 'tour') {
          checkpoint(() => map())
        } else if (kind === 'endless') finish()
        else title(modeID())
      }
      page(
        'paused',
        '<section class="dialog"><div class="eyebrow">' +
          label +
          ' &nbsp; / &nbsp; ' +
          C.time(run.t) +
          '</div><h2>Paused</h2>' +
          (kind === 'tour'
            ? goals(C.tour[level], profile.wins[level], r.pilots[0])
            : '<p>Boost through rocks. Catch rings and crystals for points.</p>') +
          '<div class="stack">' +
          action('again', 'Resume', resume) +
          action(
            'exit',
            kind === 'tour' ? 'Save & leave' : kind === 'endless' ? 'Bank & end run' : 'Title screen',
            leave
          ) +
          '<div class="tools">' +
          soundButton() +
          (kind === 'tour'
            ? btn(
                'ghost',
                'Best ghost · ' + (profile.showGhost ? 'On' : 'Off'),
                () => {
                  profile.showGhost = !profile.showGhost
                  save(() => {
                    by('ghost').textContent = 'Best ghost · ' + (profile.showGhost ? 'On' : 'Off')
                  }, () => { profile.showGhost = !profile.showGhost })
                },
                'quiet'
              )
            : '') +
          '</div></div></section>',
        'again',
        resume
      )
    } else if (mode === 'paused') back()
  }
  function podium(title, leaders, paint, caption) {
    const ships = leaders
      .map((i) => {
        const tag = leaders.length > 1 ? `<figcaption>P${i + 1}</figcaption>` : ''
        return `<figure style="--pilot:${view.colors[i]}">${portrait(i, paint)}${tag}</figure>`
      })
      .join('')
    return `<section class="podium"><h2>${title}</h2><div class="leaders">${ships}</div>${caption}</section>`
  }
  function finish() {
    const r = run,
      p = r.pilots[0],
      race = kind === 'race',
      tour = kind === 'tour'
    const award = C.finish(r, profile)
    let titleText = 'Finish',
      details = '',
      msg = '',
      actions = '',
      first = 'again',
      result = '',
      leaders = [0]
    const roster = race ? r.pilots.map((p) => p.pad) : []
    const again = () => {
      // Give missing guests a chance to reconnect instead of launching
      // a rematch with an uncontrollable ship.
      if (race && roster.some((pad, i) => i > 0 && pad >= 0 && !prior.has(pad))) lobby(roster)
      else newFlight(race ? roster : undefined)
    }
    const exit = () => (tour ? map() : title(modeID()))
    if (race) {
      const high = Math.max(...r.pilots.map((x) => x.score))
      if (high > raceBest()) {
        raceRecords.set(raceKey(), high)
        store(raceKey(), high)
        msg = 'New record'
      } else msg = 'Best ' + fmt(raceBest())
      const places = [...r.pilots].sort((a, b) => b.score - a.score)
      leaders = places.filter((s) => s.score === high).map((s) => s.i)
      if (places.length > 1) {
        titleText = leaders.length > 1 ? 'Tie for first' : 'P' + (leaders[0] + 1) + ' wins!'
        msg = 'Finish &nbsp; / &nbsp; ' + msg
      }
      result = places
        .map((s) => {
          const rank = s.score === high ? ' class="first"' : ''
          return `<div${rank} style="--pilot:${view.colors[s.i]}"><b>P${s.i + 1}</b> · <span>${s.score} points</span></div>`
        })
        .join('')
    } else {
      save()
      msg =
        (award.newBest ? 'New best' : 'Score') +
        '  ' +
        fmt(p.score) +
        '    /    +' +
        award.credits +
        ' credits'
      if (tour) {
        const complete =
          award.won &&
          C.cleared(profile) === C.tour.length &&
          (level === C.tour.length - 1 || !(award.before & 1))
        titleText = award.won
          ? complete
            ? 'Cup complete!'
            : 'Course clear!'
          : p.hp === 0
            ? 'Hull lost'
            : 'Goal missed'
        result = complete
          ? 'All ' + C.tour.length + ' courses cleared.   ★ ' + C.stars(profile) + ' / ' + 3 * C.tour.length
          : !award.won
            ? 'Meet the first target and finish with hull remaining.'
            : medal(award.mask) + '   ' + C.tour[level].name
        details = goals(C.tour[level], award.mask, p)
        if (award.paints.length) details += '<small>New finish  ·  ' + award.paints.join(' + ') + '</small>'
        if (award.won && !complete) {
          actions += action(
            'next',
            'Next course',
            () => {
              level = level === C.tour.length - 1 ? C.nextCourse(profile) : level + 1
              map()
            },
            '',
            '▶'
          )
          first = 'next'
        }
      } else {
        titleText = kind === 'daily' ? (p.hp ? 'Daily complete' : 'Hull lost') : 'Run banked'
        result = C.time(r.t) + ' flown   ·   ' + (r.sector + 1) + ' sectors  ·  ' + p.chain + ' best chain'
        details =
          '<p>' +
          p.rings +
          ' rings &nbsp; · &nbsp; ' +
          p.gems +
          ' crystals &nbsp; · &nbsp; ' +
          p.smashes +
          ' smashed</p>'
      }
    }
    actions += action('again', tour ? 'Retry' : 'Fly again', again)
    if (race) actions += action('crew', 'Starting grid', () => lobby(roster))
    if (tour) actions += action('shop', 'Hangar', () => hangar())
    actions += action('exit', tour ? 'Course map' : 'Title screen', exit)
    const summary = '<div id="results">' + result + '</div>'
    const caption = race ? '<strong>' + r.pilots[leaders[0]].score + ' points</strong>' : summary
    page(
      'finish',
      '<section class="results">' +
        podium(titleText, leaders, r.paint, caption) +
        '<section class="dialog"><div class="eyebrow">' +
        msg +
        '</div>' +
        (race ? summary : '') +
        details +
        '<div id="hold"><i></i></div><div class="stack">' +
        actions +
        '</div></section></section>',
      first,
      exit
    )
    showPortraits()
    sound.cue((tour && !award.won) || !p.hp ? 'lost' : 'win')
  }

  // Spatial focus follows the actual geometry, including the on-screen keyboard.
  function move(dx, dy) {
    if (!selected) return
    const id = selected.id
    if (mode === 'hangar') {
      if (dx) {
        change(dx)
        return
      }
      if (id === 'equip' || id.startsWith('paint')) {
        select('part0')
        return
      }
      if ((id === 'part0' && dy < 0) || (id === 'part3' && dy > 0)) {
        select('equip')
        return
      }
    }
    if (mode === 'map') {
      if (dx && (id === 'launch' || id.startsWith('level'))) {
        change(dx)
        return
      }
      if (id.startsWith('level') && dy < 0) {
        select(by('launch').disabled ? 'shop' : 'launch')
        return
      }
      if (id === 'launch' && dy > 0) {
        select('shop')
        return
      }
      if (['guide', 'shop', 'restart'].includes(id) && dy) {
        select(dy < 0 && !by('launch').disabled ? 'launch' : 'level' + level)
        return
      }
    }
    if (mode === 'brief' && dx && change && ['duration', 'track', 'launch'].includes(id)) {
      change(dx)
      return
    }
    const rect = (el) => {
      const b = el.getBoundingClientRect()
      return [b.left + b.width * 0.5, b.top + b.height * 0.5]
    }
    const [x, y] = rect(selected)
    let best = Infinity,
      target = null
    for (const b of selectables()) {
      if (b === selected) continue
      const [bx, by] = rect(b)
      const forward = (bx - x) * dx + (by - y) * dy,
        cross = Math.abs((bx - x) * dy + (by - y) * dx)
      if (forward < 4 || (cross > forward * 2 && dx)) continue
      const cost = forward + cross * 1.65
      if (cost < best) {
        best = cost
        target = b
      }
    }
    if (target) select(target.id)
  }
  function trigger(id) {
    if (waiting) return
    if (!id || resultDelay || (confirmDelay && id !== 'cancel') || !by(id) || by(id).disabled) return
    sound.unlock()
    sound.cue('select')
    commands.get(id)?.()
  }
  function pilotBoost(pad = null) {
    if (launchDelay > 0) return
    if (pad === null) C.boost(run, run.pilots[0], notify)
    else {
      const p = run.pilots.find((s) => s.pad === pad)
      if (p) C.boost(run, p, notify)
      else if (kind === 'race') {
        if (run.pilots.length === 4) return
        C.join(run, pad)
        scores()
        sound.cue('select')
      }
    }
  }
  menu.addEventListener('click', (e) => {
    const button = e.target.closest('button')
    if (button) {
      padUI = false
      trigger(button.id)
    }
  })
  menu.addEventListener('pointermove', (e) => {
    if (resultDelay) return
    const button = e.target.closest('button')
    if (button) {
      if (padUI) {
        padUI = false
        tips()
      }
      select(button.id)
    }
  })
  by('pause').onclick = toggle
  canvas.onpointermove = (e) => {
    if (mode === 'flight') pointer = C.clamp((e.clientX / innerWidth - 0.5) / 0.417, -1, 1)
  }
  canvas.onpointerdown = (e) => {
    if (mode === 'flight') {
      sound.unlock()
      canvas.onpointermove(e)
      pilotBoost()
    }
  }
  addEventListener('keydown', (e) => {
    if (e.metaKey || e.altKey || e.ctrlKey || e.isComposing) return
    if (resultDelay || waiting) {
      e.preventDefault()
      return
    }
    sound.unlock()
    if (padUI) {
      padUI = false
      tips()
    }
    const k = e.code
    if (
      kind === 'race' &&
      (mode === 'grid' || mode === 'flight') &&
      ['KeyH', 'KeyJ', 'KeyL', 'KeyY'].includes(k)
    ) {
      e.preventDefault()
      if (e.repeat) return
      if (mode === 'grid') {
        if (k === 'KeyH' || k === 'KeyY') joinGrid(keyboardTwo, k === 'KeyY')
      } else if (k === 'KeyH') pilotBoost(keyboardTwo)
      else keys.add(k)
      return
    }
    if (naming && k !== 'Escape') {
      if (k === 'Enter' || k === 'NumpadEnter') {
        e.preventDefault()
        if (!e.repeat) nameSubmit()
      } else if (e.target !== by('pilot-name') && (e.key.length === 1 || k === 'Backspace')) {
        e.preventDefault()
        if (k === 'Backspace') commands.get('erase')()
        else if (by('pilot-name').value.length < 14) by('pilot-name').value += e.key
      }
      return
    }
    const dirs = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }
    if (
      !dirs[k] &&
      ![
        'KeyA',
        'KeyD',
        'KeyW',
        'KeyS',
        'Space',
        'Enter',
        'NumpadEnter',
        'Tab',
        'Escape',
        'BracketLeft',
        'BracketRight'
      ].includes(k)
    )
      return
    e.preventDefault()
    if (e.repeat && !dirs[k]) return
    if (k === 'Escape') {
      if (mode === 'flight') toggle()
      else back?.()
    } else if (mode === 'flight') {
      if (['Space', 'Enter', 'NumpadEnter'].includes(k)) pilotBoost()
      else {
        keys.add(k)
        pointer = null
      }
    } else if (['Space', 'Enter', 'NumpadEnter'].includes(k)) trigger(selected?.id)
    else if (k === 'Tab') {
      const list = selectables()
      if (list.length)
        select(list[(list.indexOf(selected) + (e.shiftKey ? -1 : 1) + list.length) % list.length].id)
    } else if (k === 'BracketLeft' || k === 'BracketRight') change?.(k === 'BracketLeft' ? -1 : 1)
    else if (dirs[k]) move(...dirs[k])
    else move(...{ KeyA: [-1, 0], KeyD: [1, 0], KeyW: [0, -1], KeyS: [0, 1] }[k])
  })
  addEventListener('keyup', (e) => keys.delete(e.code))
  function release() {
    keys.clear()
    prior.clear()
    pointer = null
    previous = 0
    keysSuppressed = true
  }
  addEventListener('blur', () => {
    release()
    sound.sleep()
    if (!window.TeleOS && mode === 'flight') toggle()
  })
  addEventListener('focus', () => {
    if (!window.TeleOS?.suspended) sound.wake()
  })
  addEventListener('teleos:suspend', () => {
    if (!library.managed) checkpoint()
    release()
    sound.sleep()
  })
  addEventListener('teleos:resume', () => {
    persist(library.resume())
    release()
    sound.wake()
  })
  function leaveSession() {
    if (!library.managed) checkpoint()
    sound.sleep()
  }
  addEventListener('teleos:close', leaveSession)
  addEventListener('pagehide', leaveSession)
  addEventListener('pageshow', (e) => {
    if (e.persisted) sound.wake()
  })
  addEventListener('gamepaddisconnected', (e) => {
    prior.delete(e.gamepad.index)
    if (mode === 'grid') joinGrid(e.gamepad.index, true)
  })

  function readPads(t) {
    let pads = []
    try {
      pads = window.TeleOS?.pollGamepads?.() ?? navigator.getGamepads?.() ?? []
    } catch {}
    const initial = mode
    for (const index of prior.keys())
      if (!pads[index] || pads[index].connected === false) {
        prior.delete(index)
      }
    if (mode === 'grid')
      for (const index of grid.slice(1))
        if (index >= 0 && (!pads[index] || pads[index].connected === false)) joinGrid(index, true)
    for (const p of pads) {
      if (!p || p.connected === false || p.index > 3 || (p.index > 0 && kind !== 'race')) continue
      const swapped = p.switchLayout ?? /nintendo|pro controller|switch/i.test(p.id)
      const pressed = (i) => p.buttons[i]?.pressed
      const x = pressed(14) ? -1 : pressed(15) ? 1 : p.axes[0] || 0,
        y = pressed(12) ? -1 : pressed(13) ? 1 : p.axes[1] || 0
      const prev = prior.get(p.index) || { bits: [], dir: 0, next: 0 }
      const dir =
        Math.max(Math.abs(x), Math.abs(y)) < (prev.dir ? 0.31 : 0.46)
          ? 0
          : Math.abs(x) > Math.abs(y)
            ? x < 0
              ? 1
              : 2
            : y < 0
              ? 3
              : 4
      const bits = [swapped ? 1 : 0, swapped ? 0 : 1, 9, swapped ? 3 : 2, 4, 5].map(pressed)
      const fire = bits.findIndex((b, i) => b && !prev.bits[i])
      const redirect = dir && (dir !== prev.dir || (t > prev.next && t - previous < 180))
      prior.set(p.index, {
        bits,
        dir,
        next: resultDelay ? Infinity : redirect ? t + (dir === prev.dir ? 115 : 330) : prev.next
      })
      if (waiting || keysSuppressed || resultDelay || mode !== initial) continue
      if (fire < 0 && !redirect) continue
      if (mode === 'grid' && p.index !== grid[0]) {
        if (fire === 0 || fire === 1) joinGrid(p.index, fire === 1)
        continue
      }
      if (p.index > 0 && mode !== 'flight') continue
      if (
        p.index === 0 &&
        run?.kind === 'race' &&
        run.pilots[0].pad === null &&
        mode !== 'flight' &&
        mode !== 'grid'
      )
        continue
      if (!padUI) {
        padUI = true
        tips()
      }
      if (fire >= 0) sound.unlock()
      if (fire === 2) {
        if (naming) nameSubmit()
        else if (mode === 'flight' || mode === 'paused') toggle()
      } else if (fire === 0) {
        if (mode === 'flight') pilotBoost(p.index)
        else trigger(selected?.id)
      } else if (fire === 1 && mode !== 'flight') back?.()
      else if (fire === 3 && naming) commands.get('erase')()
      else if (fire === 4 || fire === 5) change?.(fire === 4 ? -1 : 1)
      else if (redirect && mode !== 'flight') move(...[null, [-1, 0], [1, 0], [0, -1], [0, 1]][dir])
    }
    keysSuppressed = false
    return pads
  }
  function steer(p, pads) {
    if (p.pad === keyboardTwo) return Number(keys.has('KeyL')) - Number(keys.has('KeyJ'))
    const pad = p.pad === null ? null : pads[p.pad]
    let axis = pad ? (pad.buttons[14]?.pressed ? -1 : pad.buttons[15]?.pressed ? 1 : pad.axes[0] || 0) : 0
    axis = C.steering(axis)
    if (p.i === 0) {
      const left = keys.has('KeyA') || keys.has('ArrowLeft'),
        right = keys.has('KeyD') || keys.has('ArrowRight')
      if (left || right) axis = +right - +left
      if (axis) pointer = null
      if (pointer !== null) axis = C.clamp((pointer - p.lane) * 9, -1, 1)
    }
    return axis
  }
  let painted = ''
  addEventListener('resize', () => {
    painted = ''
  })
  function frame(t) {
    const pads = readPads(t)
    if (waiting) {
      previous = 0
      requestAnimationFrame(frame)
      return
    }
    const dt = previous ? C.clamp((t - previous) / 1000, 0, 0.075) : 0
    previous = t
    confirmDelay = Math.max(0, confirmDelay - dt)
    if (resultDelay) {
      resultDelay = Math.max(0, resultDelay - dt)
      by('hold').firstChild.style.transform = 'scaleX(' + (1 - resultDelay / resultsTime) + ')'
      if (!resultDelay) menu.inert = false
      tips()
    }
    if (['title', 'flight', 'hangar', 'radio'].includes(mode)) gameTime += dt
    if (mode === 'radio') sound.score({ kind: 'radio', t: gameTime, world: 0 })
    if (mode === 'flight') {
      if (launchDelay > 0) launchDelay = Math.max(0, launchDelay - dt)
      else
        C.tick(
          run,
          dt,
          run.pilots.map((p) => steer(p, pads)),
          notify
        )
      if (run.finished) finish()
      else {
        if (run.kind === 'tour' && run.t - snapshot >= 10) checkpoint()
        if (!launchDelay) sound.score(run)
        updateHUD()
      }
    }
    if (painted !== mode || ['title', 'hangar', 'flight'].includes(mode)) {
      view.draw(
        run,
        mode,
        gameTime,
        mode === 'flight' ? dt : 0,
        mode === 'hangar' ? accents : 0,
        C.ghost(run, profile)
      )
      painted = mode
    }
    requestAnimationFrame(frame)
  }
  persist(library.load(finalPilot))
  title()
  requestAnimationFrame(frame)
})()
