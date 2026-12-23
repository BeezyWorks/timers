import { applyD1Migrations, env, runDurableObjectAlarm, runInDurableObject, SELF } from 'cloudflare:test'
import { beforeEach, expect, it, vi } from 'vitest'

const e = env as any
const HOOK = 'https://api.hook.example'
// Its types are too deep for tsc.
const inBox = runInDurableObject as any

async function send(auth: string, method: string, path: string, body?: unknown) {
  const res = await SELF.fetch(`https://timers.test${path}`, { method, headers: { authorization: `Bearer ${auth}` }, body: body ? JSON.stringify(body) : undefined })
  return { status: res.status, body: (await res.json()) as any }
}
const box = async (): Promise<any> => e.TIMERS.get(e.TIMERS.idFromName((await send('ari', 'GET', '/v1/me')).body.household.id))
/** Moves everything that is waiting to happen to now, and lets it happen. */
async function happen(sql: string) {
  const b = await box()
  await inBox(b, (_: any, state: any) => state.storage.sql.exec(sql, Date.now()))
  await runDurableObjectAlarm(b)
}
const ring = () => happen('UPDATE timers SET endsAt = ?1 WHERE endsAt IS NOT NULL')
/** Waits for `n` webhook calls, then a moment more to catch any that shouldn't be there. */
async function calls(n: number) {
  const got: any[] = []
  const read = async () => got.push(...((await (await fetch(HOOK)).json()) as any[]))
  await vi.waitFor(async () => { await read(); if (got.length < n) throw new Error(`${got.length} of ${n} calls`) }, { timeout: 3000 })
  await new Promise((r) => setTimeout(r, 60))
  await read()
  return got.map((c) => ({ ...c, ...JSON.parse(c.text) }))
}
const events = async (n: number) => (await calls(n)).map((c) => c.event).sort()

let key = ''
beforeEach(async () => {
  await applyD1Migrations(e.DB, e.MIGRATIONS)
  await e.DB.batch(['api_keys', 'hooks', 'hook_secrets', 'devices', 'invites', 'members', 'households', 'settings'].map((t) => e.DB.prepare(`DELETE FROM ${t}`)))
  const { code } = (await send('ari', 'POST', '/v1/invites')).body
  await send('dina', 'POST', `/v1/invites/${code}/accept`)
  key = (await send('ari', 'POST', '/v1/keys', { name: 'Oven script' })).body.key
  await fetch(HOOK)
})

it('makes keys that work until they are deleted, and shows each only once', async () => {
  expect(key).toMatch(/^timers_[0-9a-f]{48}$/)
  const { keys } = (await send('ari', 'GET', '/v1/keys')).body
  expect(keys).toMatchObject([{ name: 'Oven script', hint: key.slice(-4), canChange: true }])
  expect(JSON.stringify(await e.DB.prepare('SELECT * FROM api_keys').all())).not.toContain(key)
  expect((await send(key, 'GET', '/api/timers')).status).toBe(200)
  // Nobody else can delete it.
  await send('dina', 'DELETE', `/v1/keys/${keys[0].id}`)
  expect((await send(key, 'GET', '/api/timers')).status).toBe(200)
  await send('ari', 'DELETE', `/v1/keys/${keys[0].id}`)
  expect((await send(key, 'GET', '/api/timers')).status).toBe(401)
})

it('keeps keys and sessions apart', async () => {
  for (const path of ['/v1/me', '/v1/timers', '/v1/keys', '/v1/hooks', '/v1/settings']) expect((await send(key, 'GET', path)).status).toBe(401)
  expect((await send('ari', 'GET', '/api/timers')).status).toBe(401)
})

