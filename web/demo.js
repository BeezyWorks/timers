// Made-up people and timers: ?demo, ?demo=ringing, ?demo=empty, ?demo=signed-out.
import { apply } from './ops.js'

const kind = new URLSearchParams(location.search).get('demo')
const min = 60_000
const person = (id, ...phones) => ({ id, dismissed: false, phones: phones.map((name) => ({ name, isSet: true })) })
const timer = (label, total, minutes, more = {}) => ({
  id: crypto.randomUUID().toUpperCase(), label, owner: 'me', shared: false, total: total * min, endsAt: Date.now() + minutes * min, left: null,
  source: null, rings: true, people: [person('me', 'iPhone')], offeredBy: null, asked: [], ...more,
})

let signedIn = kind !== 'signed-out'
let members = [{ id: 'me', name: 'Ari' }, { id: 'dina', name: 'Dina' }, { id: 'noa', name: 'Noa' }]
let settings = null
let keys = [{ id: '1', name: 'Kitchen lights', hint: 'a41b', canChange: false, usedAt: Date.now() - 3_600_000 }]
let hooks = [{ id: '1', url: 'https://home.example/api/webhook/timers', lastAt: Date.now() - 3_600_000, lastStatus: 500 }]
let seq = 1
let timers = kind === 'empty' ? [] : [
  timer('Veggies', 20, kind === 'ringing' ? -0.1 : 13.4, { people: [person('me', 'iPhone'), person('dina', 'iPhone')] }),
  timer('Rice', 18, 4.2, { source: 'Tavshil' }),
  timer('', 45, 31.5),
  timer('Kugel', 60, 48, { owner: 'dina', rings: false, offeredBy: 'dina', asked: ['me'], people: [person('dina', 'iPhone')] }),
  timer('Dough', 90, 0, { shared: true, endsAt: null, left: 62 * min }),
  timer('Video games', 20, 8.7, { owner: 'dina', shared: true, rings: false, people: [person('dina', 'iPhone')] }),
]

const answer = async (make) => {
  await new Promise((done) => setTimeout(done, 150))
  if (!signedIn) throw Object.assign(new Error('Please sign in.'), { status: 401 })
  return structuredClone(make())
}
const all = () => ({ now: Date.now(), seq, timers })
const me = () => ({
  user: { id: 'me', name: 'Ari' }, household: { id: 'home', members },
  devices: [{ id: '1', name: 'iPhone', platform: 'ios', canPush: true }, { id: '2', name: 'iPad', platform: 'ios', canPush: true }],
})

export const demo = {
  me: () => answer(me),
  timers: () => answer(all),
  act: (op) => answer(() => {
    timers = apply(timers, op, 'me')
    seq++
    return all()
  }),
  settings: () => answer(() => settings),
  saveSettings: (s) => answer(() => (settings = s)),
  invite: () => answer(() => ({ code: 'ABCD-EFGH-JKMN', url: 'https://timers.example/join/ABCDEFGHJKMN' })),
  previewInvite: () => answer(() => ({ invitedBy: 'Dina', alreadyMember: true, leaving: [] })),
  join: () => answer(me),
  leave: () => answer(() => {
    members = members.slice(0, 1)
    return me()
  }),
  keys: () => answer(() => ({ keys })),
  makeKey: (name, canChange) => answer(() => {
    keys = [...keys, { id: crypto.randomUUID(), name, hint: '9f3c', canChange, usedAt: null }]
    return { key: `timers_${'0123456789abcdef'.repeat(3)}`, keys }
  }),
  deleteKey: (id) => answer(() => ({ keys: (keys = keys.filter((k) => k.id !== id)) })),
  hooks: () => answer(() => ({ hooks, secret: 'whsec_made-up' })),
  addHook: (url) => answer(() => ({ hooks: (hooks = [...hooks, { id: crypto.randomUUID(), url, lastAt: null, lastStatus: null }]), secret: 'whsec_made-up' })),
  deleteHook: (id) => answer(() => ({ hooks: (hooks = hooks.filter((x) => x.id !== id)), secret: 'whsec_made-up' })),
  signIn: () => location.assign('?demo'),
  deleteAccount: async () => { signedIn = false },
  signOut: async () => { signedIn = false },
}
