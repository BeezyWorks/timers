// Checks the live test Worker's rules, then clears what it made. Refuses to run once real phones are registered.
import { readFileSync } from 'node:fs'
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
const conf = readFileSync(new URL('../ios/Config/Secrets.xcconfig', import.meta.url), 'utf8')
const get = (k) => conf.match(new RegExp(`${k} = (\\S+)`))[1]
const base = `https://${get('TIMERS_HOST')}`
const call = async (path, body, key = get('TIMERS_KEY')) => {
  const res = await fetch(`${base}/${path}`, {
    method: body ? 'POST' : 'GET', headers: { authorization: `Bearer ${key}` }, body: body && JSON.stringify(body),
  })
  return { status: res.status, json: await res.json().catch(() => null) }
}
const pushed = (s, kind, id) =>
  s.events.filter((e) => e.kind === kind && e.timerId === id).map((e) => e.deviceId).sort()

assert.equal((await call('state', null, 'wrong')).status, 401)
const before = (await call('state')).json
assert.ok(before.devices.every((d) => d.id.startsWith('smoke-')), 'real phones are registered; not touching them')
const token = 'ab'.repeat(32)
for (const [id, person] of [['smoke-a1', 'A'], ['smoke-a2', 'A'], ['smoke-b1', 'B']])
  await call('devices', { id, person, name: id, token })

const id = randomUUID().toUpperCase()
const all = ['smoke-a1', 'smoke-a2', 'smoke-b1']
let r = await call('timers', { id, label: 'Veggies', endsAt: Date.now() + 60_000, deviceId: 'smoke-a1', targets: all })
assert.deepEqual(pushed(r.json, 'push-set', id), ['smoke-a2', 'smoke-b1'])
console.log('push result:', r.json.events.find((e) => e.kind === 'push-set').detail)
r = await call('dismiss', { id, deviceId: 'smoke-a1' })
assert.deepEqual(pushed(r.json, 'push-stop', id), ['smoke-a2'], 'dismiss must only reach the same person')
r = await call('cancel', { id, deviceId: 'smoke-b1' })
assert.equal(r.json.timers[0].state, 'cancelled')
assert.deepEqual(pushed(r.json, 'push-stop', id), ['smoke-a1', 'smoke-a2', 'smoke-a2'])
assert.equal((await call('timers', { id: 'x', label: 'x', endsAt: 1, deviceId: 'x' })).status, 400)

const ring = randomUUID().toUpperCase()
await call('timers', { id: ring, label: 'Backup', endsAt: Date.now() + 3000, deviceId: 'smoke-a1', targets: ['smoke-b1'], backup: true })
await new Promise((ok) => setTimeout(ok, 5000))
const ev = (await call('state')).json.events.find((e) => e.kind === 'push-ring' && e.timerId === ring)
assert.ok(ev, 'no backup push at the end time')
console.log('backup push sent', ev.late, 's after the end:', ev.detail)
await call('reset', { devices: true })
console.log('ok')
