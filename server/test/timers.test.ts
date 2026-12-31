import { applyD1Migrations, createExecutionContext, env, runDurableObjectAlarm, runInDurableObject, SELF } from 'cloudflare:test'
import { beforeEach, expect, it, vi } from 'vitest'

import { TavshilTimers } from '../src'

const e = env as any
const db = e.DB as D1Database
const MIN = 60_000

async function call(who: string, method: string, path: string, body?: unknown, device?: string) {
  const res = await SELF.fetch(`https://timers.test/v1${path}`, {
    method, headers: { authorization: `Bearer ${who}`, ...(device ? { 'x-device': device } : {}) }, body: body ? JSON.stringify(body) : undefined,
  })
  return { status: res.status, body: (await res.json()) as any }
}
const op = (who: string, body: object, device?: string) => call(who, 'POST', '/timers', body, device)
const list = async (who: string) => (await call(who, 'GET', '/timers')).body.timers as any[]
const start = (extra: object = {}) => {
  const id = crypto.randomUUID().toUpperCase()
  return { op: 'start', id, at: Date.now(), label: 'Rice', total: 10 * MIN, endsAt: Date.now() + 10 * MIN, shared: false, ...extra }
}
/** Waits for `n` pushes, then a moment more to catch any that shouldn't be there. */
async function pushes(n: number) {
  const got: any[] = []
  const read = async () => got.push(...((await (await fetch('https://push.test/')).json()) as any[]))
  await vi.waitFor(async () => { await read(); if (got.length < n) throw new Error(`${got.length} of ${n} pushes`) }, { timeout: 3000 })
  await new Promise((r) => setTimeout(r, 60))
  await read()
  return got.map((p) => ({ to: p.token, kind: p.timer?.kind ?? 'offer', body: p.aps.alert.body, loud: p.aps.sound !== undefined, timer: p.timer }))
    .sort((a, b) => a.to.localeCompare(b.to))
}
const brief = (list: Awaited<ReturnType<typeof pushes>>) => list.map((p) => `${p.to} ${p.kind}${p.loud ? '!' : ''}`)
const box = async () => {
  const { id } = (await call('ari', 'GET', '/me')).body.household
  return e.TIMERS.get(e.TIMERS.idFromName(id))
}

// Ari has a phone (a1) and an iPad (a2); Dina has a phone (d1).
const device = { a1: '00000000-0000-4000-8000-0000000000a1', a2: '00000000-0000-4000-8000-0000000000a2', d1: '00000000-0000-4000-8000-0000000000d1' }
beforeEach(async () => {
  await applyD1Migrations(db, e.MIGRATIONS)
  await db.batch(['devices', 'invites', 'members', 'households', 'settings'].map((t) => db.prepare(`DELETE FROM ${t}`)))
  const { code } = (await call('ari', 'POST', '/invites')).body
  await call('dina', 'POST', `/invites/${code}/accept`)
  for (const [who, d] of [['ari', 'a1'], ['ari', 'a2'], ['dina', 'd1']] as const)
    await call(who, 'PUT', `/devices/${device[d]}`, { name: d, platform: 'ios', pushToken: d })
  await fetch('https://push.test/')
})

it('starts a private timer on my other devices, quietly, and nowhere else', async () => {
  const t = start()
  expect((await op('ari', t, device.a1)).status).toBe(200)
  expect(await list('ari')).toMatchObject([{ id: t.id, label: 'Rice', rings: true, shared: false }])
  expect(await list('dina')).toEqual([])
  const sent = await pushes(1)
  expect(brief(sent)).toEqual(['a2 on'])
  expect(sent[0].timer.endsAt).toBe(t.endsAt)
  // Sending it again, as a phone does after a lost answer, changes nothing.
  await op('ari', t, device.a1)
  expect((await list('ari')).length).toBe(1)
})

it('hands a timer over: loud for them, and both ring', async () => {
  const t = start({ label: 'Veggies', people: ['dina'] })
  await op('ari', t, device.a1)
  const sent = await pushes(2)
  expect(brief(sent)).toEqual(['a2 on', 'd1 handed!'])
  expect(sent[1].body).toBe('From Ari: 10 min left')
  expect(sent.map((p) => p.timer.others)).toEqual([true, true])
  expect((await list('dina'))[0].rings).toBe(true)
  // Her phone reports the alarm is set, and Ari can see that.
  const res = await SELF.fetch(`https://timers.test/v1/receipts/${sent[1].timer.receipt}`, { method: 'POST' })
  expect(res.status).toBe(204)
  const dina = (await list('ari'))[0].people.find((p: any) => p.id === 'dina')
  expect(dina.phones).toEqual([{ name: 'd1', isSet: true }])
})

