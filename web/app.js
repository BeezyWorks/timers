import { api } from './api.js'
import { draw, h } from './dom.js'
import { apply, isOver, isPaused, left } from './ops.js'

const MINUTE = 60_000
const MINUTES = [1, 2, 3, 5, 10, 15, 20, 30, 45]
const newID = () => crypto.randomUUID().toUpperCase()
const $ = (id) => document.getElementById(id)

// What the page knows

let me = null
let signedOut = false
/** The server's last answer, and the changes it hasn't heard yet. */
let snapshot = { now: 0, seq: -1, timers: [] }
let waiting = []
let sending = false
let offline = false
/** The server's clock minus this one's. Every time below is the server's. */
let skew = 0
let settings = { sharedByDefault: false, askFirst: false, presets: [['Rice', 18], ['Cookies', 12], ['Steak', 8]].map(([label, m]) => ({ id: newID(), label, total: m * MINUTE })) }
/** What the dialog shows: { kind: 'new' | 'timer' | 'household' | 'presets', … } */
let sheet = null
/** A question on top of everything: { title, text, choices: [[label, action, isRed]] } */
let question = null
let invite = null
/** What scripts can use: { keys, hooks, secret }. Read when its dialog opens. */
let scripts = null

const now = () => Date.now() + skew
const timers = () => waiting.reduce((list, op) => apply(list, op, me.user.id), snapshot.timers)
  .sort((a, b) => (a.endsAt ?? Infinity) - (b.endsAt ?? Infinity) || a.id.localeCompare(b.id))
const others = () => me.household.members.filter((m) => m.id !== me.user.id)
const nameOf = (id) => me.household.members.find((m) => m.id === id)?.name ?? 'Someone'
const list = (words) => new Intl.ListFormat('en').format(words)
/** Everyone else it is still set to ring for. */
const company = (t) => t.people.filter((p) => !p.dismissed && p.id !== me.user.id)
const namesOf = (people) => list(people.map((p) => nameOf(p.id)))

// Words for times

const digits = (s) => {
  const [hours, m, sec] = [Math.floor(s / 3600), Math.floor(s / 60) % 60, String(s % 60).padStart(2, '0')]
  return hours ? `${hours}:${String(m).padStart(2, '0')}:${sec}` : `${m}:${sec}`
}
const clock = (t) => (isOver(t, now()) ? `−${digits(Math.floor((now() - t.endsAt) / 1000))}` : digits(Math.ceil(left(t, now()) / 1000)))
const words = (ms) => {
  const s = Math.round(ms / 1000)
  return [[Math.floor(s / 3600), 'hr'], [Math.floor(s / 60) % 60, 'min'], [s % 60, 'sec']].filter(([n]) => n).map(([n, unit]) => `${n} ${unit}`).join(' ')
}
const title = (t) => t.label || words(t.total)
const timeOfDay = (ms) => new Date(ms - skew).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })

// Talking to the server

function change(op) {
  waiting.push(op)
  render()
  send()
}

async function send() {
  if (sending) return
  sending = true
  while (waiting.length) {
    try {
      const sent = Date.now()
      take(await api.act(waiting[0]), sent)
      waiting.shift()
    } catch (e) {
      // No signal: keep it and try again at the next poll.
      if (failed(e) || e.status === 0 || e.status >= 500) break
      waiting.shift()
      tell(e.message)
    }
    render()
  }
  sending = false
}

function take(answer, sent) {
  offline = false
  if (answer.seq < snapshot.seq) return
  snapshot = answer
  // The server read its clock somewhere between asking and hearing back. Correct ours only if it falls outside that,
  // or every answer would make the rings jump.
  const [least, most] = [answer.now - Date.now(), answer.now - sent]
  if (skew < least || skew > most) skew = (least + most) / 2
}

/** True if there is nobody signed in any more. */
function failed(e) {
  if (e.status === 401) {
    signedOut = true
    me = sheet = null
    waiting = []
    snapshot = { now: 0, seq: -1, timers: [] }
  } else if (e.status === 0 || e.status >= 500) offline = true
  render()
  return e.status === 401
}

async function load() {
  if (signedOut || document.hidden) return
  try {
    if (!me) {
      const [who, saved] = await Promise.all([api.me(), api.settings()])
      me = who
      settings = saved ?? settings
    }
    if (waiting.length) return send()
    const sent = Date.now()
    const answer = await api.timers()
    if (!waiting.length) take(answer, sent)
    render()
  } catch (e) {
    failed(e)
  }
}

