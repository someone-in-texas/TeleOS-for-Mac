'use strict'

const $ = (selector) => document.querySelector(selector)
const dials = [...document.querySelectorAll('.satellite')]
const directions = ['right', 'down', 'left', 'up']
const dialog = $('dialog')
let spins, turns, selected, won, held

function choose(i) {
  selected = i
  dials.forEach((dial, index) => dial.classList.toggle('chosen', i === index && !won))
}

function draw() {
  let lit = 0
  while (lit < 3 && spins[lit] % 4 === 0) lit++
  won = lit === 3
  $('main').classList.toggle('won', won)
  $('main').classList.toggle('in-progress', turns > 0 && !won)
  $('#turns').textContent = turns + (turns === 1 ? ' turn' : ' turns')
  $('#beam').style.setProperty('--reach', (lit + 1) / 4)
  dials.forEach((dial, index) => {
    dial.disabled = won
    dial.classList.toggle('lit', index < lit)
    dial.style.setProperty('--angle', spins[index] * 90 + 'deg')
    const label = 'Satellite ' + (index + 1) + ' points ' + directions[spins[index] % 4]
    dial.setAttribute('aria-label', label + (index < lit ? ', connected' : ', rotate clockwise'))
  })
  $('#goal').textContent = won ? 'Signal received. The moon is glowing!' : 'Point all three arrows toward the moon.'
  $('#guide').hidden = $('#pause').hidden = won
  $('#again').hidden = !won
  choose(selected)
  if (won) $('#again').focus()
}

function start() {
  dialog.close()
  spins = [3, 2, 1]
  turns = selected = 0
  draw()
  dials[0].focus()
}
function turn(i) {
  if (won || dialog.open) return
  choose(i)
  turns++
  spins[i]++
  draw()
  if (!won) dials[i].focus()
}
function pause() {
  if (won) return
  if (dialog.open) {
    dialog.close()
    dials[selected].focus()
  } else {
    dialog.showModal()
    $('#resume').focus()
  }
}

dials.forEach((dial, index) => {
  dial.onfocus = () => choose(index)
  dial.onclick = () => turn(index)
})
$('#pause').onclick = $('#resume').onclick = pause
$('#restart').onclick = $('#again').onclick = start
dialog.oncancel = (event) => { event.preventDefault(); pause() }

function act(key) {
  if (key === 'pause') return pause()
  if (key === 'turn') {
    const fallback = dialog.open ? $('#resume') : won ? $('#again') : dials[selected]
    const button = document.activeElement.matches('button') ? document.activeElement : fallback
    button.click()
    return
  }
  if (dialog.open) {
    const resume = $('#resume')
    return (document.activeElement === resume ? $('#restart') : resume).focus()
  }
  if (!won) dials[(selected + (key === 'right' ? 1 : 2)) % 3].focus()
}

addEventListener('keydown', (event) => {
  if (event.metaKey || event.ctrlKey || event.altKey || window.TeleOS?.suspended) return
  const key = {
    ArrowRight: 'right', ArrowDown: 'right', ArrowLeft: 'left', ArrowUp: 'left',
    Space: 'turn', Enter: 'turn', Escape: 'pause'
  }[event.code]
  if (key) {
    event.preventDefault()
    if (!event.repeat) act(key)
  }
})
function poll() {
  const pad = (window.TeleOS?.pollGamepads?.() ?? navigator.getGamepads?.() ?? [])[0]
  const down = (n) => pad.buttons[n]?.pressed
  let key = null
  if (!pad || window.TeleOS?.suspended) {
    held = undefined
  } else {
    if (down(9)) key = 'pause'
    else if (down(pad.switchLayout ? 1 : 0)) key = 'turn'
    else if (down(14) || down(12) || pad.axes[0] < -.55) key = 'left'
    else if (down(15) || down(13) || pad.axes[0] > .55) key = 'right'
    if (key && held === null) act(key)
    held = key
  }
  requestAnimationFrame(poll)
}
addEventListener('teleos:suspend', () => { held = undefined })
start()
requestAnimationFrame(poll)