it('tells my devices when a running timer gains or loses someone, so Stop all comes and goes', async () => {
  const t = start()
  await op('ari', t, device.a1)
  expect((await pushes(1))[0].timer.others).toBe(false)
  await op('ari', { op: 'push', id: t.id, person: 'dina' }, device.a1)
  let sent = await pushes(2)
  expect(brief(sent)).toEqual(['a2 on', 'd1 handed!'])
  expect(sent[0].timer.others).toBe(true)
  await op('dina', { op: 'ring', id: t.id, on: false }, device.d1)
  sent = await pushes(2)
  expect(brief(sent)).toEqual(['a1 on', 'a2 on'])
  expect(sent[0].timer.others).toBe(false)
})

it('dismisses for all my devices but nobody else’s', async () => {
  const t = start({ people: ['dina'] })
  await op('ari', t, device.a1)
  await pushes(2)
  await op('ari', { op: 'dismiss', id: t.id, endsAt: t.endsAt }, device.a1)
  expect(brief(await pushes(1))).toEqual(['a2 off'])
  expect((await list('ari'))[0].rings).toBe(false)
  expect((await list('dina'))[0].rings).toBe(true)
  await op('dina', { op: 'dismiss', id: t.id, endsAt: t.endsAt }, device.d1)
  expect(await list('dina')).toEqual([])
})

it('is one timer for everyone: a pause, added time or cancel reaches all', async () => {
  const t = start({ people: ['dina'] })
  await op('ari', t, device.a1)
  await pushes(2)
  await op('dina', { op: 'time', id: t.id, at: Date.now(), total: t.total, left: 5 * MIN }, device.d1)
  expect(brief(await pushes(2))).toEqual(['a1 on', 'a2 on'])
  expect((await list('ari'))[0]).toMatchObject({ endsAt: null, left: 5 * MIN })
  await op('dina', { op: 'cancel', id: t.id }, device.d1)
  const off = await pushes(2)
  expect(brief(off)).toEqual(['a1 off', 'a2 off'])
  expect(off[0].body).toBe('Stopped by Dina')
  // A late retry of the start must not bring it back.
  await op('ari', t, device.a1)
  expect(await list('ari')).toEqual([])
})

it('lets the last change win even if it arrives first, and keeps a pause made while offline', async () => {
  const t = start({ at: Date.now() - 60_000 })
  await op('ari', t)
  await op('ari', { op: 'time', id: t.id, at: Date.now() - 50_000, total: t.total, left: 4 * MIN })
  expect((await list('ari'))[0].left).toBe(4 * MIN)
  await op('ari', { op: 'time', id: t.id, at: Date.now() - 55_000, total: t.total, left: 8 * MIN })
  expect((await list('ari'))[0].left).toBe(4 * MIN)
})

it('ignores a dismiss meant for before time was added', async () => {
  const t = start()
  await op('ari', t)
  await op('ari', { op: 'time', id: t.id, at: Date.now(), total: t.total, endsAt: t.endsAt + MIN })
  await op('ari', { op: 'dismiss', id: t.id, endsAt: t.endsAt })
  expect((await list('ari')).length).toBe(1)
})

it('shows household timers, lets people opt in and out, and keeps private ones private', async () => {
  const t = start({ shared: true })
  await op('ari', t, device.a1)
  await pushes(1)
  expect((await list('dina'))[0].rings).toBe(false)
  await op('dina', { op: 'ring', id: t.id, on: true }, device.d1)
  expect((await list('dina'))[0].rings).toBe(true)
  expect((await op('dina', { op: 'share', id: t.id, shared: false })).body.error).toBe('owner')
  await op('ari', { op: 'share', id: t.id, shared: false })
  await op('dina', { op: 'ring', id: t.id, on: false }, device.d1)
  expect(await list('dina')).toEqual([])
  expect((await op('dina', { op: 'cancel', id: t.id })).body.error).toBe('missing')
  expect((await op('ari', { op: 'push', id: t.id, person: 'stranger' })).body.error).toBe('person')
})

