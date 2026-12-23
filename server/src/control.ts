import { z } from 'zod'

import type { User } from './auth'
import { describe } from './describe'
import { HttpError, type Env } from './env'
import { hookUrl } from './hooks'
import { labelOf, lengthOf, nextOf, type Pomodoro } from './pomodoro'
import type { Op } from './timerBox'
import { getSettings } from './timers'

// What scripts (`api.ts`) and AI apps (`mcp.ts`) can do with timers. Phones work out the times themselves and send an `Op`;
// here the caller says "add five minutes" and this works out the `Op`.

const MINUTE = 60_000
/** Timers one person may have going before scripts and AIs can't start more. */
const MOST = 100

export type Caller = User & { household: string }

/** Someone who has used the app. Doesn't make a household, so a leftover sign-in can't bring back a deleted account. */
export async function callerOf(env: Env, id: string): Promise<Caller | null> {
  return env.DB.prepare('SELECT user_id AS id, name, household_id AS household FROM members WHERE user_id = ?').bind(id).first<Caller>()
}

/** Tavshil tells its own timers by this name, so nothing else may use it. */
export const sourceName = (name: string) => (name.trim().toLowerCase() === 'tavshil' ? 'Other' : name.trim().slice(0, 40) || 'Other')

const box = (env: Env, me: Caller) => env.TIMERS.get(env.TIMERS.idFromName(me.household))

async function look(env: Env, me: Caller) {
  const [snapshot, [members, phones]] = await Promise.all([
    box(env, me).snapshot(me.id),
    env.DB.batch<{ id: string; name: string }>([
      env.DB.prepare('SELECT user_id AS id, name FROM members WHERE household_id = ? ORDER BY joined_at, user_id').bind(me.household),
      env.DB.prepare("SELECT id, name FROM devices WHERE user_id = ? AND platform IN ('ios', 'android') AND push_token IS NOT NULL ORDER BY name, id").bind(me.id),
    ]),
  ])
  return { snapshot, members: members.results, phones: phones.results.map((p) => p.name) }
}
type Look = Awaited<ReturnType<typeof look>>

function view(t: Look['snapshot']['timers'][number], { snapshot, members }: Look, me: Caller) {
  const nameOf = (id: string) => members.find((m) => m.id === id)?.name ?? 'Someone'
  return {
    ...describe(t, snapshot.now),
    startedBy: nameOf(t.owner),
    startedByYou: t.owner === me.id,
    ringsForYou: t.rings,
    /** Everyone it is still set to ring for. */
    ringsFor: t.people.filter((p) => !p.dismissed).map((p) => nameOf(p.id)),
    /** People who were asked whether it may ring for them and haven't answered. */
    asked: t.asked.map(nameOf),
    shownToHousehold: t.shared,
  }
}

/** Everything the caller can see, and who and what a timer can ring for. */
export async function overview(env: Env, me: Caller) {
  const seen = await look(env, me)
  return {
    timers: seen.snapshot.timers.map((t) => view(t, seen, me)),
    household: seen.members.map((m) => ({ id: m.id, name: m.name, you: m.id === me.id })),
    /** The caller's phones. With none, nothing rings for them. */
    phones: seen.phones,
  }
}

export async function one(env: Env, me: Caller, id: string) {
  const timer = (await overview(env, me)).timers.find((t) => t.id === id.toUpperCase())
  if (!timer) throw gone()
  return timer
}

const gone = () => new HttpError(404, 'over', 'There is no such timer. It may have ended.')
const no = (code: string, message: string) => new HttpError(409, code, message)

function person(who: string, { members }: Look): string {
  const exact = members.find((m) => m.id === who)
  if (exact) return exact.id
  const named = members.filter((m) => m.name.toLowerCase() === who.trim().toLowerCase())
  const found = named.length ? named : members.filter((m) => m.name.toLowerCase().split(/\s+/)[0] === who.trim().toLowerCase())
  if (found.length === 1) return found[0].id
  const names = members.map((m) => `${m.name} (${m.id})`).join(', ')
  throw no('person', found.length ? `More than one person is called ${who}. Use an id: ${names}.` : `Nobody in your household is called ${who}. There is: ${names}.`)
}

async function act(env: Env, me: Caller, op: Op) {
  const result = await box(env, me).act({ id: me.id, name: me.name }, null, op)
  if ('refused' in result) throw no(result.refused, result.message)
}

// Starting

const name = z.string().trim().max(80)
const people = z.array(z.string().min(1).max(100)).max(20)
const WEEK = 10_080
export const newTimer = z.strictObject({
  name: name.default('').describe('What it is for, like "Rice"'),
  minutes: z.number().positive().max(WEEK).describe('How long. 0.5 is thirty seconds'),
  ringFor: people.default([]).describe('Other people in the household it should ring for too, by name or id. It always rings for the person who starts it'),
  showToHousehold: z.boolean().optional().describe('Whether everyone in the household can see and change it. Left out: as the person’s settings say'),
  webhook: z.string().optional().describe('An https:// address to call when this timer starts, changes, rings, is stopped or is cancelled'),
})
const length = z.number().positive().max(WEEK).optional()
export const newPomodoro = newTimer.omit({ name: true, minutes: true }).extend({
  focusMinutes: length, shortBreakMinutes: length, longBreakMinutes: length, rounds: z.number().int().min(1).max(12).optional(),
}).describe('Lengths left out are as the person’s settings say, or 25, 5 and 15 minutes with 4 rounds')

