import type { User } from './auth'
import { HttpError, type Env } from './env'
import { householdOf } from './households'
import type { Pomodoro } from './pomodoro'
import type { Op } from './timerBox'

const box = (env: Env, household: string) => env.TIMERS.get(env.TIMERS.idFromName(household))

export async function list(env: Env, user: User) {
  return box(env, await householdOf(env, user)).snapshot(user.id)
}

/** For a screen at home with nobody signed in. Its key can only read, and only what the page draws. */
export async function board(request: Request, env: Env) {
  const given = request.headers.get('authorization') ?? ''
  const hash = (s: string) => crypto.subtle.digest('SHA-256', new TextEncoder().encode(s))
  if (!env.BOARD_KEY || !env.BOARD_USER || !crypto.subtle.timingSafeEqual(await hash(given), await hash(`Bearer ${env.BOARD_KEY}`)))
    throw new HttpError(401, 'signed_out', 'Please sign in.')
  const row = await env.DB.prepare('SELECT household_id FROM members WHERE user_id = ?').bind(env.BOARD_USER).first<{ household_id: string }>()
  if (!row) return { timers: [] }
  const { timers } = await box(env, row.household_id).snapshot(env.BOARD_USER)
  return { timers: timers.map(({ id, label, total, endsAt, left, shared }) => ({ id, label, total, endsAt, left, shared })) }
}

export async function act(env: Env, user: User, device: string | null, body: unknown) {
  const op = parseOp(body)
  const household = await householdOf(env, user)
  const result = await box(env, household).act(user, device, op)
  if ('refused' in result) throw new HttpError(409, result.refused, result.message)
  return list(env, user)
}

/** Before someone changes households: their own timers must be finished, and others' stop ringing for them. */
export async function beforeMoving(env: Env, user: User) {
  const from = box(env, await householdOf(env, user))
  if (await from.busy(user.id)) throw new HttpError(409, 'busy', 'Finish or cancel your timers first.')
  await from.removePerson(user)
}

/** Their account is gone: end their timers, and take them off other people's. */
export async function erase(env: Env, user: User) {
  await box(env, await householdOf(env, user)).erasePerson(user)
}

export async function receipt(env: Env, code: string) {
  const [id] = code.split('.')
  await env.TIMERS.get(env.TIMERS.idFromString(id)).receipt(code)
}

export async function getSettings(env: Env, user: User) {
  const row = await env.DB.prepare('SELECT data FROM settings WHERE user_id = ?').bind(user.id).first<{ data: string }>()
  return row ? JSON.parse(row.data) : null
}

export async function putSettings(env: Env, user: User, body: Record<string, unknown>) {
  const presets = Array.isArray(body.presets) ? body.presets.slice(0, 60) : bad()
  // An app from before a setting doesn't send it, and must not change it.
  const old = body.askFirst === undefined || body.pomodoro === undefined ? await getSettings(env, user) : null
  const askFirst = body.askFirst === undefined ? old?.askFirst === true : body.askFirst === true
  const data = {
    sharedByDefault: body.sharedByDefault === true,
    /** Other people's timers ring for this person only after a yes. */
    askFirst,
    presets: presets.map((p) => ({ id: uuid(p?.id), label: label(p?.label), total: total(p?.total) })),
    /** The lengths a new Pomodoro gets. */
    pomodoro: body.pomodoro === undefined ? old?.pomodoro : pomodoro(body.pomodoro),
  }
  await env.DB.prepare('INSERT INTO settings VALUES (?1, ?2) ON CONFLICT DO UPDATE SET data = ?2').bind(user.id, JSON.stringify(data)).run()
  return data
}

// Checking what was sent

function bad(): never {
  throw new HttpError(400, 'bad_request', 'That request wasn’t understood.')
}
const uuid = (v: unknown) => (typeof v === 'string' && /^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$/i.test(v) ? v.toUpperCase() : bad())
const label = (v: unknown) => (typeof v === 'string' && v.length <= 80 ? v.trim() : bad())
const ms = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) && v > 0 ? Math.round(v) : bad())
const total = (v: unknown) => (ms(v) <= 7 * 86_400_000 ? ms(v) : bad())
const flag = (v: unknown) => (typeof v === 'boolean' ? v : bad())
const person = (v: unknown) => (typeof v === 'string' && v && v.length <= 100 ? v : bad())
const whole = (v: unknown, least: number, most: number) => (Number.isInteger(v) && (v as number) >= least && (v as number) <= most ? (v as number) : bad())
function pomodoro(v: any): Pomodoro {
  const rounds = whole(v?.rounds, 1, 12)
  return { focus: total(v.focus), short: total(v.short), long: total(v.long), rounds, step: whole(v.step, 0, rounds * 2 - 1) }
}

export function parseOp(b: any): Op {
  const id = uuid(b?.id)
  switch (b.op) {
    case 'start':
      return {
        op: 'start', id, at: ms(b.at), label: label(b.label), total: total(b.total), endsAt: ms(b.endsAt), shared: flag(b.shared),
        people: b.people === undefined ? [] : Array.isArray(b.people) && b.people.length <= 20 ? b.people.map(person) : bad(),
        source: b.source === undefined ? undefined : label(b.source),
        pomodoro: b.pomodoro === undefined ? undefined : pomodoro(b.pomodoro),
      }
    case 'time':
      if ((b.endsAt === undefined) === (b.left === undefined)) bad()
      return b.endsAt === undefined
        ? { op: 'time', id, at: ms(b.at), total: total(b.total), left: total(b.left) }
        : { op: 'time', id, at: ms(b.at), total: total(b.total), endsAt: ms(b.endsAt) }
    case 'next': return { op: 'next', id, at: ms(b.at), step: whole(b.step, 0, 23), endsAt: ms(b.endsAt) }
    case 'label': return { op: 'label', id, label: label(b.label) }
    case 'share': return { op: 'share', id, shared: flag(b.shared) }
    case 'push': return { op: 'push', id, person: person(b.person) }
    case 'ring': return { op: 'ring', id, on: flag(b.on) }
    case 'dismiss': return { op: 'dismiss', id, endsAt: ms(b.endsAt) }
    case 'cancel': return { op: 'cancel', id }
    default: return bad()
  }
}