/** Runs something from a dialog and says so if it fails. */
async function attempt(work) {
  try {
    await work()
  } catch (e) {
    if (!failed(e)) tell(e.message)
  }
  render()
}

function saveSettings(next) {
  settings = next
  render()
  attempt(() => api.saveSettings(next))
}

let quiet
function tell(message) {
  $('news').textContent = message
  clearTimeout(quiet)
  quiet = setTimeout(() => { $('news').textContent = '' }, 6000)
}

// What a person can do

function start({ label = '', total, shared = settings.sharedByDefault, people = [] }) {
  if (total < 1000) return
  change({ op: 'start', id: newID(), at: now(), label, total, endsAt: now() + total, shared, people })
}
const pause = (t) => change(isPaused(t)
  ? { op: 'time', id: t.id, at: now(), total: t.total, endsAt: now() + t.left }
  : { op: 'time', id: t.id, at: now(), total: t.total, left: Math.max(1, Math.round(left(t, now()))) })
/** On a ringing timer it starts again with just that much. */
function add(t, minutes) {
  const more = Math.max(1000, Math.round(left(t, now()) + minutes * MINUTE))
  const total = isOver(t, now()) ? more : Math.max(t.total + minutes * MINUTE, more)
  change({ op: 'time', id: t.id, at: now(), total, ...(isPaused(t) ? { left: more } : { endsAt: now() + more }) })
}
const dismiss = (t) => change({ op: 'dismiss', id: t.id, endsAt: t.endsAt })
const end = (t) => change({ op: 'cancel', id: t.id })
const setRings = (t, on) => change({ op: 'ring', id: t.id, on })

function cancel(t) {
  const also = company(t)
  if (!also.length && t.owner === me.user.id) return end(t)
  ask(`Cancel ${title(t)}?`, also.length ? `It’s also set for ${namesOf(also)}.` : `${nameOf(t.owner)} started it.`, [
    [also.length ? 'Cancel for everyone' : 'Cancel timer', () => end(t), true],
    also.length && t.rings && ['Only turn off mine', () => setRings(t, false)],
  ])
}

function turnOffMine(t) {
  if (t.shared) return setRings(t, false)
  ask('Turn off yours?', `It will still ring for ${namesOf(company(t))}. It’s private, so you won’t see it any more.`, [['Turn off mine', () => setRings(t, false)]])
}

function ask(heading, text, choices) {
  question = { heading, text, choices: choices.filter(Boolean) }
  render()
}

function open(next) {
  sheet = next
  render()
}

async function join(code) {
  await attempt(async () => {
    const { invitedBy, alreadyMember, leaving } = await api.previewInvite(code)
    if (alreadyMember) return tell('You’re already in that household.')
    ask(`Join ${invitedBy}’s household?`, leaving.length ? `You’ll leave the one with ${list(leaving)}.` : 'You’ll be able to ring for each other.', [
      ['Join', () => attempt(async () => { [me, snapshot] = [await api.join(code), { now: 0, seq: -1, timers: [] }]; load() })],
    ])
  })
}

const deleteAccount = () => ask('Delete your account?',
  'This deletes your Baderech account, for every Baderech app, and everything All the Timers keeps about you. Timers you started end for everyone. It can’t be undone.', [
    ['Delete account', () => attempt(async () => {
      await api.deleteAccount()
      failed({ status: 401 })
      tell('Your account was deleted.')
    }), true],
  ])

function openScripts() {
  open({ kind: 'scripts', name: '', canChange: true, url: '' })
  attempt(async () => {
    const [{ keys }, { hooks, secret }] = await Promise.all([api.keys(), api.hooks()])
    scripts = { keys, hooks, secret }
  })
}
const updateScripts = (work) => attempt(async () => { scripts = { ...scripts, ...(await work()) } })
const copy = (text) => navigator.clipboard.writeText(text).then(() => tell('Copied.'), () => tell('Couldn’t copy. Select it and copy it yourself.'))

const signOut = () => attempt(async () => {
  await api.signOut()
  failed({ status: 401 })
})

// Pieces