it('starts, changes and cancels a timer', async () => {
  const made = await send(key, 'POST', '/api/timers', { name: 'Rice', minutes: 10, ringFor: ['Dina'] })
  expect(made.status).toBe(201)
  const { id } = made.body.timer
  expect(made.body.timer).toMatchObject({ name: 'Rice', state: 'running', totalSeconds: 600, source: 'Oven script', startedByYou: true, ringsFor: ['Ari', 'Dina'], shownToHousehold: false })
  expect((await send('ari', 'GET', '/v1/timers')).body.timers).toMatchObject([{ id, source: 'Oven script', rings: true }])
  const change = async (body: object) => (await send(key, 'POST', `/api/timers/${id}`, body)).body.timer
  expect(await change({ action: 'pause' })).toMatchObject({ state: 'paused', endsAt: null })
  const more = await change({ action: 'add_time', seconds: 90 })
  expect(more.secondsLeft).toBeGreaterThan(685)
  expect(await change({ action: 'resume' })).toMatchObject({ state: 'running' })
  expect(await change({ action: 'rename', name: 'Brown rice' })).toMatchObject({ name: 'Brown rice' })
  expect(await change({ action: 'show' })).toMatchObject({ shownToHousehold: true })
  expect(await change({ action: 'cancel' })).toBe(null)
  expect((await send(key, 'GET', `/api/timers/${id}`)).status).toBe(404)
})

it('says what is wrong, and does nothing', async () => {
  const bad = async (body: object, path = '/api/timers') => { const r = await send(key, 'POST', path, body); return [r.status, r.body.message] }
  expect((await bad({ name: 'Rice' }))[1]).toBe('Send minutes or seconds.')
  expect((await bad({ seconds: -5 }))[0]).toBe(400)
  expect((await bad({ minutes: 5, minuets: 5 }))[0]).toBe(400)
  expect((await bad({ minutes: 5, ringFor: ['Noa'] }))[1]).toContain('Nobody in your household is called Noa')
  for (const webhook of ['http://a.example/x', 'https://localhost/x', 'https://10.0.0.1/x', 'https://u:p@a.example/', 'x'])
    expect((await bad({ minutes: 5, webhook }))[0]).toBe(400)
  expect((await send(key, 'GET', '/api/timers')).body.timers).toEqual([])
  const { id } = (await send(key, 'POST', '/api/timers', { seconds: 30 })).body.timer
  expect((await bad({ action: 'add_time', minutes: -1 }, `/api/timers/${id}`))[0]).toBe(409)
  expect((await bad({ action: 'stop' }, `/api/timers/${id}`))[0]).toBe(409)
})

it('lets a read-only key only read', async () => {
  const { key: reader } = (await send('ari', 'POST', '/v1/keys', { name: 'Screen', canChange: false })).body
  expect((await send(reader, 'POST', '/api/timers', { minutes: 5 })).status).toBe(403)
  expect((await send(reader, 'GET', '/api/timers')).body).toMatchObject({ timers: [], household: [{ name: 'Ari', you: true }, { name: 'Dina', you: false }], phones: [] })
})

it('does not let a key pass its timers off as Tavshil’s', async () => {
  const { key: fake } = (await send('ari', 'POST', '/v1/keys', { name: 'tavshil' })).body
  expect((await send(fake, 'POST', '/api/timers', { minutes: 5 })).body.timer.source).toBe('Other')
})

it('calls a timer’s webhook when it starts, rings and is stopped, signed', async () => {
  const { id } = (await send(key, 'POST', '/api/timers', { name: 'Oven', minutes: 1, webhook: `${HOOK}/200` })).body.timer
  const [first] = await calls(1)
  expect(first).toMatchObject({ event: 'started', by: 'Ari', timer: { id, name: 'Oven', state: 'running', source: 'Oven script' } })
  const { secret } = (await send('ari', 'GET', '/v1/hooks')).body
  const raw = Uint8Array.from(atob(secret.slice(6)), (c) => c.charCodeAt(0))
  const hmac = await crypto.subtle.importKey('raw', raw, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'])
  const signed = `${first.headers['webhook-id']}.${first.headers['webhook-timestamp']}.${first.text}`
  const signature = btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.sign('HMAC', hmac, new TextEncoder().encode(signed)))))
  expect(first.headers['webhook-signature']).toBe(`v1,${signature}`)
  await ring()
  expect(await calls(1)).toMatchObject([{ event: 'rang', by: null, timer: { state: 'ringing', secondsLeft: 0 } }])
  await send(key, 'POST', `/api/timers/${id}`, { action: 'stop' })
  expect(await calls(1)).toMatchObject([{ event: 'stopped', by: 'Ari', timer: { id, state: 'over' } }])
})

