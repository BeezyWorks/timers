import { applyD1Migrations, env, SELF } from 'cloudflare:test'
import { importPKCS8, SignJWT } from 'jose'
import { beforeEach, expect, it } from 'vitest'

const e = env as any
async function token(user: string, over: { aud?: string; scope?: string; exp?: string; iss?: string } = {}) {
  return new SignJWT({ scope: over.scope ?? 'openid timers:write', azp: 'Claude' }).setProtectedHeader({ alg: 'EdDSA', kid: 'k1' }).setSubject(user)
    .setIssuer(over.iss ?? 'https://auth.test/api/auth').setAudience(over.aud ?? 'https://timers.test/mcp').setIssuedAt().setExpirationTime(over.exp ?? '1h')
    .sign(await importPKCS8(e.TOKEN_KEY, 'EdDSA'))
}
const post = (auth: string | null, body: unknown) =>
  SELF.fetch('https://timers.test/mcp', { method: 'POST', headers: auth ? { authorization: `Bearer ${auth}` } : {}, body: JSON.stringify(body) })
const rpc = async (user: string, method: string, params?: unknown) => ((await (await post(await token(user), { jsonrpc: '2.0', id: 1, method, params })).json()) as any).result
async function use(user: string, name: string, args: object = {}) {
  const r = await rpc(user, 'tools/call', { name, arguments: args })
  return { text: r.content[0].text as string, error: r.isError as boolean, data: r.structuredContent }
}
const app = async (who: string, method: string, path: string, body?: unknown) =>
  (await (await SELF.fetch(`https://timers.test/v1${path}`, { method, headers: { authorization: `Bearer ${who}` }, body: body ? JSON.stringify(body) : undefined })).json()) as any

beforeEach(async () => {
  await applyD1Migrations(e.DB, e.MIGRATIONS)
  await e.DB.batch(['devices', 'invites', 'members', 'households', 'settings'].map((t) => e.DB.prepare(`DELETE FROM ${t}`)))
  const { code } = await app('ari', 'POST', '/invites')
  await app('dina', 'POST', `/invites/${code}/accept`)
})

it('sends an app without a good token to sign in', async () => {
  const none = await post(null, {})
  expect(none.status).toBe(401)
  expect(none.headers.get('www-authenticate')).toContain('resource_metadata="https://timers.test/.well-known/oauth-protected-resource/mcp"')
  const meta = await (await SELF.fetch('https://timers.test/.well-known/oauth-protected-resource/mcp')).json()
  expect(meta).toMatchObject({ resource: 'https://timers.test/mcp', authorization_servers: ['https://auth.test/api/auth'], scopes_supported: ['timers:write'] })
  const status = async (t: string) => (await post(t, { jsonrpc: '2.0', id: 1, method: 'ping' })).status
  expect(await status(await token('ari'))).toBe(200)
  expect(await status(await token('ari', { aud: 'https://tavshil.test/mcp' }))).toBe(401)
  expect(await status(await token('ari', { iss: 'https://evil.test' }))).toBe(401)
  expect(await status(await token('ari', { exp: '-1h' }))).toBe(401)
  expect(await status(await token('ari', { scope: 'openid' }))).toBe(403)
  // A session or a key isn't a token, and a token isn't a session or a key.
  expect(await status('ari')).toBe(401)
  expect((await SELF.fetch('https://timers.test/api/timers', { headers: { authorization: `Bearer ${await token('ari')}` } })).status).toBe(401)
})

it('introduces itself and lists its tools', async () => {
  expect(await rpc('ari', 'initialize', { protocolVersion: '2025-06-18' })).toMatchObject({ protocolVersion: '2025-06-18', serverInfo: { title: 'All the Timers' } })
  const { tools } = await rpc('ari', 'tools/list')
  expect(tools.map((t: any) => [t.name, t.annotations.readOnlyHint])).toEqual([['get_timers', true], ['start_timers', false], ['start_pomodoro', false], ['change_timer', false]])
  expect(tools[1].inputSchema.properties.timers.items.required).toEqual(['minutes'])
  expect((await post(await token('ari'), { jsonrpc: '2.0', method: 'notifications/initialized' })).status).toBe(202)
})

it('starts several timers at once, and says when nothing will ring', async () => {
  const quiet = await use('ari', 'start_timers', { timers: [{ name: 'Rice', minutes: 18 }, { name: 'Eggs', minutes: 7.5, ringFor: ['dina'] }] })
  expect(quiet.text).toContain('Started: Rice, Eggs. Nothing will ring')
  expect(quiet.data.started).toMatchObject([{ name: 'Rice', source: 'Claude' }, { name: 'Eggs', totalSeconds: 450, ringsFor: ['Ari', 'Dina'] }])
  await app('ari', 'PUT', '/devices/00000000-0000-4000-8000-0000000000c1', { name: 'iPhone', platform: 'ios', pushToken: 'link_mcp' })
  expect((await use('ari', 'get_timers')).text).toContain('2 timers. Rings on: iPhone.')
  // One that can't be done stops them all.
  expect((await use('ari', 'start_timers', { timers: [{ minutes: 1 }, { minutes: 1, ringFor: ['Zed'] }] })).error).toBe(true)
  expect((await use('ari', 'get_timers')).data.timers.length).toBe(2)
})

it('asks before cancelling someone else’s timer, and not before anything else', async () => {
  const [{ id }] = (await use('dina', 'start_timers', { timers: [{ name: 'Dough', minutes: 60, showToHousehold: true }] })).data.started
  expect((await use('ari', 'change_timer', { id, action: 'add_time', minutes: 5 })).data.timer.totalSeconds).toBe(3900)
  const first = await use('ari', 'change_timer', { id, action: 'cancel' })
  expect(first).toMatchObject({ error: true, text: expect.stringContaining('Dina started Dough') })
  expect((await use('dina', 'get_timers')).data.timers.length).toBe(1)
  expect(await use('ari', 'change_timer', { id, action: 'cancel', confirmed: true })).toMatchObject({ error: false, data: { timer: null } })
  const [mine] = (await use('ari', 'start_timers', { timers: [{ minutes: 5 }] })).data.started
  expect((await use('ari', 'change_timer', { id: mine.id, action: 'cancel' })).error).toBe(false)
})

it('cannot see private timers, or bring back someone who is gone', async () => {
  const [{ id }] = (await use('dina', 'start_timers', { timers: [{ name: 'Surprise', minutes: 60 }] })).data.started
  expect((await use('ari', 'get_timers')).data.timers).toEqual([])
  expect((await use('ari', 'change_timer', { id, action: 'pause' })).error).toBe(true)
  expect(await use('stranger', 'start_timers', { timers: [{ minutes: 5 }] })).toMatchObject({ error: true, text: expect.stringContaining('hasn’t used All the Timers') })
  expect(await e.DB.prepare("SELECT 1 FROM members WHERE user_id = 'stranger'").first()).toBe(null)
})

it('starts a Pomodoro with the person’s own lengths', async () => {
  await app('ari', 'PUT', '/settings', { presets: [], pomodoro: { focus: 3_000_000, short: 600_000, long: 1_200_000, rounds: 3, step: 0 } })
  expect((await use('ari', 'start_pomodoro')).data.started).toMatchObject([{ totalSeconds: 3000, pomodoro: { rounds: 3 } }])
  expect((await use('ari', 'start_pomodoro', { focusMinutes: 25 })).data.started).toMatchObject([{ totalSeconds: 1500, pomodoro: { rounds: 3 } }])
})
