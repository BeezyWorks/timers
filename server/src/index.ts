import { scripts } from './api'
import { createSession, endSession, requireUser, signedInPage, startSignIn } from './auth'
import { HttpError, type Env } from './env'
import * as hooks from './hooks'
import * as households from './households'
import { joinPage } from './joinPage'
import * as keys from './keys'
import * as links from './links'
import { mcp } from './mcp'
import { resourceMetadata } from './oauth'
import { timerPage } from './timerPage'
import * as timers from './timers'

export { TavshilTimers } from './tavshil'
export { TimerBox } from './timerBox'

async function api(request: Request, env: Env, path: string): Promise<unknown> {
  const route = `${request.method} ${path}`
  const json = async () => ((await request.json().catch(() => null)) ?? {}) as Record<string, unknown>
  if (route === 'GET /board') return timers.board(request, env)
  // Someone outside the household, with no account: the link's code is the only proof they need, and only good for that timer.
  const shared = /^\/shared\/([A-Za-z0-9]{12})(?:\/guests\/([\w-]{36}))?$/.exec(path)
  if (shared) {
    const [, code, guest] = shared
    if (request.method === 'GET') return links.look(env, code, guest)
    if (request.method === 'PUT' && guest) return links.join(env, code, guest, await json())
    if (request.method === 'DELETE' && guest) return links.leave(env, code, guest)
  }
  const user = await requireUser(request, env)
  if (route === 'GET /timers') return timers.list(env, user)
  if (route === 'POST /timers') return timers.act(env, user, request.headers.get('x-device'), await json())
  if (route === 'POST /links') return links.create(env, user, await json())
  if (route === 'GET /settings') return { settings: await timers.getSettings(env, user) }
  if (route === 'PUT /settings') return { settings: await timers.putSettings(env, user, await json()) }
  if (route === 'GET /me') return households.me(env, user)
  if (route === 'DELETE /me') return households.deleteAccount(request, env, user)
  if (route === 'POST /invites') return households.createInvite(env, user)
  if (route === 'POST /household/leave') return households.leaveHousehold(env, user)
  if (route === 'GET /keys') return keys.list(env, user)
  if (route === 'POST /keys') return keys.create(env, user, await json())
  if (route === 'GET /hooks') return hooks.list(env, user)
  if (route === 'POST /hooks') return hooks.create(env, user, await json())
  const made = /^\/(keys|hooks)\/([\w-]{36})$/.exec(path)
  if (made && request.method === 'DELETE') return (made[1] === 'keys' ? keys : hooks).remove(env, user, made[2])
  const invite = /^\/invites\/([\w-]{8,40})(\/accept)?$/.exec(path)
  if (invite && request.method === 'GET' && !invite[2]) return households.previewInvite(env, user, invite[1])
  if (invite && request.method === 'POST' && invite[2]) return households.acceptInvite(env, user, invite[1])
  const device = /^\/devices\/([\w-]+)$/.exec(path)
  if (device && request.method === 'PUT') {
    return households.saveDevice(env, user, device[1], await json())
  }
  if (device && request.method === 'DELETE') return households.removeDevice(env, user, device[1])
  throw new HttpError(404, 'not_found', 'Not found.')
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url)
    if (pathname === '/health') return Response.json({ ok: true })
    if (pathname === '/.well-known/apple-app-site-association')
      return Response.json({
        applinks: { details: [{ appIDs: [env.APPLE_APP_ID], components: [{ '/': '/join/*' }, { '/': '/t/*' }] }] },
        appclips: { apps: [`${env.APPLE_APP_ID}.Clip`] },
      })
    // Lets Android open our links in the app without asking.
    if (pathname === '/.well-known/assetlinks.json')
      return Response.json(env.ANDROID_CERTS ? [{
        relation: ['delegate_permission/common.handle_all_urls'],
        target: { namespace: 'android_app', package_name: env.ANDROID_PACKAGE, sha256_cert_fingerprints: env.ANDROID_CERTS.split(',') },
      }] : [])
    if (request.method === 'GET' && /^\/join\/[A-Z0-9]{12}$/.test(pathname)) return joinPage(pathname.slice(6))
    if (request.method === 'GET' && /^\/t\/[A-Z0-9]{12}$/.test(pathname)) return timerPage(env, pathname.slice(3))
    // A phone's extension has no sign-in, only the code it was pushed.
    const receipt = /^\/v1\/receipts\/([0-9a-f]{64}\.[0-9a-f-]{36})$/.exec(pathname)
    if (receipt && request.method === 'POST') {
      await timers.receipt(env, receipt[1]).catch((e) => console.error(e))
      return new Response(null, { status: 204 })
    }
    // Where an AI app learns who to sign in with.
    if (/^\/\.well-known\/oauth-protected-resource(\/mcp)?$/.test(pathname)) return resourceMetadata(env)
    const provider = /^\/sign-in\/(google|apple)$/.exec(pathname)
    if (provider && request.method === 'GET') return startSignIn(env, provider[1])
    if (pathname === '/signed-in') return signedInPage()
    const session = pathname === '/session' && { POST: createSession, DELETE: endSession }[request.method]
    if (!session && pathname !== '/mcp' && !/^\/(v1|api)\//.test(pathname)) return new Response('Not found', { status: 404 })
    try {
      if (session) return await session(request, env)
      if (pathname === '/mcp') return await mcp(request, env)
      if (pathname.startsWith('/api/')) return await scripts(request, env, pathname.slice(4))
      return Response.json(await api(request, env, pathname.slice(3)), { headers: { 'cache-control': 'no-store' } })
    } catch (e) {
      if (e instanceof HttpError) return Response.json({ error: e.code, message: e.message }, { status: e.status })
      console.error(e)
      return Response.json({ error: 'server', message: 'Something went wrong. Try again.' }, { status: 500 })
    }
  },
} satisfies ExportedHandler<Env>
