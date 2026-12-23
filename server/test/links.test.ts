import { applyD1Migrations, env, runDurableObjectAlarm, runInDurableObject, SELF } from 'cloudflare:test'
import { beforeEach, expect, it, vi } from 'vitest'

const e = env as any
const MIN = 60_000
const G1 = '00000000-0000-4000-8000-0000000000f1', G2 = '00000000-0000-4000-8000-0000000000f2'

async function call(who: string | null, method: string, path: string, body?: unknown) {
  const res = await SELF.fetch(`https://timers.test/v1${path}`, {
    method, headers: who ? { authorization: `Bearer ${who}` } : {}, body: body ? JSON.stringify(body) : undefined,
  })
  return { status: res.status, body: (await res.json()) as any }
}
async function begin(extra: object = {}) {
  const t = { op: 'start', id: crypto.randomUUID().toUpperCase(), at: Date.now(), label: 'Soup', total: 10 * MIN, endsAt: Date.now() + 10 * MIN, shared: false, ...extra }
  await call('ari', 'POST', '/timers', t)
  const { url } = (await call('ari', 'POST', '/links', { timer: t.id })).body
  return { t, code: url.split('/').pop() as string, url }
}
const join = (code: string, guest: string, body: object) => call(null, 'PUT', `/shared/${code}/guests/${guest}`, body)
async function pushes(n: number) {
  const got: any[] = []
  const read = async () => got.push(...((await (await fetch('https://push.test/link')).json()) as any[]))
  await vi.waitFor(async () => { await read(); if (got.length < n) throw new Error(`${got.length} of ${n}`) }, { timeout: 3000 })
  await new Promise((r) => setTimeout(r, 60))
  await read()
  return got.sort((a, b) => a.token.localeCompare(b.token)).map((p) => `${p.token} ${p.timer.kind} ${p.topic}${p.aps.sound ? '!' : ''}`)
}
const box = async () => e.TIMERS.get(e.TIMERS.idFromName((await call('ari', 'GET', '/me')).body.household.id))

beforeEach(async () => {
  await applyD1Migrations(e.DB, e.MIGRATIONS)
  await e.DB.batch(['devices', 'invites', 'links', 'members', 'households', 'settings'].map((t) => e.DB.prepare(`DELETE FROM ${t}`)))
  await fetch('https://push.test/link')
})

it('gives a stranger the timer, without an account, and nothing about anyone else', async () => {
  const { t, code } = await begin()
  const seen = await call(null, 'GET', `/shared/${code}`)
  expect(seen.body).toEqual({
    now: expect.any(Number), seq: expect.any(Number), from: 'Ari',
    timer: { id: t.id, label: 'Soup', total: t.total, endsAt: t.endsAt, left: null },
  })
  expect((await join(code, G1, { pushToken: 'link_g1' })).body.timer.id).toBe(t.id)
  expect((await call('ari', 'GET', '/timers')).body.timers[0].guests).toBe(1)
  expect((await call(null, 'GET', '/shared/AAAAAAAAAAAA')).status).toBe(404)
  // The code opens nothing else.
  expect((await call(null, 'POST', `/shared/${code}/guests/${G1}`, { op: 'cancel', id: t.id })).status).toBe(401)
})

it('keeps guests in step: changes, the ring, and a cancel', async () => {
  const { t, code } = await begin()
  await join(code, G1, { pushToken: 'link_g1' })
  await join(code, G2, { pushToken: 'link_g2', clip: true })
  await call('ari', 'POST', '/timers', { op: 'time', id: t.id, at: Date.now(), total: t.total, left: 5 * MIN })
  expect(await pushes(2)).toEqual(['link_g1 on app', 'link_g2 on app.Clip'])
  expect((await call(null, 'GET', `/shared/${code}`)).body.timer).toMatchObject({ endsAt: null, left: 5 * MIN })
  await call('ari', 'POST', '/timers', { op: 'cancel', id: t.id })
  expect(await pushes(2)).toEqual(['link_g1 off app', 'link_g2 off app.Clip'])
  expect((await call(null, 'GET', `/shared/${code}/guests/${G1}`)).body.error).toBe('over')
})