it('pushes when time is up, then gives up on a ring nobody answers', async () => {
  const t = start({ people: ['dina'], endsAt: Date.now() + 400 })
  await op('ari', t, device.a1)
  await pushes(2)
  const stub = await box()
  await new Promise((r) => setTimeout(r, 450))
  await runDurableObjectAlarm(stub)
  expect(brief(await pushes(3))).toEqual(['a1 ring!', 'a2 ring!', 'd1 ring!'])
  await runInDurableObject(stub, (_: unknown, state: DurableObjectState) => {
    state.storage.sql.exec('UPDATE timers SET endsAt = endsAt - 3600000')
  })
  await runDurableObjectAlarm(stub)
  expect(await list('ari')).toEqual([])
  expect(brief(await pushes(3))).toEqual(['a1 off', 'a2 off', 'd1 off'])
})

it('finds development phones and forgets dead ones', async () => {
  await call('ari', 'PUT', `/devices/${device.a1}`, { name: 'a1', platform: 'ios', pushToken: 'dev1' })
  await call('ari', 'PUT', `/devices/${device.a2}`, { name: 'a2', platform: 'ios', pushToken: 'dead1' })
  await op('ari', start())
  expect(brief(await pushes(1))).toEqual(['dev1 on'])
  await vi.waitFor(async () => {
    const phones = (await call('ari', 'GET', '/me')).body.devices
    expect(phones.map((d: any) => d.canPush)).toEqual([true, false])
  })
})

it('keeps presets, and turns away nonsense', async () => {
  const settings = { sharedByDefault: true, askFirst: false, presets: [{ id: crypto.randomUUID().toUpperCase(), label: 'Cookies', total: 12 * MIN }] }
  await call('ari', 'PUT', '/settings', settings)
  expect((await call('ari', 'GET', '/settings')).body.settings).toEqual(settings)
  expect((await call('dina', 'GET', '/settings')).body.settings).toBe(null)
  for (const body of [{}, { op: 'start' }, start({ total: -1 }), start({ endsAt: 'soon' }), start({ shared: 1 }), { op: 'time', id: start().id, at: 1, total: 5 }])
    expect((await op('ari', body)).status).toBe(400)
  expect((await op('ari', start({ endsAt: Date.now() - 1 }))).body.error).toBe('over')
})

const askDina = (askFirst?: boolean) => call('dina', 'PUT', '/settings', { sharedByDefault: false, askFirst, presets: [] })

it('asks someone who wants to be asked, and rings for them only after a yes', async () => {
  await askDina(true)
  // An older app saves settings without knowing about this one.
  expect((await askDina()).body.settings.askFirst).toBe(true)
  const t = start({ label: '', people: ['dina'] })
  await op('ari', t, device.a1)
  const sent = await pushes(2)
  expect(brief(sent)).toEqual(['a2 on', 'd1 offer!'])
  expect(sent[1].body).toBe('Ari would like to share this timer with you')
  // Nothing an older app would set an alarm for.
  expect(sent[1].timer).toBeUndefined()
  expect(sent[0].timer.others).toBe(false)
  expect((await list('dina'))[0]).toMatchObject({ rings: false, offeredBy: 'ari' })
  expect((await list('ari'))[0]).toMatchObject({ asked: ['dina'], offeredBy: null, people: [{ id: 'ari' }] })
  // Asking twice doesn't nag.
  await op('ari', { op: 'push', id: t.id, person: 'dina' }, device.a1)
  await op('dina', { op: 'ring', id: t.id, on: true }, device.d1)
  expect(brief(await pushes(2))).toEqual(['a1 on', 'a2 on'])
  expect((await list('dina'))[0]).toMatchObject({ rings: true, offeredBy: null, asked: [] })
})

it('takes no for an answer, and can ask again', async () => {
  await askDina(true)
  const t = start()
  await op('ari', t, device.a1)
  await op('ari', { op: 'push', id: t.id, person: 'dina' }, device.a1)
  expect(brief(await pushes(2))).toEqual(['a2 on', 'd1 offer!'])
  await op('dina', { op: 'ring', id: t.id, on: false })
  // Her other devices take the question down; Ari's alarms are as they were.
  expect(brief(await pushes(1))).toEqual(['d1 off'])
  expect(await list('dina')).toEqual([])
  expect((await list('ari'))[0].asked).toEqual([])
  await op('ari', { op: 'push', id: t.id, person: 'dina' }, device.a1)
  expect(brief(await pushes(1))).toEqual(['d1 offer!'])
  // Cancelling takes the question away.
  await op('ari', { op: 'cancel', id: t.id }, device.a1)
  expect(brief(await pushes(2))).toEqual(['a2 off', 'd1 off'])
  expect(await list('dina')).toEqual([])
})

