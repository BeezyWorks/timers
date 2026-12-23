import { HttpError, type Env } from './env'

export interface User {
  id: string
  name: string
}

/** The accounts check is slow, so a good answer is reused this long. A sign-out elsewhere can take that long to count. */
const REUSE_MS = 120_000
const seen = new Map<string, { user: User; until: number }>()

/** The signed-in Baderech account, checked with the accounts Worker. */
export async function requireUser(request: Request, env: Env): Promise<User> {
  const authorization = request.headers.get('authorization') ?? cookieToken(request, env)
  // A key for scripts is good only for /api.
  if (authorization?.startsWith('Bearer ') && !authorization.startsWith('Bearer timers_')) {
    const hit = seen.get(authorization)
    if (hit && hit.until > Date.now()) return hit.user
    seen.delete(authorization)
    const url = `${env.AUTH_URL}/api/auth/get-session`
    const init = { headers: { authorization } }
    const res = await (env.AUTH ? env.AUTH.fetch(url, init) : fetch(url, init))
    // An accounts outage must not look like being signed out, or the app would drop the session.
    if (res.status >= 500) throw new HttpError(503, 'accounts_down', 'Sign-in is not answering. Try again in a minute.')
    const body = res.ok ? ((await res.json().catch(() => null)) as { user?: Record<string, unknown> } | null) : null
    const u = body?.user
    if (u && typeof u.id === 'string') {
      const name = [u.displayName, u.firstName, u.name].find((n) => typeof n === 'string' && n.trim()) as string | undefined
      const user = { id: u.id, name: name?.trim().slice(0, 80) ?? 'Someone' }
      if (seen.size > 500) seen.clear()
      seen.set(authorization, { user, until: Date.now() + REUSE_MS })
      return user
    }
  }
  throw new HttpError(401, 'signed_out', 'Please sign in.')
}

// Signing in on the web. The page never sees the session: it lives in a cookie only this server can read.

const SESSION = '__Host-session'
const STATE = '__Host-state'
const cookie = (name: string, value: string, seconds: number) =>
  `${name}=${value}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${seconds}`
const readCookie = (request: Request, name: string) =>
  request.headers.get('cookie')?.split(/;\s*/).find((c) => c.startsWith(`${name}=`))?.slice(name.length + 1)

/** Browsers send cookies along with other sites' requests too, so a change must say it comes from our own page. */
const fromOurPage = (request: Request, env: Env) => request.headers.get('origin') === env.PUBLIC_URL

function cookieToken(request: Request, env: Env): string | null {
  const token = readCookie(request, SESSION)
  if (!token || (request.method !== 'GET' && !fromOurPage(request, env))) return null
  return `Bearer ${decodeURIComponent(token)}`
}

/** Off to Google or Apple. They come back to /signed-in with a one-time code after the #. */
export function startSignIn(env: Env, provider: string): Response {
  const state = crypto.randomUUID()
  const back = `${env.PUBLIC_URL}/signed-in?state=${state}`
  return new Response(null, {
    status: 302,
    headers: {
      location: `${env.AUTH_URL}/start/${provider}?return=${encodeURIComponent(back)}`,
      'set-cookie': cookie(STATE, state, 900),
      'cache-control': 'no-store',
    },
  })
}

/** What follows the # never reaches a server, so this small page posts it. */
export function signedInPage(): Response {
  const nonce = crypto.randomUUID()
  return new Response(
    `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>All the Timers</title><style nonce="${nonce}">:root{color-scheme:light dark}body{font:17px/1.5 system-ui;margin:18vh auto;text-align:center}</style>
<p id="m">Signing in…</p><script nonce="${nonce}">
const code = new URLSearchParams(location.hash.slice(1)).get('ott'), state = new URLSearchParams(location.search).get('state')
history.replaceState(null, '', '/signed-in')
fetch('/session', { method: 'POST', body: JSON.stringify({ code, state }) }).then((r) => { if (!r.ok) throw 0; location.replace('/') })
  .catch(() => { document.getElementById('m').innerHTML = 'That sign-in didn’t finish. <a href="/">Try again</a>' })
</script></html>`,
    {
      headers: {
        'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'referrer-policy': 'no-referrer',
        'content-security-policy': `default-src 'none'; connect-src 'self'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; frame-ancestors 'none'`,
      },
    },
  )
}

export async function createSession(request: Request, env: Env): Promise<Response> {
  const body = (await request.json().catch(() => null)) as { code?: unknown; state?: unknown } | null
  const state = readCookie(request, STATE)
  // The state proves this browser asked to sign in, so nobody can sign it in as someone else with a link.
  if (!fromOurPage(request, env) || !state || body?.state !== state || typeof body.code !== 'string')
    throw new HttpError(400, 'bad_sign_in', 'That sign-in didn’t finish. Try again.')
  const url = `${env.AUTH_URL}/api/auth/one-time-token/verify`
  const init = {
    method: 'POST', body: JSON.stringify({ token: body.code }),
    headers: { 'content-type': 'application/json', origin: env.PUBLIC_URL },
  }
  const res = await (env.AUTH ? env.AUTH.fetch(url, init) : fetch(url, init))
  const token = res.headers.get('set-auth-token')
  if (!res.ok || !token) throw new HttpError(400, 'bad_sign_in', 'That sign-in didn’t finish. Try again.')
  const headers = new Headers({ 'cache-control': 'no-store' })
  headers.append('set-cookie', cookie(SESSION, encodeURIComponent(decodeURIComponent(token)), 30 * 86_400))
  headers.append('set-cookie', cookie(STATE, '', 0))
  return Response.json({ ok: true }, { headers })
}

/** Deletes the account itself, for every Baderech app. Accounts wants a sign-in from the last day for this. */
export async function deleteSignIn(request: Request, env: Env): Promise<void> {
  const authorization = request.headers.get('authorization') ?? cookieToken(request, env)!
  const url = `${env.AUTH_URL}/api/auth/delete-user`
  const init = { method: 'POST', body: '{}', headers: { authorization, 'content-type': 'application/json', origin: env.PUBLIC_URL } }
  const res = await (env.AUTH ? env.AUTH.fetch(url, init) : fetch(url, init))
  if (!res.ok) {
    const { code } = ((await res.json().catch(() => null)) ?? {}) as { code?: string }
    if (code === 'SESSION_EXPIRED')
      throw new HttpError(403, 'sign_in_again', 'To be sure it’s you, sign out, sign in again, and then delete your account.')
    console.error('delete-user', res.status, code)
    throw new HttpError(502, 'not_deleted', 'Your account wasn’t deleted. Try again in a minute.')
  }
  seen.delete(authorization)
}

export async function endSession(request: Request, env: Env): Promise<Response> {
  const authorization = cookieToken(request, env)
  if (authorization) {
    seen.delete(authorization)
    const url = `${env.AUTH_URL}/api/auth/sign-out`
    const init = { method: 'POST', body: '{}', headers: { authorization, 'content-type': 'application/json', origin: env.PUBLIC_URL } }
    await (env.AUTH ? env.AUTH.fetch(url, init) : fetch(url, init)).catch((e) => console.error('sign-out', e))
  }
  return Response.json({ ok: true }, { headers: { 'set-cookie': cookie(SESSION, '', 0), 'cache-control': 'no-store' } })
}
