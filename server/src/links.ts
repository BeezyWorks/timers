import type { User } from './auth'
import { HttpError, type Env } from './env'
import { householdOf, newCode, normal, sha256 } from './households'

/** Longer than any timer can run. */
const KEEP_DAYS = 30

const over = () => new HttpError(404, 'over', 'This timer is over.')

/** A link to one timer, for people outside the household. Only whoever started the timer can make one. */
export async function create(env: Env, user: User, body: Record<string, unknown>) {
  const id = typeof body.timer === 'string' ? body.timer.toUpperCase() : ''
  const household = await householdOf(env, user)
  const timer = await env.TIMERS.get(env.TIMERS.idFromName(household)).peek(id)
  if (!timer) throw over()
  if (timer.owner !== user.id) throw new HttpError(403, 'owner', 'Only the person who started it can share it.')
  const code = newCode()
  await env.DB.batch([
    env.DB.prepare('DELETE FROM links WHERE expires_at < ?').bind(Date.now()),
    env.DB.prepare('INSERT INTO links VALUES (?, ?, ?, ?, ?, ?)')
      .bind(await sha256(code), household, id, user.id, user.name, Date.now() + KEEP_DAYS * 86_400_000),
  ])
  return { url: `${env.PUBLIC_URL}/t/${code}` }
}

async function open(env: Env, code: string) {
  const row = await env.DB.prepare('SELECT household_id AS household, timer_id AS timer, from_name AS name FROM links WHERE code_hash = ?')
    .bind(await sha256(normal(code))).first<{ household: string; timer: string; name: string }>()
  if (!row) throw over()
  return { ...row, box: env.TIMERS.get(env.TIMERS.idFromName(row.household)) }
}

/**
 * The timer behind a link: its name and times, who sent it, and nothing about anyone else. `guest` is a phone that has
 * joined; it is told when the timer only ended because the owner stopped their own ring, since it may still be ringing there.
 */
export async function look(env: Env, code: string, guest?: string) {
  const link = await open(env, code)
  const found = await link.box.peek(link.timer)
  if (!found) {
    if (guest && (await link.box.hasGuest(link.timer, guest))) throw new HttpError(410, 'rang', 'This timer already rang.')
    throw over()
  }
  const { now, seq, timer } = found
  return { now, seq, from: link.name, timer }
}

/** Makes it ring on a phone that has no account here. The phone's own random id is what it later leaves with. */
export async function join(env: Env, code: string, guest: string, body: Record<string, unknown>) {
  const token = typeof body.pushToken === 'string' && /^[\w:-]{2,400}$/.test(body.pushToken) ? body.pushToken : null
  const link = await open(env, code)
  const answer = await link.box.addGuest(link.timer, guest, token, body.clip === true, body.android === true)
  if (answer === 'full') throw new HttpError(409, 'full', 'Too many people already have this timer.')
  return look(env, code, guest)
}

export async function leave(env: Env, code: string, guest: string) {
  const link = await open(env, code)
  await link.box.removeGuest(link.timer, guest)
  return { ok: true }
}