type New = Omit<z.output<typeof newTimer>, 'name' | 'minutes'>
type Start = New & ({ name: string; ms: number } | { pomodoro: Omit<z.output<typeof newPomodoro>, keyof New> })

/** Starts all of them, or none if any of them is wrong. */
export async function start(env: Env, me: Caller, source: string, list: Start[]) {
  const [seen, settings] = await Promise.all([look(env, me), getSettings(env, me)])
  if (seen.snapshot.timers.filter((t) => t.owner === me.id).length + list.length > MOST) throw no('full', `You can have up to ${MOST} timers at once.`)
  const now = Date.now()
  const ops = list.map((s) => {
    const p = 'pomodoro' in s ? pomodoro(s.pomodoro, settings?.pomodoro) : undefined
    const total = 'ms' in s ? Math.max(1000, Math.round(s.ms)) : lengthOf(p!)
    return {
      op: 'start' as const, id: crypto.randomUUID().toUpperCase(), at: now, label: 'name' in s ? s.name : labelOf(p!), total, endsAt: now + total,
      shared: s.showToHousehold ?? settings?.sharedByDefault === true, people: s.ringFor.map((who) => person(who, seen)), source, pomodoro: p,
      hook: s.webhook === undefined ? undefined : hookUrl(s.webhook),
    }
  })
  for (const op of ops) await act(env, me, op)
  const after = await overview(env, me)
  return { ...after, started: ops.flatMap((op) => after.timers.filter((t) => t.id === op.id)) }
}

function pomodoro(asked: Omit<z.output<typeof newPomodoro>, keyof New>, saved?: Pomodoro): Pomodoro {
  const ms = (minutes: number | undefined, otherwise: number) => (minutes === undefined ? otherwise : Math.max(1000, Math.round(minutes * MINUTE)))
  return {
    focus: ms(asked.focusMinutes, saved?.focus ?? 25 * MINUTE), short: ms(asked.shortBreakMinutes, saved?.short ?? 5 * MINUTE),
    long: ms(asked.longBreakMinutes, saved?.long ?? 15 * MINUTE), rounds: asked.rounds ?? saved?.rounds ?? 4, step: 0,
  }
}

// Changing

export const ACTIONS = ['pause', 'resume', 'add_time', 'rename', 'stop', 'cancel', 'ring_for', 'show', 'hide', 'next_round'] as const
export const timerChange = z.strictObject({
  action: z.enum(ACTIONS),
  minutes: z.number().min(-WEEK).max(WEEK).optional().describe('For add_time. Negative takes time off'),
  name: name.optional().describe('For rename'),
  person: z.string().min(1).max(100).optional().describe('For ring_for: a name or id from the household'),
})
export type Change = z.output<typeof timerChange>

/** The timer afterwards, or null if that ended it. */
export async function change(env: Env, me: Caller, id: string, c: Change, check?: (t: ReturnType<typeof view>) => void) {
  const seen = await look(env, me)
  const t = seen.snapshot.timers.find((t) => t.id === id.toUpperCase())
  if (!t) throw gone()
  check?.(view(t, seen, me))
  const op = opFor(t, c, seen)
  if (op) await act(env, me, op)
  return (await overview(env, me)).timers.find((x) => x.id === t.id) ?? null
}

/** Null if there is nothing to do. */
function opFor(t: Look['snapshot']['timers'][number], c: Change, seen: Look): Op | null {
  const { id, total } = t
  const now = Date.now()
  const over = t.endsAt !== null && t.endsAt <= now
  const time = { op: 'time' as const, id, at: now }
  const round = (p: Pomodoro): Op => ({ op: 'next', id, at: now, step: p.step, endsAt: now + lengthOf(p) })
  const waiting = t.pomodoro && t.endsAt === null && t.left === total ? t.pomodoro : null
  switch (c.action) {
    case 'pause':
      if (over) throw no('ringing', 'It is already ringing.')
      return t.endsAt === null ? null : { ...time, total, left: Math.max(1, t.endsAt - now) }
    case 'resume':
      if (t.endsAt !== null) return null
      return waiting ? round(waiting) : { ...time, total, endsAt: now + t.left! }
    case 'add_time': {
      if (!c.minutes) throw new HttpError(400, 'bad_request', 'add_time needs minutes.')
      const add = Math.round(c.minutes * MINUTE)
      // On a ringing timer it starts again with just that much, as in the app.
      const left = (t.endsAt === null ? t.left! : Math.max(0, t.endsAt - now)) + add
      if (left < 1000) throw no('short', 'That is more time than it has left. Cancel it instead.')
      const longer = over ? left : Math.max(total + add, left)
      return { ...time, total: longer, ...(t.endsAt === null ? { left } : { endsAt: now + left }) }
    }
    case 'rename':
      if (c.name === undefined) throw new HttpError(400, 'bad_request', 'rename needs a name.')
      return { op: 'label', id, label: c.name }
    case 'stop':
      if (!over || !t.rings) throw no('silent', over ? 'It isn’t ringing for you.' : 'It isn’t ringing yet. Cancel it to end it early.')
      return { op: 'dismiss', id, endsAt: t.endsAt! }
    case 'cancel': return { op: 'cancel', id }
    case 'ring_for':
      if (!c.person) throw new HttpError(400, 'bad_request', 'ring_for needs a person.')
      return { op: 'push', id, person: person(c.person, seen) }
    case 'show':
    case 'hide': return { op: 'share', id, shared: c.action === 'show' }
    case 'next_round':
      if (!t.pomodoro) throw no('no_rounds', 'That timer isn’t a Pomodoro.')
      return round(waiting ?? nextOf(t.pomodoro))
  }
}
