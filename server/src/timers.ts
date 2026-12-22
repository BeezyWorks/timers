import type { User } from './auth'
import { HttpError, type Env } from './env'
import { householdOf } from './households'
import { quietTimes, type Home } from './quiet'
import type { Op } from './timerBox'

const box = (env: Env, household: string) => env.TIMERS.get(env.TIMERS.idFromName(household))

async function homeOf(env: Env, household: string): Promise<Home | null> {
  const h = await env.DB.prepare('SELECT latitude, longitude, one_day_yom_tov AS oneDay FROM households WHERE id = ?')
    .bind(household).first<{ latitude: number | null; longitude: number | null; oneDay: number }>()
  return h?.latitude == null || h.longitude == null
    ? null : { latitude: h.latitude, longitude: h.longitude, oneDayYomTov: Boolean(h.oneDay) }
}

/** The timers, plus when nothing may ring, so a phone can refuse a timer with no signal. */
export async function list(env: Env, user: User) {
  const household = await householdOf(env, user)
  const [snapshot, home] = await Promise.all([box(env, household).snapshot(user.id), homeOf(env, household)])
  return { ...snapshot, home, quiet: home ? quietTimes(home, Date.now()) : [] }
}

export async function act(env: Env, user: User, device: string | null, body: unknown) {
  const op = parseOp(body)
  const household = await householdOf(env, user)
  const result = await box(env, household).act(user, device, await homeOf(env, household), op)
  if ('refused' in result) throw new HttpError(409, result.refused, result.message)
  return list(env, user)
}

function parseHome(body: Record<string, unknown>): Home {
  const [latitude, longitude] = [Number(body.latitude), Number(body.longitude)]
  if (typeof body.latitude !== 'number' || typeof body.longitude !== 'number' || !(Math.abs(latitude) <= 66) || !(Math.abs(longitude) <= 180))
    throw new HttpError(400, 'bad_place', 'That location could not be used.')
  const round = (n: number) => Math.round(n * 100) / 100
  return { latitude: round(latitude), longitude: round(longitude), oneDayYomTov: body.oneDayYomTov === true }
}

/** For a phone that isn't signed in. Nothing is kept. */
export function quietFor(body: Record<string, unknown>) {
  const home = parseHome(body)
  return { home, quiet: quietTimes(home, Date.now()) }
}

export async function setHome(env: Env, user: User, body: Record<string, unknown>) {
  const home = parseHome(body)
  await env.DB.prepare('UPDATE households SET latitude = ?, longitude = ?, one_day_yom_tov = ? WHERE id = ?')
    .bind(home.latitude, home.longitude, home.oneDayYomTov ? 1 : 0, await householdOf(env, user)).run()
  return list(env, user)
}

/** Before someone changes households: their own timers must be finished, and others' stop ringing for them. */
export async function beforeMoving(env: Env, user: User) {
  const from = box(env, await householdOf(env, user))
  if (await from.busy(user.id)) throw new HttpError(409, 'busy', 'Finish or cancel your timers first.')
  await from.removePerson(user)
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
  const data = {
    sharedByDefault: body.sharedByDefault === true,
    presets: presets.map((p) => ({ id: uuid(p?.id), label: label(p?.label), total: total(p?.total) })),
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

export function parseOp(b: any): Op {
  const id = uuid(b?.id)
  switch (b.op) {
    case 'start':
      return {
        op: 'start', id, at: ms(b.at), label: label(b.label), total: total(b.total), endsAt: ms(b.endsAt), shared: flag(b.shared),
        people: b.people === undefined ? [] : Array.isArray(b.people) && b.people.length <= 20 ? b.people.map(person) : bad(),
        source: b.source === undefined ? undefined : label(b.source),
      }
    case 'time':
      if ((b.endsAt === undefined) === (b.left === undefined)) bad()
      return b.endsAt === undefined
        ? { op: 'time', id, at: ms(b.at), total: total(b.total), left: total(b.left) }
        : { op: 'time', id, at: ms(b.at), total: total(b.total), endsAt: ms(b.endsAt) }
    case 'label': return { op: 'label', id, label: label(b.label) }
    case 'share': return { op: 'share', id, shared: flag(b.shared) }
    case 'push': return { op: 'push', id, person: person(b.person) }
    case 'ring': return { op: 'ring', id, on: flag(b.on) }
    case 'dismiss': return { op: 'dismiss', id, endsAt: ms(b.endsAt) }
    case 'cancel': return { op: 'cancel', id }
    default: return bad()
  }
}
