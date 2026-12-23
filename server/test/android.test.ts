import { applyD1Migrations, createExecutionContext, env, SELF } from 'cloudflare:test'
import { beforeEach, expect, it, vi } from 'vitest'

import { TavshilTimers } from '../src'

const e = env as any
const MIN = 60_000
const phone = '00000000-0000-4000-8000-0000000000b1', watch = '00000000-0000-4000-8000-0000000000b2', web = undefined
const G = '00000000-0000-4000-8000-0000000000b3'

async function call(who: string | null, method: string, path: string, body?: unknown, device?: string) {
  const res = await SELF.fetch(`https://timers.test/v1${path}`, {
    method, headers: { ...(who ? { authorization: `Bearer ${who}` } : {}), ...(device ? { 'x-device': device } : {}) }, body: body ? JSON.stringify(body) : undefined,
  })
  return { status: res.status, body: (await res.json()) as any }
}
const start = (extra: object = {}) =>
  ({ op: 'start', id: crypto.randomUUID().toUpperCase(), at: Date.now(), label: 'Rice', total: 10 * MIN, endsAt: Date.now() + 10 * MIN, shared: false, ...extra })
async function pushes(n: number) {
  const got: any[] = []
  const read = async () => got.push(...((await (await fetch('https://push.test/android')).json()) as any[]))
  await vi.waitFor(async () => { await read(); if (got.length < n) throw new Error(`${got.length} of ${n}`) }, { timeout: 3000 })
  await new Promise((r) => setTimeout(r, 60))
  await read()
  return got.sort((a, b) => a.token.localeCompare(b.token))
}

beforeEach(async () => {
  await applyD1Migrations(e.DB, e.MIGRATIONS)
  await e.DB.batch(['devices', 'invites', 'links', 'members', 'households', 'settings'].map((t) => e.DB.prepare(`DELETE FROM ${t}`)))
  await call('ada', 'PUT', `/devices/${phone}`, { name: 'Pixel', platform: 'android', pushToken: 'and_phone:x-1' })
  await call('ada', 'PUT', `/devices/${watch}`, { name: 'Pixel Watch', platform: 'wearos', pushToken: 'and_watch' })
  await fetch('https://push.test/android')
})

it('pushes a timer to an Android phone as data, and hears that it is set', async () => {
  const t = start()
  await call('ada', 'POST', '/timers', t, web)
  const [sent, face] = await pushes(2)
  expect(sent).toMatchObject({ token: 'and_phone:x-1', android: { priority: 'HIGH' }, data: { title: 'Rice', body: '10 min left' } })
  expect(sent.notification).toBeUndefined()
  // Google refuses anything but strings.
  expect(Object.values(sent.data).every((v) => typeof v === 'string')).toBe(true)
  const timer = JSON.parse(sent.data.timer)
  expect(timer).toMatchObject({ id: t.id, kind: 'on', endsAt: t.endsAt, total: t.total, user: 'ada', others: false })
  expect(face).toMatchObject({ token: 'and_watch', data: { fetch: 'timers' }, android: { collapse_key: 'timers' } })
  await SELF.fetch(`https://timers.test/v1/receipts/${timer.receipt}`, { method: 'POST' })
  expect((await call('ada', 'GET', '/timers')).body.timers[0].people[0].phones).toEqual([{ name: 'Pixel', isSet: true }])
})

it('offers a timer without anything that would set an alarm', async () => {
  const { code } = (await call('ari2', 'POST', '/invites')).body
  await call('ada', 'POST', `/invites/${code}/accept`)
  await call('ada', 'PUT', '/settings', { presets: [], askFirst: true })
  const t = start({ people: ['ada'] })
  await call('ari2', 'POST', '/timers', t)
  const [sent] = await pushes(1)
  expect(sent.data.timer).toBeUndefined()
  expect(JSON.parse(sent.data.offer)).toEqual({ id: t.id, user: 'ada' })
})

it('forgets an Android phone that no longer has the app', async () => {
  await call('ada', 'PUT', `/devices/${phone}`, { name: 'Pixel', platform: 'android', pushToken: 'and_dead' })
  await call('ada', 'POST', '/timers', start())
  await vi.waitFor(async () => expect((await call('ada', 'GET', '/me')).body.devices[0].canPush).toBe(false))
})

it('keeps an Android guest in step', async () => {
  const t = start()
  await call('ada', 'POST', '/timers', t, phone)
  const { url } = (await call('ada', 'POST', '/links', { timer: t.id })).body
  const code = url.split('/').pop()
  await call(null, 'PUT', `/shared/${code}/guests/${G}`, { pushToken: 'and_guest:y-2', clip: false, android: true })
  await call('ada', 'POST', '/timers', { op: 'cancel', id: t.id }, phone)
  const guest = (await pushes(1)).find((p) => p.token === 'and_guest:y-2')
  expect(JSON.parse(guest.data.timer)).toMatchObject({ id: t.id, kind: 'off', user: 'guest' })
})

it('counts an Android phone as one Tavshil can ring, and lets Android open links', async () => {
  expect(await new TavshilTimers(createExecutionContext(), e).list('ada')).not.toBe(null)
  const links = (await (await SELF.fetch('https://timers.test/.well-known/assetlinks.json')).json()) as any
  expect(links[0].target).toEqual({ namespace: 'android_app', package_name: 'app', sha256_cert_fingerprints: ['AA:BB', 'CC:DD'] })
})
