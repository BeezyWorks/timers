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
  const authorization = request.headers.get('authorization')
  if (authorization?.startsWith('Bearer ')) {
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