const ICONS = {
  plus: 'M12 5v14M5 12h14', close: 'M6 6l12 12M18 6L6 18', pause: 'M9 6v12M15 6v12', play: 'M8 5.5v13l10.5-6.5z',
  bell: 'M6 16.5h12c-1.2-1.4-1.6-2.6-1.6-6a4.4 4.4 0 0 0-8.8 0c0 3.4-.4 4.6-1.6 6zM10.4 19.5h3.2',
  people: 'M9 11.5a3.2 3.2 0 1 0 0-6.4 3.2 3.2 0 0 0 0 6.4zM3 19c0-3 2.6-5 6-5s6 2 6 5M16 11.2a2.8 2.8 0 1 0-.8-5.5M17.6 14.3c2 .6 3.4 2.2 3.4 4.7',
}
const icon = (name) => h('svg', { class: `icon ${name}`, viewBox: '0 0 24 24', 'aria-hidden': 'true' }, h('path', { d: ICONS[name] }))
const button = (label, onclick, props, ...kids) => h('button', { type: 'button', onclick, ...props }, kids.length ? kids : label)
const round = (label, name, onclick, tone = '') => button(null, onclick, { class: `round ${tone}`, 'aria-label': label, title: label }, icon(name) )

const dashes = (fraction) => `${(fraction * 2 * Math.PI * 47).toFixed(2)} 400`
function ring(fraction, t) {
  const paused = isPaused(t)
  return h('svg', { class: `ring ${paused ? 'paused' : ''}`, viewBox: '0 0 100 100', 'aria-hidden': 'true' },
    h('circle', { class: 'track', cx: 50, cy: 50, r: 47 }),
    // Drawn anticlockwise from the top, so what is left empties clockwise.
    fraction > 0 && h('circle', { class: 'arc', cx: 50, cy: 50, r: 47, transform: 'matrix(0 -1 -1 0 100 100)', 'stroke-dasharray': dashes(fraction), 'data-ends': !paused && t.endsAt, 'data-total': t.total }))
}
const fraction = (t) => Math.min(1, left(t, now()) / t.total)
/** Moves the rings on every frame. `render` is too seldom for a short timer. */
function sweep() {
  for (const arc of document.querySelectorAll('.arc[data-ends]')) {
    const next = dashes(fraction({ endsAt: +arc.dataset.ends, total: +arc.dataset.total }))
    if (arc.getAttribute('stroke-dasharray') !== next) arc.setAttribute('stroke-dasharray', next)
  }
  requestAnimationFrame(sweep)
}

function seat(id, person) {
  const state = !person ? 'out' : person.dismissed ? 'stopped' : person.phones.some((p) => p.isSet) ? 'set' : 'waiting'
  return h('span', { class: `seat ${state}`, 'aria-hidden': 'true' }, nameOf(id).slice(0, 1))
}
function status(person) {
  if (!person) return 'Doesn’t ring'
  if (person.dismissed) return 'Stopped it'
  const [set, wait] = [true, false].map((is) => person.phones.filter((p) => p.isSet === is).map((p) => p.name))
  if (!set.length) return `Waiting for ${wait.length ? list(wait) : 'a phone'}`
  return `Set on ${list(set)}${wait.length ? `, waiting for ${list(wait)}` : ''}`
}
const seats = (t) => company(t).length > 0 && h('span', { class: 'seats', 'aria-label': `Also rings for ${namesOf(company(t))}`, role: 'img' }, company(t).map((p) => seat(p.id, p)))

const toggle = (label, checked, onchange, ...before) => h('label', { class: 'line toggle' }, before, h('span', { class: 'grow' }, label),
  h('input', { type: 'checkbox', role: 'switch', checked, onchange: (e) => onchange(e.target.checked) }))

/** Three number boxes. `set` gets the new length in ms. */
function lengthBoxes(ms, set) {
  const s = Math.round(ms / 1000)
  const parts = [Math.floor(s / 3600), Math.floor(s / 60) % 60, s % 60]
  return h('div', { class: 'length' }, ['hr', 'min', 'sec'].map((unit, i) => h('label', null,
    h('input', {
      type: 'number', inputmode: 'numeric', min: 0, max: i ? 59 : 99, value: String(parts[i]), 'aria-label': { hr: 'Hours', min: 'Minutes', sec: 'Seconds' }[unit],
      onfocus: (e) => e.target.select(),
      oninput: (e) => {
        const n = Math.max(0, Math.min(i ? 59 : 99, Math.floor(+e.target.value || 0)))
        set(ms + (n - parts[i]) * [3600, 60, 1][i] * 1000)
      },
    }), h('span', null, unit))))
}

