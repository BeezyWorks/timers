import { requireUser } from './auth'
import { HttpError, type Env } from './env'
import * as households from './households'
import { joinPage } from './joinPage'

async function api(request: Request, env: Env, path: string): Promise<unknown> {
  const user = await requireUser(request, env)
  const route = `${request.method} ${path}`
  if (route === 'GET /me') return households.me(env, user)
  if (route === 'POST /invites') return households.createInvite(env, user)
  if (route === 'POST /household/leave') return households.leaveHousehold(env, user)
  const invite = /^\/invites\/([\w-]{8,40})(\/accept)?$/.exec(path)
  if (invite && request.method === 'GET' && !invite[2]) return households.previewInvite(env, user, invite[1])
  if (invite && request.method === 'POST' && invite[2]) return households.acceptInvite(env, user, invite[1])
  const device = /^\/devices\/([\w-]+)$/.exec(path)
  if (device && request.method === 'PUT') {
    const body = (await request.json().catch(() => null)) as Record<string, unknown> | null
    return households.saveDevice(env, user, device[1], body ?? {})
  }
  if (device && request.method === 'DELETE') return households.removeDevice(env, user, device[1])
  throw new HttpError(404, 'not_found', 'Not found.')
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url)
    if (pathname === '/health') return Response.json({ ok: true })
    if (pathname === '/.well-known/apple-app-site-association')
      return Response.json({ applinks: { details: [{ appIDs: [env.APPLE_APP_ID], components: [{ '/': '/join/*' }] }] } })
    if (request.method === 'GET' && /^\/join\/[A-Z0-9]{12}$/.test(pathname)) return joinPage(pathname.slice(6))
    if (!pathname.startsWith('/v1/')) return new Response('Not found', { status: 404 })
    try {
      return Response.json(await api(request, env, pathname.slice(3)), { headers: { 'cache-control': 'no-store' } })
    } catch (e) {
      if (e instanceof HttpError) return Response.json({ error: e.code, message: e.message }, { status: e.status })
      console.error(e)
      return Response.json({ error: 'server', message: 'Something went wrong. Try again.' }, { status: 500 })
    }
  },
} satisfies ExportedHandler<Env>