it('rings guests, and Ari stopping his own ring doesn’t stop theirs', async () => {
  const { t, code } = await begin()
  await join(code, G1, { pushToken: 'link_g1' })
  const b = await box()
  const ends = Date.now() - 50
  await (runInDurableObject as any)(b, (_: unknown, state: DurableObjectState) => { state.storage.sql.exec('UPDATE timers SET endsAt = ?', ends) })
  await runDurableObjectAlarm(b)
  expect(await pushes(1)).toEqual(['link_g1 ring app!'])
  await call('ari', 'POST', '/timers', { op: 'dismiss', id: t.id, endsAt: ends })
  expect(await pushes(0)).toEqual([])
  expect((await call(null, 'GET', `/shared/${code}/guests/${G1}`)).body.error).toBe('rang')
  expect((await call(null, 'GET', `/shared/${code}`)).body.error).toBe('over')
  // A day later nothing is left of the guest, though no other timer ran.
  const left = await (runInDurableObject as any)(b, async (_: unknown, state: DurableObjectState) => {
    expect(await state.storage.getAlarm()).toBeGreaterThan(Date.now())
    state.storage.sql.exec('UPDATE ended SET at = at - 86400000')
  }).then(() => runDurableObjectAlarm(b)).then(() => (runInDurableObject as any)(b, (_: unknown, state: DurableObjectState) =>
    state.storage.sql.exec('SELECT * FROM guests').toArray()))
  expect(left).toEqual([])
})

it('still rings the App Clip when Ari stops before the server got to it', async () => {
  const { t, code } = await begin()
  await join(code, G1, { pushToken: 'link_g1', clip: true })
  await call('ari', 'POST', '/timers', { op: 'dismiss', id: t.id, endsAt: t.endsAt })
  expect(await pushes(1)).toEqual(['link_g1 ring app.Clip!'])
})

it('lets the app take over from its App Clip, and lets a guest leave', async () => {
  const { t, code } = await begin()
  await join(code, G1, { pushToken: 'link_g1', clip: true })
  await join(code, G1, {})
  await call('ari', 'POST', '/timers', { op: 'label', id: t.id, label: 'Stew' })
  expect(await pushes(0)).toEqual([])
  await join(code, G1, { pushToken: 'link_app1' })
  await call('ari', 'POST', '/timers', { op: 'label', id: t.id, label: 'Broth' })
  expect(await pushes(1)).toEqual(['link_app1 on app'])
  await call(null, 'DELETE', `/shared/${code}/guests/${G1}`)
  await call('ari', 'POST', '/timers', { op: 'cancel', id: t.id })
  expect(await pushes(0)).toEqual([])
})

it('makes links only for whoever started the timer', async () => {
  const { t } = await begin({ shared: true })
  const { code } = (await call('ari', 'POST', '/invites')).body
  await call('dina', 'POST', `/invites/${code}/accept`)
  expect((await call('dina', 'POST', '/links', { timer: t.id })).status).toBe(403)
  expect((await call('ari', 'POST', '/links', { timer: 'NOPE' })).status).toBe(404)
  expect((await call(null, 'POST', '/links', { timer: t.id })).status).toBe(401)
})

it('shows a page that can’t be broken by a timer’s name', async () => {
  const { t, url } = await begin({ label: '</script><b>"hi' })
  const page = await SELF.fetch(url)
  const html = await page.text()
  expect(page.status).toBe(200)
  expect(html).not.toContain('<b>')
  expect(html).toContain('&#60;b&#62;&#34;hi from Ari')
  expect(html).not.toContain('apple-itunes-app')
  await call('ari', 'POST', '/timers', { op: 'cancel', id: t.id })
  expect((await SELF.fetch(url)).status).toBe(404)
  const site = (await (await SELF.fetch('https://timers.test/.well-known/apple-app-site-association')).json()) as any
  expect(site.appclips.apps).toEqual(['TEAM.app.Clip'])
})