// The page

function rail() {
  return h('aside', { class: 'rail', 'aria-label': 'Start a timer' },
    h('div', { class: 'pad' }, MINUTES.map((m) => button(null, () => start({ total: m * MINUTE }), { 'aria-label': `Start ${m} minutes` }, h('b', null, m), h('small', null, 'min')))),
    h('div', { class: 'presets' }, settings.presets.map((p) => button(null, () => start(p), { key: p.id, 'aria-label': `Start ${p.label}, ${words(p.total)}` },
      h('span', { class: 'name' }, p.label || 'Timer'), h('span', { class: 'time' }, words(p.total))))),
    button('Edit presets', () => open({ kind: 'presets' }), { class: 'plain dim' }))
}

function ringingCard(t) {
  const also = company(t)
  return h('section', { class: 'ringing', key: t.id, 'aria-label': `${title(t)}, time’s up` },
    button(null, () => open({ kind: 'timer', id: t.id }), { class: 'about' },
      h('span', { class: 'what' }, h('strong', null, title(t)), h('span', null, also.length ? `Also ringing for ${namesOf(also)}` : 'Time’s up')),
      h('span', { class: 'big' }, clock(t))),
    stops(t))
}

function stops(t) {
  const more = (tone) => button('+1 min', () => add(t, 1), { class: tone, 'aria-label': 'Add a minute' })
  return company(t).length
    ? [h('div', { class: 'stops' }, button('Stop mine', () => dismiss(t), { class: 'wide first' }), button('Stop all', () => end(t), { class: 'wide second' })), more('plain more')]
    : h('div', { class: 'stops' }, button('Stop', () => dismiss(t), { class: 'wide first' }), more('wide soft'))
}

function timerCard(t) {
  const name = title(t)
  return h('section', { class: `timer ${isPaused(t) ? 'is-paused' : ''}`, key: t.id, 'aria-label': name },
    button(null, () => open({ kind: 'timer', id: t.id }), { class: 'face', 'aria-label': `${name}, ${words(Math.ceil(left(t, now()) / MINUTE) * MINUTE)} left${isPaused(t) ? ', paused' : ''}. Open` },
      ring(fraction(t), t),
      h('span', { class: 'big' }, clock(t)),
      h('span', { class: 'label' }, h('span', { class: 'name' }, name), t.source && h('span', { class: 'dim source' }, `from ${t.source}`), t.shared && h('span', { class: 'dim source' }, 'shared'), seats(t)),
      h('span', { class: 'ends dim' }, isPaused(t) ? 'Paused' : [icon('bell'), timeOfDay(t.endsAt)])),
    h('div', { class: 'controls' },
      round(`Cancel ${name}`, 'close', () => cancel(t)),
      button('+1', () => add(t, 1), { class: 'round', 'aria-label': `Add a minute to ${name}` }),
      round(`${isPaused(t) ? 'Resume' : 'Pause'} ${name}`, isPaused(t) ? 'play' : 'pause', () => pause(t), 'orange')))
}

function offerCard(t) {
  return h('section', { class: 'offer', key: t.id, 'aria-label': `${title(t)}, from ${nameOf(t.offeredBy)}` },
    h('div', { class: 'about' },
      h('span', { class: 'what' }, h('strong', null, title(t)), h('span', null, `${nameOf(t.offeredBy)} would like to share this timer with you`)),
      h('span', { class: 'big' }, clock(t))),
    h('div', { class: 'stops' }, button('Accept', () => setRings(t, true), { class: 'wide main' }), button('No thanks', () => setRings(t, false), { class: 'wide soft' })))
}

function silentRow(t) {
  return h('div', { class: 'silent', key: t.id },
    button(null, () => open({ kind: 'timer', id: t.id }), { class: 'about' }, h('span', { class: 'big' }, clock(t)), h('span', { class: 'dim' }, `${title(t)}, ${nameOf(t.owner)}’s`)),
    button(null, () => setRings(t, true), { class: 'pill' }, icon('bell'), 'Ring for me'))
}

