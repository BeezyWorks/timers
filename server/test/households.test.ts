import { applyD1Migrations, env, SELF } from 'cloudflare:test'
import { beforeEach, expect, it } from 'vitest'

const db = (env as any).DB as D1Database
const phone = (n: number) => `00000000-0000-4000-8000-00000000000${n}`

async function call(who: string | null, method: string, path: string, body?: unknown) {
  const res = await SELF.fetch(`https://timers.test/v1${path}`, {
    method, headers: who ? { authorization: `Bearer ${who}` } : {}, body: body ? JSON.stringify(body) : undefined,
  })
  return { status: res.status, body: (await res.json()) as any }
}
const names = async (who: string) => (await call(who, 'GET', '/me')).body.household.members.map((m: any) => m.name)
const invite = async (who: string) => (await call(who, 'POST', '/invites')).body
const count = async (table: string) => (await db.prepare(`SELECT COUNT(*) AS n FROM ${table}`).first<{ n: number }>())!.n

beforeEach(async () => {
  await applyD1Migrations(db, (env as any).MIGRATIONS)
  await db.batch(['devices', 'invites', 'members', 'households'].map((t) => db.prepare(`DELETE FROM ${t}`)))
})

it('turns away people who are not signed in, but not when accounts is down', async () => {
  expect((await call(null, 'GET', '/me')).status).toBe(401)
  expect((await call('expired', 'GET', '/me')).status).toBe(401)
  expect((await call('outage', 'GET', '/me')).status).toBe(503)
})

it('gives everyone one household, even when two devices sign in at once', async () => {
  const all = await Promise.all([1, 2, 3, 4].map(() => call('ari', 'GET', '/me')))
  expect(new Set(all.map((r) => r.body.household.id)).size).toBe(1)
  expect(await count('households')).toBe(1)
})

it('joins by invite, once, and tidies up the old household', async () => {
  const { code, url } = await invite('ari')
  expect(url).toBe(`https://timers.test/join/${code.replaceAll('-', '')}`)
  expect((await call('dina', 'GET', `/invites/${code}`)).body).toEqual({ invitedBy: 'Ari', alreadyMember: false, leaving: [] })
  expect((await call('dina', 'POST', `/invites/${code.toLowerCase()}/accept`)).status).toBe(200)
  expect(await names('ari')).toEqual(['Ari', 'Dina'])
  expect(await count('households')).toBe(1)
  expect((await call('eve', 'POST', `/invites/${code}/accept`)).status).toBe(404)
  expect(await names('ari')).toEqual(['Ari', 'Dina'])
})

it('lets only one of two people racing for the same invite in', async () => {
  const { code } = await invite('ari')
  const got = await Promise.all(['dina', 'eve'].map((w) => call(w, 'POST', `/invites/${code}/accept`)))
  expect(got.map((r) => r.status).sort()).toEqual([200, 404])
  expect((await names('ari')).length).toBe(2)
})

it('does not use up an invite on someone already in the household', async () => {
  const { code } = await invite('ari')
  expect((await call('ari', 'POST', `/invites/${code}/accept`)).status).toBe(200)
  expect((await call('dina', 'POST', `/invites/${code}/accept`)).status).toBe(200)
})

it('refuses expired invites and ones from someone who left', async () => {
  const old = await invite('ari')
  await db.prepare('UPDATE invites SET expires_at = 1').run()
  expect((await call('dina', 'GET', `/invites/${old.code}`)).status).toBe(404)
  await call('dina', 'POST', `/invites/${(await invite('ari')).code}/accept`)
  const fromDina = await invite('dina')
  await call('dina', 'POST', '/household/leave')
  expect(await names('ari')).toEqual(['Ari'])
  expect(await names('dina')).toEqual(['Dina'])
  expect((await call('eve', 'POST', `/invites/${fromDina.code}/accept`)).status).toBe(404)
})

it('warns before leaving other people', async () => {
  await call('dina', 'POST', `/invites/${(await invite('ari')).code}/accept`)
  const { code } = await invite('eve')
  expect((await call('dina', 'GET', `/invites/${code}`)).body.leaving).toEqual(['Ari'])
})

it('keeps devices per person and moves a phone to whoever signs in on it', async () => {
  const save = (who: string, n: number, pushToken?: string) =>
    call(who, 'PUT', `/devices/${phone(n)}`, { name: 'iPhone', platform: 'ios', pushToken })
  expect((await save('ari', 1, 'aa')).body.devices).toEqual([{ id: phone(1), name: 'iPhone', platform: 'ios', canPush: true }])
  expect((await save('ari', 1)).body.devices[0].canPush).toBe(true)
  expect((await call('dina', 'DELETE', `/devices/${phone(1)}`)).status).toBe(200)
  expect(await count('devices')).toBe(1)
  // Taken over without a token of its own, it must not keep the last person's.
  expect((await save('dina', 1)).body.devices[0].canPush).toBe(false)
  expect((await call('ari', 'GET', '/me')).body.devices).toEqual([])
  expect((await call('ari', 'PUT', '/devices/nope', { name: 'x', platform: 'ios' })).status).toBe(400)
  expect((await call('ari', 'PUT', `/devices/${phone(2)}`, { name: 'Mac', platform: 'macos' })).status).toBe(400)
})

it('makes you finish your timers before changing households', async () => {
  const id = crypto.randomUUID()
  await call('dina', 'POST', '/timers', { op: 'start', id, at: Date.now(), label: 'Rice', total: 60_000, endsAt: Date.now() + 60_000, shared: false })
  const { code } = await invite('ari')
  expect((await call('dina', 'POST', `/invites/${code}/accept`)).body.error).toBe('busy')
  await call('dina', 'POST', '/timers', { op: 'cancel', id })
  expect((await call('dina', 'POST', `/invites/${code}/accept`)).status).toBe(200)
})

it('serves the join page and the link file', async () => {
  const page = await SELF.fetch('https://timers.test/join/ABCDEFGH2345')
  expect(await page.text()).toContain('baderechtimers://join/ABCDEFGH2345')
  expect((await SELF.fetch('https://timers.test/join/%3Cscript%3E')).status).toBe(404)
  const links = (await (await SELF.fetch('https://timers.test/.well-known/apple-app-site-association')).json()) as any
  expect(links.applinks.details[0].appIDs).toEqual(['TEAM.app'])
})
