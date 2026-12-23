import type { User } from './auth'
import { HttpError, type Env } from './env'

/** What a call can be about. `stopped` is after a ring, `cancelled` before one. */
export type HookEvent = 'started' | 'changed' | 'rang' | 'stopped' | 'cancelled'

const MOST = 10
/** How long after each failed try to try again. After the last, the call is given up. */
export const RETRIES = [10_000, 60_000, 10 * 60_000, 60 * 60_000]
const PATIENCE = 10_000

/** An address we are willing to call: only https, and nothing that can't be reached from the internet anyway. */
export function hookUrl(value: unknown): string {
  const url = typeof value === 'string' && value.length <= 500 && URL.canParse(value.trim()) ? new URL(value.trim()) : null
  if (!url || url.protocol !== 'https:' || url.username || url.password)
    throw new HttpError(400, 'bad_webhook', 'A webhook address must start with https://.')
  const host = url.hostname
  if (!host.includes('.') || /\.(local|internal|localhost)$/.test(host) || /^[\d.]+$/.test(host))
    throw new HttpError(400, 'bad_webhook', 'A webhook address must be a public one, with a name rather than numbers.')
  return url.href
}

const base64 = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes))

/** The person's signing secret, made the first time it is needed. */
export async function secretOf(env: Env, user: string): Promise<string> {
  const find = () => env.DB.prepare('SELECT secret FROM hook_secrets WHERE user_id = ?').bind(user).first<string>('secret')
  const known = await find()
  if (known) return known
  await env.DB.prepare('INSERT OR IGNORE INTO hook_secrets VALUES (?, ?)').bind(user, `whsec_${base64(crypto.getRandomValues(new Uint8Array(32)))}`).run()
  return (await find())!
}

/** One call, signed the way standardwebhooks.com describes. The answer's status, or 0 if there was none. */
export async function callHook(env: Env, user: string, url: string, id: string, body: string): Promise<number> {
  try {
    const secret = await secretOf(env, user)
    const raw = Uint8Array.from(atob(secret.slice('whsec_'.length)), (c) => c.charCodeAt(0))
    const key = await crypto.subtle.importKey('raw', raw, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'])
    const time = Math.floor(Date.now() / 1000)
    const signature = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(`${id}.${time}.${body}`))
    const res = await fetch(url, {
      method: 'POST', body, redirect: 'manual', signal: AbortSignal.timeout(PATIENCE),
      headers: {
        'content-type': 'application/json', 'user-agent': 'AllTheTimers/1 (webhook)',
        'webhook-id': id, 'webhook-timestamp': String(time), 'webhook-signature': `v1,${base64(new Uint8Array(signature))}`,
      },
    })
    await res.body?.cancel()
    return res.status
  } catch {
    return 0
  }
}

export async function list(env: Env, user: User) {
  const { results } = await env.DB.prepare('SELECT id, url, last_at AS lastAt, last_status AS lastStatus FROM hooks WHERE user_id = ? ORDER BY created_at, id')
    .bind(user.id).all<{ id: string; url: string; lastAt: number | null; lastStatus: number | null }>()
  return { hooks: results, secret: await secretOf(env, user.id) }
}

export async function create(env: Env, user: User, body: Record<string, unknown>) {
  const { meta } = await env.DB.prepare(
    'INSERT INTO hooks (id, user_id, url, created_at) SELECT ?1, ?2, ?3, ?4 WHERE (SELECT COUNT(*) FROM hooks WHERE user_id = ?2) < ?5',
  ).bind(crypto.randomUUID(), user.id, hookUrl(body.url), Date.now(), MOST).run()
  if (!meta.changes) throw new HttpError(409, 'full', `You can have up to ${MOST} webhooks.`)
  return list(env, user)
}

export async function remove(env: Env, user: User, id: string) {
  await env.DB.prepare('DELETE FROM hooks WHERE id = ? AND user_id = ?').bind(id, user.id).run()
  return list(env, user)
}