function page() {
  const all = timers()
  const mine = all.filter((t) => t.rings)
  const over = mine.filter((t) => isOver(t, now()))
  const running = mine.filter((t) => !isOver(t, now()))
  const offers = all.filter((t) => t.offeredBy && !isOver(t, now()))
  const silent = all.filter((t) => !t.rings && !t.offeredBy && !isOver(t, now()))
  const next = running.find((t) => !isPaused(t))
  document.title = over.length ? `Time’s up: ${title(over[0])}` : next ? `${clock(next)} ${title(next)}` : 'All the Timers'
  return [
    h('header', null, h('h1', null, 'Timers'), offline && h('span', { class: 'dim' }, 'Offline. Changes will be sent later.'),
      round('Household and settings', 'people', () => open({ kind: 'household' })),
      round('New timer', 'plus', () => open({ kind: 'new', label: '', total: 5 * MINUTE, people: [], shared: settings.sharedByDefault, keep: false }), 'solid')),
    h('main', null,
      !me.devices.length && h('p', { class: 'notice' }, 'This page never makes a sound. Sign in to All the Timers on an iPhone or iPad and your timers will ring there.'),
      over.map(ringingCard),
      offers.map(offerCard),
      running.length > 0 && h('div', { class: `timers of-${Math.min(running.length, 3)}` }, running.map(timerCard)),
      !mine.length && h('div', { class: 'none' }, h('p', null, 'No timers'), h('p', { class: 'dim' }, 'Pick a time to start one.')),
      silent.length > 0 && h('section', { class: 'others' }, h('h2', null, 'Silent for you'), silent.map(silentRow))),
    rail(),
  ]
}

const legal = () => [h('a', { href: '/about' }, 'About and help'), h('a', { href: '/privacy' }, 'Privacy policy')]

const door = () => h('div', { class: 'door' }, h('img', { src: '/icon.png', alt: '', width: 96, height: 96 }), h('h1', null, 'All the Timers'),
  h('p', null, 'See and change your timers here. They ring on your iPhone and iPad.'),
  button('Continue with Apple', () => api.signIn('apple'), { class: 'wide second' }),
  button('Continue with Google', () => api.signIn('google'), { class: 'wide soft' }),
  h('p', { class: 'links' }, legal()))

// The dialogs