it('says it rang even if the ring is stopped before the server gets to it', async () => {
  const { id } = (await send(key, 'POST', '/api/timers', { minutes: 1, webhook: HOOK })).body.timer
  await inBox(await box(), (_: any, state: any) => state.storage.sql.exec('UPDATE timers SET endsAt = ?', Date.now()))
  await send(key, 'POST', `/api/timers/${id}`, { action: 'stop' })
  expect(await events(3)).toEqual(['rang', 'started', 'stopped'])
})

it('calls a person’s webhooks about every timer that rings for them, and no others', async () => {
  const { hooks } = (await send('dina', 'POST', '/v1/hooks', { url: HOOK })).body
  const start = (who: string, people: string[]) => ({ op: 'start', id: crypto.randomUUID(), at: Date.now(), label: who, total: 60_000, endsAt: Date.now() + 60_000, shared: true, people })
  await send('ari', 'POST', '/v1/timers', start('for ari', []))
  const both = start('for both', ['dina'])
  await send('ari', 'POST', '/v1/timers', both)
  expect((await calls(1)).map((c) => c.timer.name)).toEqual(['for both'])
  await send('ari', 'POST', '/v1/timers', { op: 'cancel', id: both.id })
  expect(await events(1)).toEqual(['cancelled'])
  await vi.waitFor(async () => expect((await send('dina', 'GET', '/v1/hooks')).body.hooks).toMatchObject([{ lastStatus: 200 }]))
  await send('dina', 'DELETE', `/v1/hooks/${hooks[0].id}`)
  await send('ari', 'POST', '/v1/timers', start('later', ['dina']))
  expect(await calls(0)).toEqual([])
})

it('tries again when nobody answers, with the same id, and then gives up', async () => {
  await send(key, 'POST', '/api/timers', { minutes: 60, webhook: `${HOOK}/500` })
  const [first] = await calls(1)
  for (let i = 0; i < 4; i++) {
    await new Promise((r) => setTimeout(r, 30))
    await happen('UPDATE calls SET nextAt = ?1')
    expect((await calls(1)).map((c) => c.headers['webhook-id'])).toEqual([first.headers['webhook-id']])
  }
  const left = await inBox(await box(), (_: any, state: any) => state.storage.sql.exec('SELECT * FROM calls').toArray())
  expect(left).toEqual([])
})

it('runs a Pomodoro, whose rounds a script can start', async () => {
  const { id, ...t } = (await send(key, 'POST', '/api/pomodoros', { focusMinutes: 50, rounds: 2, webhook: HOOK })).body.timer
  expect(t).toMatchObject({ name: 'Focus, 1 of 2', totalSeconds: 3000, pomodoro: { phase: 'focus', round: 1, rounds: 2, waiting: false } })
  await ring()
  expect(await events(2)).toEqual(['rang', 'started'])
  const act = async (action: string) => (await send(key, 'POST', `/api/timers/${id}`, { action })).body.timer
  expect(await act('stop')).toMatchObject({ state: 'paused', pomodoro: { phase: 'short_break', waiting: true } })
  expect(await calls(1)).toMatchObject([{ event: 'stopped', timer: { name: 'Focus, 1 of 2' } }])
  expect(await act('next_round')).toMatchObject({ state: 'running', pomodoro: { phase: 'short_break', waiting: false } })
  expect(await calls(1)).toMatchObject([{ event: 'started', timer: { name: 'Break, 1 of 2' } }])
  expect(await act('next_round')).toMatchObject({ pomodoro: { phase: 'focus', round: 2 } })
})

it('forgets keys and webhooks with the account, and says nothing more', async () => {
  await send('ari', 'POST', '/v1/hooks', { url: HOOK })
  await send(key, 'POST', '/api/timers', { minutes: 5, webhook: HOOK })
  await calls(2)
  expect((await send('ari', 'DELETE', '/v1/me')).status).toBe(200)
  expect(await calls(0)).toEqual([])
  expect((await send(key, 'GET', '/api/timers')).status).toBe(401)
  for (const t of ['api_keys', 'hooks', 'hook_secrets']) expect(await e.DB.prepare(`SELECT COUNT(*) AS n FROM ${t}`).first('n')).toBe(0)
})