it('drops a question nobody answered in time, and doesn’t ring', async () => {
  await askDina(true)
  const t = start({ people: ['dina'], endsAt: Date.now() + 400 })
  await op('ari', t, device.a1)
  await pushes(2)
  await new Promise((r) => setTimeout(r, 450))
  await runDurableObjectAlarm(await box())
  expect(brief(await pushes(3))).toEqual(['a1 ring!', 'a2 ring!', 'd1 off'])
  expect(await list('dina')).toEqual([])
  expect((await op('ari', { op: 'push', id: t.id, person: 'dina' })).body.error).toBe('over')
})

it('deletes an account and everything of theirs, and leaves the rest of the household alone', async () => {
  const [his, hers] = [start({ people: ['dina'] }), start({ people: ['ari'] })]
  await op('ari', his, device.a1)
  await op('dina', hers, device.d1)
  await call('ari', 'PUT', '/settings', { presets: [] })
  await call('ari', 'POST', '/invites')
  await pushes(4)
  expect((await call('ari', 'DELETE', '/me')).status).toBe(200)
  // Her phone stops his timer, and hers no longer rings for him. His phones are left as they are.
  expect(brief(await pushes(2))).toEqual(['d1 off', 'd1 on'])
  expect(await list('dina')).toMatchObject([{ id: hers.id, people: [{ id: 'dina' }] }])
  expect((await call('dina', 'GET', '/me')).body.household.members).toEqual([{ id: 'dina', name: 'Dina' }])
  for (const [table, column] of [['devices', 'user_id'], ['settings', 'user_id'], ['members', 'user_id'], ['invites', 'created_by']])
    expect((await db.prepare(`SELECT * FROM ${table} WHERE ${column} = 'ari'`).all()).results).toEqual([])
})

it('deletes nothing if accounts wants a newer sign-in', async () => {
  await call('eve', 'PUT', '/settings', { presets: [] })
  expect((await call('eve', 'DELETE', '/me')).body.error).toBe('sign_in_again')
  expect((await call('eve', 'GET', '/settings')).body.settings).not.toBe(null)
})

it('tells a watch face to fetch the timers when one starts or ends, and leaves ringing to the phone', async () => {
  await call('ari', 'PUT', '/devices/00000000-0000-4000-8000-0000000000a3', { name: 'Apple Watch', platform: 'watchos', pushToken: 'a3' })
  const raw = async () => {
    await new Promise((r) => setTimeout(r, 150))
    return ((await (await fetch('https://push.test/')).json()) as any[]).filter((p) => p.token === 'a3')
  }
  const t = start({ endsAt: Date.now() + 1000 })
  await op('ari', t, device.a1)
  expect(await raw()).toEqual([{ token: 'a3', topic: 'app.watchkitapp.push-type.widgets', type: 'widgets', aps: { 'content-changed': true } }])
  await new Promise((r) => setTimeout(r, 900))
  await runDurableObjectAlarm(await box())
  expect(await raw()).toEqual([])
  // Cancelled on the web, which is no device.
  await op('ari', { op: 'cancel', id: t.id })
  expect((await raw()).length).toBe(1)
  // It is never listed as a phone that has set an alarm.
  const later = start()
  await op('ari', later, device.a1)
  expect((await list('ari'))[0].people[0].phones.map((p: any) => p.name)).toEqual(['a2'])
})

// Tavshil's way in

const tavshil = () => new TavshilTimers(createExecutionContext(), e)

it('says no to someone without the app on a phone, and keeps nothing about them', async () => {
  expect(await tavshil().list('gil')).toBe(null)
  expect(await tavshil().act('gil', start())).toBe(null)
  expect((await e.DB.prepare(`SELECT * FROM members WHERE user_id = 'gil'`).all()).results).toEqual([])
  await call('gil', 'GET', '/me')
  expect(await tavshil().list('gil')).toBe(null)
})