const SHEETS = {
  new: (s) => {
    const set = (values) => { Object.assign(s, values); render() }
    return ['New timer', h('form', {
      onsubmit: (e) => {
        e.preventDefault()
        if (s.total < 1000) return
        const label = s.label.trim()
        start({ ...s, label })
        if (s.keep) saveSettings({ ...settings, presets: [...settings.presets, { id: newID(), label, total: s.total }] })
        open(null)
      },
    },
      lengthBoxes(s.total, (total) => set({ total })),
      h('div', { class: 'group' },
        h('input', { class: 'line', type: 'text', placeholder: 'Name', maxlength: 80, value: s.label, 'aria-label': 'Name', oninput: (e) => set({ label: e.target.value }) }),
        s.label.trim() && toggle('Save as a preset', s.keep, (keep) => set({ keep }))),
      others().length > 0 && h('div', { class: 'group' },
        others().map((m) => toggle(`Ring for ${m.name}`, s.people.includes(m.id), (on) => set({ people: on ? [...s.people, m.id] : s.people.filter((id) => id !== m.id) }),
          seat(m.id, s.people.includes(m.id) && { phones: [{ isSet: true }] }))),
        toggle('Show to the household', s.shared, (shared) => set({ shared }))),
      others().length > 0 && h('p', { class: 'foot' }, s.shared ? 'Everyone at home can see it, change it or cancel it.' : 'Private: only the people it rings for can see it.'),
      h('button', { type: 'submit', class: 'wide main', disabled: s.total < 1000 }, 'Start'))]
  },

  timer: ({ id }) => {
    const t = timers().find((t) => t.id === id)
    if (!t) return null
    const [over, isMine] = [isOver(t, now()), t.owner === me.user.id]
    const saved = settings.presets.some((p) => p.label === t.label && p.total === t.total)
    return [title(t),
      h('div', { class: `dial ${over ? 'over' : ''} ${isPaused(t) ? 'is-paused' : ''}` }, ring(over ? 1 : fraction(t), t), h('span', { class: 'big' }, clock(t)),
        h('span', { class: 'ends dim' }, over ? 'Time’s up' : isPaused(t) ? 'Paused' : [icon('bell'), timeOfDay(t.endsAt)])),
      over && t.rings ? stops(t) : h('div', { class: 'controls' },
        button('Cancel', () => cancel(t), { class: 'round big-round' }),
        [-1, 1, 5].map((n) => button(n < 0 ? '−1' : `+${n}`, () => add(t, n), { class: 'round', disabled: n < 0 && left(t, now()) <= MINUTE, 'aria-label': n < 0 ? 'Take off a minute' : n === 1 ? 'Add a minute' : 'Add 5 minutes' })),
        button(isPaused(t) ? 'Resume' : 'Pause', () => pause(t), { class: 'round big-round orange' })),
      h('div', { class: 'group' }, h('input', { class: 'line', type: 'text', placeholder: 'Name', maxlength: 80, value: t.label, 'aria-label': 'Name', onchange: (e) => change({ op: 'label', id, label: e.target.value.trim() }) })),
      others().length > 0 && [
        h('h3', null, 'Rings for'),
        h('div', { class: 'group' }, me.household.members.map((m) => {
          const person = t.people.find((p) => p.id === m.id)
          const isMe = m.id === me.user.id
          const asked = t.asked?.includes(m.id)
          return h('div', { class: 'line', key: m.id }, seat(m.id, person), h('span', { class: 'grow' }, isMe ? 'You' : m.name, h('small', null, asked ? 'Asked, no answer yet' : status(person))),
            isMe ? (t.shared || company(t).length > 0) && !over && h('input', {
              type: 'checkbox', role: 'switch', 'aria-label': 'Ring for me', checked: t.rings,
              onchange: (e) => { if (e.target.checked) setRings(t, true); else { turnOffMine(t); render() } },
            }) : !asked && (!person || person.dismissed) && !over && button('Push', () => change({ op: 'push', id, person: m.id }), { class: 'pill orange', 'aria-label': `Push to ${m.name}` }))
        })),
        h('div', { class: 'group' }, isMine
          ? toggle('Show to the household', t.shared, (shared) => change({ op: 'share', id, shared }))
          : h('div', { class: 'line' }, h('span', { class: 'grow' }, 'Started by'), h('span', { class: 'dim' }, nameOf(t.owner)))),
        h('p', { class: 'foot' }, t.shared ? 'Everyone at home can see it, change it or cancel it.' : 'Private: only the people it rings for can see it.'),
      ],
      t.source && h('p', { class: 'foot' }, `Made in ${t.source}.`),
      t.label && !saved && button('Save as a preset', () => saveSettings({ ...settings, presets: [...settings.presets, { id: newID(), label: t.label, total: t.total }] }), { class: 'plain' })]
  },

  household: (s) => ['Household',
    h('div', { class: 'group' },
      me.household.members.map((m) => h('div', { class: 'line', key: m.id }, seat(m.id, { phones: [{ isSet: true }] }), h('span', { class: 'grow' }, m.id === me.user.id ? `${m.name} (you)` : m.name))),
      invite
        ? h('div', { class: 'line' }, h('span', { class: 'grow' }, h('code', null, invite.code), h('small', null, 'Works once, for a week.')),
          button('Copy link', () => navigator.clipboard.writeText(invite.url).then(() => tell('Link copied.'), () => tell(invite.url)), { class: 'pill orange' }))
        : button('Invite someone', () => attempt(async () => { invite = await api.invite() }), { class: 'line link' })),
    h('p', { class: 'foot' }, 'People here can push timers to each other and see the ones that aren’t private.'),
    h('div', { class: 'group' },
      button(null, () => open({ kind: 'presets' }), { class: 'line' }, h('span', { class: 'grow' }, 'Presets'), h('span', { class: 'dim' }, settings.presets.length)),
      others().length > 0 && toggle('Show new timers to the household', settings.sharedByDefault, (sharedByDefault) => saveSettings({ ...settings, sharedByDefault })),
      toggle('Ask me before pushed timers ring', settings.askFirst === true, (askFirst) => saveSettings({ ...settings, askFirst }))),
    h('p', { class: 'foot' }, settings.askFirst ? 'When someone pushes you a timer, you can accept it or say no.' : 'When someone pushes you a timer, it rings for you.'),
    h('h3', null, 'Rings on'),
    h('div', { class: 'group' }, me.devices.length ? me.devices.map((d) => h('div', { class: 'line', key: d.id }, h('span', { class: 'grow' }, d.name), !d.canPush && h('span', { class: 'dim' }, 'No push yet')))
      : h('div', { class: 'line dim' }, 'No devices yet')),
    h('p', { class: 'foot' }, 'This page never makes a sound.'),
    h('div', { class: 'group' }, button('AI apps and scripts', openScripts, { class: 'line' })),
    h('form', { class: 'group', onsubmit: (e) => { e.preventDefault(); join((s.code ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '')) } },
      h('div', { class: 'line' }, h('input', { class: 'grow', type: 'text', placeholder: 'Have an invite code?', 'aria-label': 'Invite code', autocomplete: 'off', value: s.code ?? '', oninput: (e) => { s.code = e.target.value; render() } }),
        h('button', { type: 'submit', class: 'pill orange', disabled: (s.code ?? '').replace(/[^A-Za-z0-9]/g, '').length !== 12 }, 'Join'))),
    h('div', { class: 'group' },
      others().length > 0 && button('Leave household', () => ask('Leave this household?', 'You’ll stop seeing each other’s timers.', [['Leave', () => attempt(async () => { me = await api.leave(); snapshot = { now: 0, seq: -1, timers: [] }; load() }), true]]), { class: 'line red' }),
      button('Sign out', signOut, { class: 'line red' }),
      button('Delete account', deleteAccount, { class: 'line red' })),
    h('p', { class: 'links' }, legal())],

  scripts: (s) => {
    const address = `${location.origin}/mcp`
    const day = (ms) => new Date(ms).toLocaleDateString([], { month: 'short', day: 'numeric' })
    return ['AI apps and scripts',
      h('h3', null, 'AI apps'),
      h('div', { class: 'group' }, h('div', { class: 'line' }, h('code', { class: 'grow' }, address), button('Copy', () => copy(address), { class: 'pill orange', 'aria-label': 'Copy the address' }))),
      h('p', { class: 'foot' }, 'Add this address as a custom connector in Claude or ChatGPT and sign in. Then ask it for a timer.'),
      h('h3', null, 'Keys for scripts'),
      h('div', { class: 'group' }, !scripts ? h('div', { class: 'line dim' }, 'Loading…') : scripts.keys.length ? scripts.keys.map((k) => h('div', { class: 'line', key: k.id },
        h('span', { class: 'grow' }, k.name, h('small', null, `Ends in ${k.hint}. ${k.canChange ? 'Can change timers' : 'Can only read'}. ${k.usedAt ? `Last used ${day(k.usedAt)}` : 'Never used'}.`)),
        button('Delete', () => ask(`Delete ${k.name}?`, 'Scripts that use this key will stop working.', [['Delete key', () => updateScripts(() => api.deleteKey(k.id)), true]]), { class: 'pill red', 'aria-label': `Delete ${k.name}` })))
        : h('div', { class: 'line dim' }, 'No keys yet')),
      s.made && [h('div', { class: 'group', key: 'made' }, h('div', { class: 'line' }, h('code', { class: 'grow' }, s.made), button('Copy', () => copy(s.made), { class: 'pill orange', 'aria-label': 'Copy the key' }))),
        h('p', { class: 'foot', key: 'made foot' }, 'Copy your new key now. It won’t be shown again. Anyone who has it can use your timers.')],
      h('form', { class: 'group', key: 'new key', onsubmit: (e) => {
        e.preventDefault()
        updateScripts(async () => {
          const { key, keys } = await api.makeKey(s.name.trim(), s.canChange)
          Object.assign(s, { made: key, name: '' })
          return { keys }
        })
      } },
        h('div', { class: 'line' }, h('input', { class: 'grow', type: 'text', placeholder: 'Name a new key', 'aria-label': 'Name of the new key', autocomplete: 'off', maxlength: 40, value: s.name, oninput: (e) => { s.name = e.target.value; render() } }),
          h('button', { type: 'submit', class: 'pill orange', disabled: !s.name.trim() }, 'Create')),
        toggle('It can change timers', s.canChange, (canChange) => { s.canChange = canChange; render() })),
      h('h3', null, 'Webhooks'),
      h('div', { class: 'group' }, scripts?.hooks.map((x) => h('div', { class: 'line', key: x.id },
        h('span', { class: 'grow' }, x.url, h('small', null, x.lastAt === null ? 'Not called yet' : `${x.lastStatus >= 200 && x.lastStatus < 300 ? 'Worked' : x.lastStatus ? `Failed with status ${x.lastStatus}` : 'Didn’t answer'}, ${day(x.lastAt)}`)),
        button('Delete', () => updateScripts(() => api.deleteHook(x.id)), { class: 'pill red', 'aria-label': `Delete ${x.url}` }))),
        h('form', { class: 'line', key: 'new hook', onsubmit: (e) => { e.preventDefault(); updateScripts(async () => { const answer = await api.addHook(s.url); s.url = ''; return answer }) } },
          h('input', { class: 'grow', type: 'text', inputmode: 'url', placeholder: 'https://…', 'aria-label': 'Address of a new webhook', autocomplete: 'off', value: s.url, oninput: (e) => { s.url = e.target.value; render() } }),
          h('button', { type: 'submit', class: 'pill orange', disabled: !s.url.trim() }, 'Add')),
        scripts && h('div', { class: 'line', key: 'secret' }, h('span', { class: 'grow' }, 'Signing secret', h('small', null, 'Proves a call came from us')), button('Copy', () => copy(scripts.secret), { class: 'pill', 'aria-label': 'Copy the signing secret' }))),
      h('p', { class: 'foot' }, 'Each address is called when a timer that rings for you starts, changes, rings, is stopped or is cancelled.'),
      h('p', { class: 'links' }, h('a', { href: '/developers' }, 'How to use these'))]
  },

  presets: (s) => {
    s.draft ??= settings.presets.map((p) => ({ ...p }))
    const save = () => {
      const presets = s.draft.filter((p) => p.total >= 1000).map((p) => ({ ...p, label: p.label.trim() }))
      if (JSON.stringify(presets) !== JSON.stringify(settings.presets)) saveSettings({ ...settings, presets })
    }
    s.leave = save
    return ['Presets',
      s.draft.map((p) => h('div', { class: 'group preset', key: p.id },
        h('div', { class: 'line' }, h('input', { class: 'grow', type: 'text', placeholder: 'Name', maxlength: 80, value: p.label, 'aria-label': 'Name', oninput: (e) => { p.label = e.target.value } }),
          round(`Delete ${p.label || 'preset'}`, 'close', () => { s.draft = s.draft.filter((q) => q !== p); render() })),
        lengthBoxes(p.total, (total) => { p.total = total; render() }))),
      s.draft.length < 60 && button('Add a preset', () => { s.draft.push({ id: newID(), label: '', total: 10 * MINUTE }); render() }, { class: 'plain' }),
      button('Done', () => $('sheet').close(), { class: 'wide main' })]
  },
}

