import { HttpError, type Env } from './env'

export interface User {
  id: string
  name: string
}

/** The signed-in Baderech account, checked with the accounts Worker on every request. */
export async function requireUser(request: Request, env: Env): Promise<User> {
  const authorization = request.headers.get('authorization')
  if (authorization?.startsWith('Bearer ')) {
    const url = `${env.AUTH_URL}/api/auth/get-session`
    const init = { headers: { authorization } }
    const res = await (env.AUTH ? env.AUTH.fetch(url, init) : fetch(url, init))
    // An accounts outage must not look like being signed out, or the app would drop the session.
    if (res.status >= 500) throw new HttpError(503, 'accounts_down', 'Sign-in is not answering. Try again in a minute.')
    const body = res.ok ? ((await res.json().catch(() => null)) as { user?: Record<string, unknown> } | null) : null
    const u = body?.user
    if (u && typeof u.id === 'string') {
      const name = [u.displayName, u.firstName, u.name].find((n) => typeof n === 'string' && n.trim()) as string | undefined
      return { id: u.id, name: name?.trim().slice(0, 80) ?? 'Someone' }
    }
  }
  throw new HttpError(401, 'signed_out', 'Please sign in.')
}