it('starts a normal timer that says where it is from, and hears when the phone has set it', async () => {
  const t = start()
  expect(await tavshil().act('ari', t)).toMatchObject({ timers: [{ id: t.id, rings: true, endsAt: t.endsAt }] })
  expect((await call('ari', 'GET', '/timers')).body.timers).toMatchObject([{ id: t.id, source: 'Tavshil', shared: false, owner: 'ari' }])
  const [first] = await pushes(2)
  expect((await tavshil().list('ari'))!.timers[0].phones).toEqual([{ name: 'a1', isSet: false }, { name: 'a2', isSet: false }])
  await SELF.fetch(`https://timers.test/v1/receipts/${first.timer.receipt}`, { method: 'POST' })
  expect((await tavshil().list('ari'))!.timers[0].phones).toEqual([{ name: 'a1', isSet: true }, { name: 'a2', isSet: false }])
})

it('shares by default only if the person chose to, whatever Tavshil sends', async () => {
  await tavshil().act('ari', start({ shared: true, source: 'Else', people: ['dina'] }))
  expect((await call('ari', 'GET', '/timers')).body.timers).toMatchObject([{ shared: false, source: 'Tavshil' }])
  await call('ari', 'PUT', '/settings', { presets: [], sharedByDefault: true })
  const t = start()
  await tavshil().act('ari', t)
  expect((await call('ari', 'GET', '/timers')).body.timers.find((x: any) => x.id === t.id).shared).toBe(true)
})

it('pauses and cancels its own timers, and can’t see or touch others', async () => {
  const [mine, other] = [start(), start({ shared: false })]
  await call('ari', 'POST', '/timers', other)
  await tavshil().act('ari', mine)
  expect(await tavshil().act('ari', { op: 'time', id: mine.id, at: Date.now(), total: mine.total, left: 5 * MIN }))
    .toMatchObject({ timers: [{ id: mine.id, endsAt: null, left: 5 * MIN }] })
  expect((await tavshil().act('ari', { op: 'cancel', id: other.id })) as any).toMatchObject({ timers: [{ id: mine.id }] })
  expect(await tavshil().act('ari', { op: 'cancel', id: mine.id })).toMatchObject({ timers: [] })
  expect((await call('ari', 'GET', '/timers')).body.timers.map((x: any) => x.id)).toEqual([other.id])
})

it('hands back a refusal instead of throwing', async () => {
  expect(await tavshil().act('ari', start({ endsAt: Date.now() - 1000 }))).toMatchObject({ refused: 'over' })
  expect(await tavshil().act('ari', { ...start(), id: 'x' })).toMatchObject({ refused: 'bad_request' })
})

it('lets the screen at home read one person’s timers with its key, and nothing else', async () => {
  const mine = start(), theirs = start({ label: 'Secret' })
  await op('ari', mine)
  await op('dina', theirs)
  const { status, body } = await call('board-key', 'GET', '/board')
  expect(status).toBe(200)
  expect(body.timers).toEqual([{ id: mine.id, label: 'Rice', total: mine.total, endsAt: mine.endsAt, left: null, shared: false }])
  // Marked, so a screen the whole household sees can leave out the private ones.
  await op('dina', start({ label: 'Challah', shared: true }))
  expect((await call('board-key', 'GET', '/board')).body.timers.map((t: any) => [t.label, t.shared])).toContainEqual(['Challah', true])
  expect((await call('ari', 'GET', '/board')).status).toBe(401)
})

const pomodoro = { focus: 25 * MIN, short: 5 * MIN, long: 15 * MIN, rounds: 2, step: 0 }
const startPomodoro = (extra: object = {}) => start({ label: 'Focus, 1 of 2', total: 25 * MIN, endsAt: Date.now() + 25 * MIN, pomodoro, ...extra })
const only = async () => (await list('ari'))[0]