function show(dialog, content) {
  if (content) {
    draw(dialog, content)
    if (!dialog.open) dialog.showModal()
  } else if (dialog.open) dialog.close()
}

function render() {
  draw($('app'), signedOut ? door() : me ? page() : offline ? h('div', { class: 'door' }, h('p', null, 'Can’t reach All the Timers. Trying again.')) : null)
  if (signedOut) document.title = 'All the Timers'
  const content = me && sheet && SHEETS[sheet.kind](sheet)
  if (sheet && !content) sheet = null
  show($('sheet'), content && h('div', { class: 'sheet', key: sheet.kind + (sheet.id ?? '') },
    h('div', { class: 'top' }, round('Close', 'close', () => $('sheet').close()), h('h2', null, content[0])), content.slice(1)))
  show($('ask'), question && h('div', { class: 'sheet' }, h('h2', null, question.heading), h('p', null, question.text),
    question.choices.map(([label, action, red]) => button(label, () => { question = null; action(); render() }, { key: label, class: `wide soft ${red ? 'red' : ''}` })),
    button('Not now', () => $('ask').close(), { class: 'wide soft', key: 'no' })))
}

$('sheet').onclose = () => {
  sheet?.leave?.()
  sheet = null
  render()
}
$('ask').onclose = () => {
  question = null
  render()
}
// A click outside closes a dialog. Only ones that also began outside: dragging out of a text field is not a click.
let downOn = null
document.addEventListener('pointerdown', (e) => { downOn = e.target })
for (const id of ['sheet', 'ask']) $(id).onclick = (e) => { if (e.target === $(id) && downOn === $(id)) $(id).close() }

document.addEventListener('visibilitychange', load)
addEventListener('online', load)
setInterval(load, 5000)
setInterval(() => { if (!document.hidden || me) render() }, 250)
sweep()
load()
