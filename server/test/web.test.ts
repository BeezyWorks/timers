import { applyD1Migrations, env, SELF } from 'cloudflare:test'
import { beforeEach, expect, it } from 'vitest'

const e = env as any
beforeEach(() => applyD1Migrations(e.DB, e.MIGRATIONS))
const at = (path: string, init: RequestInit = {}) => SELF.fetch(`https://timers.test${path}`, { redirect: 'manual', ...init })
const ours = { origin: 'https://timers.test' }

async function begin() {
  const res = await at('/sign-in/google')
  const back = new URL(new URL(res.headers.get('location')!).searchParams.get('return')!)
  return { state: back.searchParams.get('state'), cookie: res.headers.get('set-cookie')!.split(';')[0] }
}
const finish = (cookie: string, body: object, headers: object = ours) =>
  at('/session', { method: 'POST', headers: { cookie, ...headers }, body: JSON.stringify(body) })

it('signs in on the web with a cookie the page cannot read', async () => {
  const { state, cookie } = await begin()
  const res = await finish(cookie, { code: 'code-ari', state })
  expect(res.status).toBe(200)
  const set = res.headers.getSetCookie()[0]
  expect(set).toMatch(/^__Host-session=ari; .*Secure; HttpOnly; SameSite=Lax/)
  const session = set.split(';')[0]
  const me = await at('/v1/me', { headers: { cookie: session } })
  expect(((await me.json()) as any).user.name).toBe('Ari')
  // Another site can't make changes with it.
  const settings = JSON.stringify({ presets: [] })
  const put = (headers: object) => at('/v1/settings', { method: 'PUT', headers: { cookie: session, ...headers }, body: settings })
  expect((await put({})).status).toBe(401)
  expect((await put({ origin: 'https://evil.test' })).status).toBe(401)
  expect((await put(ours)).status).toBe(200)
  const out = await at('/session', { method: 'DELETE', headers: { cookie: session, ...ours } })
  expect(out.headers.get('set-cookie')).toContain('Max-Age=0')
})

it('refuses a sign-in this browser did not start', async () => {
  const { state, cookie } = await begin()
  expect((await finish('', { code: 'code-ari', state })).status).toBe(400)
  expect((await finish(cookie, { code: 'code-ari', state: 'other' })).status).toBe(400)
  expect((await finish(cookie, { code: 'code-ari', state }, { origin: 'https://evil.test' })).status).toBe(400)
  expect((await finish(cookie, { code: 'nonsense', state })).status).toBe(400)
})