it('takes a Pomodoro through its rounds, and starts over after the long break', async () => {
  const t = startPomodoro()
  await op('ari', t, device.a1)
  expect((await pushes(1))[0].timer.pomodoro).toEqual(pomodoro)
  for (const [step, label, m] of [[1, 'Break, 1 of 2', 5], [2, 'Focus, 2 of 2', 25], [3, 'Long break', 15], [0, 'Focus, 1 of 2', 25]] as const) {
    const endsAt = Date.now() + m * MIN
    await op('ari', { op: 'next', id: t.id, at: Date.now(), step, endsAt }, device.a1)
    expect(await only()).toMatchObject({ label, total: m * MIN, endsAt, left: null, rings: true, pomodoro: { step } })
    const [sent] = await pushes(1)
    expect(sent).toMatchObject({ to: 'a2', kind: 'on', loud: false, timer: { label, endsAt, pomodoro: { step } } })
  }
})

it('leaves the next round ready when a Pomodoro’s ring is stopped, and ends after the long break', async () => {
  const t = startPomodoro({ people: ['dina'] })
  await op('ari', t, device.a1)
  await pushes(2)
  await op('ari', { op: 'dismiss', id: t.id, endsAt: t.endsAt }, device.a1)
  // It still rings for Dina, so it hasn't moved on.
  expect(await only()).toMatchObject({ rings: false, pomodoro: { step: 0 } })
  await pushes(1)
  await op('dina', { op: 'dismiss', id: t.id, endsAt: t.endsAt }, device.d1)
  expect(await only()).toMatchObject({ label: 'Break, 1 of 2', endsAt: null, left: 5 * MIN, rings: true, pomodoro: { step: 1 } })
  expect((await pushes(2)).map((p) => p.body)).toEqual(['Ready to start, 5 min', 'Ready to start, 5 min'])
  // The watch tells the server as well as the phone. The second Stop finds it done.
  await op('dina', { op: 'dismiss', id: t.id, endsAt: t.endsAt })
  expect((await only()).pomodoro.step).toBe(1)

  const endsAt = Date.now() + 15 * MIN
  await op('ari', { op: 'next', id: t.id, at: Date.now(), step: 3, endsAt })
  for (const who of ['ari', 'dina']) await op(who, { op: 'dismiss', id: t.id, endsAt })
  expect(await list('ari')).toEqual([])
})

it('keeps a Pomodoro’s place when nobody answers', async () => {
  const t = startPomodoro({ endsAt: Date.now() + 300 })
  await op('ari', t, device.a1)
  await pushes(1)
  const stub = await box()
  await new Promise((r) => setTimeout(r, 350))
  await runDurableObjectAlarm(stub)
  expect(brief(await pushes(2))).toEqual(['a1 ring!', 'a2 ring!'])
  await runInDurableObject(stub, (_: unknown, state: DurableObjectState) => { state.storage.sql.exec('UPDATE timers SET endsAt = endsAt - 3600000') })
  await runDurableObjectAlarm(stub)
  expect(await only()).toMatchObject({ label: 'Break, 1 of 2', endsAt: null, left: 5 * MIN })
})

it('catches up with rounds done while a phone had no signal', async () => {
  const [ago, t] = [Date.now() - 40 * MIN, startPomodoro()]
  await op('ari', { ...t, at: ago, endsAt: ago + 25 * MIN })
  await op('ari', { op: 'next', id: t.id, at: ago + 25 * MIN, step: 1, endsAt: ago + 30 * MIN })
  await op('ari', { op: 'next', id: t.id, at: ago + 30 * MIN, step: 2, endsAt: ago + 55 * MIN })
  expect(await only()).toMatchObject({ label: 'Focus, 2 of 2', endsAt: ago + 55 * MIN })
  // One from before that arrives last and changes nothing.
  await op('ari', { op: 'next', id: t.id, at: ago + 26 * MIN, step: 1, endsAt: ago + 31 * MIN })
  expect((await only()).pomodoro.step).toBe(2)
})

it('keeps Pomodoro lengths, even when an older app saves settings', async () => {
  const lengths = { ...pomodoro, focus: 50 * MIN }
  await call('ari', 'PUT', '/settings', { sharedByDefault: false, askFirst: false, presets: [], pomodoro: lengths })
  await call('ari', 'PUT', '/settings', { sharedByDefault: true, askFirst: false, presets: [] })
  expect((await call('ari', 'GET', '/settings')).body.settings).toMatchObject({ sharedByDefault: true, pomodoro: lengths })
  for (const bad of [{}, { ...pomodoro, rounds: 0 }, { ...pomodoro, step: 4 }, { ...pomodoro, focus: 0 }])
    expect((await op('ari', startPomodoro({ pomodoro: bad }))).status).toBe(400)
})
