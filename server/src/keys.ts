import type { User } from './auth'
import { HttpError, type Env } from './env'
import { householdOf, sha256 } from './households'
import { callerOf, sourceName, type Caller } from './control'

const MOST = 20
const PREFIX = 'timers_'
/** `used_at` is only a rough "last used", so it isn't written on every request. */
const USED_EVERY = 10 * 60_000

export async function list(env: Env, user: User) {
  const { results } = await env.DB.prepare(
    'SELECT id, name, hint, can_change AS canChange, created_at AS createdAt, used_at AS usedAt FROM api_keys WHERE user_id = ? ORDER BY created_at, id',
  ).bind(user.id).all<Record<string, unknown>>()
  return { keys: results.map((k) => ({ ...k, canChange: Boolean(k.canChange) })) }
}

/** The answer is the only time the key itself is ever shown. */
export async function create(env: Env, user: User, body: Record<string, unknown>) {
  const name = typeof body.name === 'string' ? body.name.trim() : ''
  if (!name || name.length > 40) throw new HttpError(400, 'bad_name', 'Give the key a name, up to 40 letters.')
  // Its timers live in the person's household, so there must be one.
  await householdOf(env, user)
  const key = PREFIX + [...crypto.getRandomValues(new Uint8Array(24))].map((b) => b.toString(16).padStart(2, '0')).join('')
  const { meta } = await env.DB.prepare(
    `INSERT INTO api_keys (id, user_id, name, key_hash, hint, can_change, created_at)
     SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7 WHERE (SELECT COUNT(*) FROM api_keys WHERE user_id = ?2) < ?8`,
  ).bind(crypto.randomUUID(), user.id, name, await sha256(key), key.slice(-4), body.canChange === false ? 0 : 1, Date.now(), MOST).run()
  if (!meta.changes) throw new HttpError(409, 'full', `You can have up to ${MOST} keys.`)
  return { key, ...(await list(env, user)) }
}

export async function remove(env: Env, user: User, id: string) {
  await env.DB.prepare('DELETE FROM api_keys WHERE id = ? AND user_id = ?').bind(id, user.id).run()
  return list(env, user)
}

/** Whose key a request came with. */
export async function requireKey(request: Request, env: Env): Promise<{ caller: Caller; canChange: boolean; source: string }> {
  const key = /^Bearer\s+(timers_[0-9a-f]{48})$/i.exec(request.headers.get('authorization') ?? '')?.[1]
  const row = key && await env.DB.prepare('SELECT id, user_id AS user, name, can_change AS canChange, used_at AS usedAt FROM api_keys WHERE key_hash = ?')
    .bind(await sha256(key)).first<{ id: string; user: string; name: string; canChange: number; usedAt: number | null }>()
  const caller = row && await callerOf(env, row.user)
  if (!row || !caller) throw new HttpError(401, 'bad_key', 'Send a key from timers.baderech.app as "Authorization: Bearer timers_…".')
  if ((row.usedAt ?? 0) < Date.now() - USED_EVERY)
    await env.DB.prepare('UPDATE api_keys SET used_at = ? WHERE id = ?').bind(Date.now(), row.id).run()
  return { caller, canChange: Boolean(row.canChange), source: sourceName(row.name) }
}
